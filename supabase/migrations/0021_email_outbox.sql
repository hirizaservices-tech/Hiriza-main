-- =============================================================================
-- 0021  Notifications and emails (Phase 10)
--
-- Emails are never sent from inside a database transaction. Events write a row to
-- public.email_outbox in the same transaction as the change that caused them, so an
-- email exists if and only if the change committed. The send-email Edge Function
-- claims pending rows, sends them through Resend, and records the outcome:
--
--   pending --claim--> sending --ok--> sent
--                         |---- temporary failure --> pending (backoff) ... --> dead
--                         |---- permanent failure --> dead
--   (a row stuck in "sending" for 10 minutes is claimed again)
--
-- Backoff after attempt n: 1 min, 5 min, 30 min, 2 h, 6 h; dead after 6 attempts.
-- Nothing here is readable or writable by clients. The worker uses the service
-- role; administrators get a summary and can requeue dead rows.
--
-- What sends an email:
--   company_welcome         an organization is created (to its owner)
--   team_welcome            someone joins through an invitation
--   team_invitation         an invitation is created or resent (to the invitee,
--                           account or not, with the joining link)
--   verification_submitted  a verification request is submitted (to owner/admins)
--   job_submitted           a vacancy enters review (to the vacancy team)
--   notification            in-app notices of these kinds, sent to company members:
--                           organization_verified, organization_rejected, job_approved,
--                           job_rejected, job_expiring, job_expired, job_closed,
--                           account_request, security_alert
--   security_alert          role or membership changes, ownership transfer,
--                           password change and email change on work accounts
-- Personal email switches (0020) are honoured; security and account notices
-- always go.
-- =============================================================================

create table if not exists public.email_outbox (
  id            bigint generated always as identity primary key,
  to_user       uuid references public.profiles (id) on delete set null,
  to_email      text not null check (to_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' and char_length(to_email) <= 254),
  template      text not null check (template in ('company_welcome', 'team_welcome', 'team_invitation',
                                                  'verification_submitted', 'job_submitted', 'notification',
                                                  'security_alert')),
  subject       text not null check (char_length(subject) between 1 and 200),
  body_text     text not null check (char_length(body_text) between 1 and 4000),
  action_path   text check (action_path is null or (action_path ~ '^/' and char_length(action_path) <= 300)),
  action_label  text check (action_label is null or char_length(action_label) <= 60),
  org_id        uuid references public.organizations (id) on delete set null,
  kind          public.notification_kind,
  -- The same logical email is queued once, however many times its trigger fires.
  dedupe_key    text unique,
  status        text not null default 'pending'
                  check (status in ('pending', 'sending', 'sent', 'dead')),
  attempts      int not null default 0,
  max_attempts  int not null default 6 check (max_attempts between 1 and 10),
  next_attempt_at timestamptz not null default now(),
  locked_at     timestamptz,
  last_error    text check (last_error is null or char_length(last_error) <= 1000),
  provider_message_id text,
  created_at    timestamptz not null default now(),
  sent_at       timestamptz
);
create index if not exists email_outbox_due on public.email_outbox (next_attempt_at) where status in ('pending', 'sending');
create index if not exists email_outbox_user on public.email_outbox (to_user, created_at desc);
alter table public.email_outbox enable row level security;
-- No policies: clients can neither read nor write the outbox.
revoke all on public.email_outbox from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Queueing
-- ---------------------------------------------------------------------------
create or replace function public.enqueue_email(
  p_user uuid, p_email text, p_template text, p_subject text, p_body text,
  p_action_path text default null, p_action_label text default null,
  p_org uuid default null, p_kind public.notification_kind default null, p_dedupe text default null
) returns bigint language plpgsql security definer set search_path = public as $$
declare v_email text := lower(btrim(coalesce(p_email, '')));
        v_id bigint;
begin
  if v_email = '' and p_user is not null then
    select lower(email) into v_email from public.profiles where id = p_user;
  end if;
  if v_email is null or v_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    return null;  -- nowhere to send it; never fail the business change over an email
  end if;
  if p_user is not null and p_kind is not null and not public.wants_notification(p_user, p_kind, 'email') then
    return null;
  end if;
  insert into public.email_outbox (to_user, to_email, template, subject, body_text, action_path, action_label,
                                   org_id, kind, dedupe_key)
  values (p_user, v_email, p_template, left(p_subject, 200), left(p_body, 4000),
          left(p_action_path, 300), left(p_action_label, 60), p_org, p_kind, p_dedupe)
  on conflict (dedupe_key) do nothing
  returning id into v_id;
  return v_id;
end $$;

-- Which in-app notices also go by email, and the button text for them.
create or replace function public.email_for_notification(p_kind public.notification_kind)
returns text language sql immutable set search_path = public as $$
  select case p_kind::text
    when 'organization_verified' then 'Open your workspace'
    when 'organization_rejected' then 'Review your details'
    when 'job_approved' then 'View the vacancy'
    when 'job_rejected' then 'Edit the vacancy'
    when 'job_expiring' then 'Renew the vacancy'
    when 'job_expired' then 'Renew the vacancy'
    when 'job_closed' then 'View the vacancy'
    when 'account_request' then 'Open settings'
    when 'security_alert' then 'Review your account'
  end
$$;

-- push_notification (0020) now also queues the email copy for company members.
-- Notices to administrators (p_org null) stay in-app, except security alerts.
create or replace function public.push_notification(
  p_user uuid, p_kind public.notification_kind, p_title text, p_body text,
  p_link text, p_entity_type text, p_entity_id text, p_org uuid
) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_user is null then return; end if;
  if public.email_for_notification(p_kind) is not null and (p_org is not null or p_kind = 'security_alert') then
    perform public.enqueue_email(p_user, null, case when p_kind = 'security_alert' then 'security_alert' else 'notification' end,
      p_title, coalesce(p_body, p_title), p_link, public.email_for_notification(p_kind), p_org, p_kind, null);
  end if;
  if not public.wants_notification(p_user, p_kind, 'in_app') then return; end if;
  insert into public.notifications (user_id, kind, title, body, link, entity_type, entity_id, org_id)
  values (p_user, p_kind, left(p_title, 200), left(p_body, 1000), left(p_link, 300), p_entity_type, p_entity_id, p_org);
end $$;

-- ---------------------------------------------------------------------------
-- Event triggers
-- ---------------------------------------------------------------------------

-- Welcome emails.
create or replace function public.email_on_member_joined()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_org text;
begin
  if new.status <> 'active' then return new; end if;
  select name into v_org from public.organizations where id = new.org_id;
  if new.role = 'owner' then
    perform public.enqueue_email(new.user_id, null, 'company_welcome',
      'Welcome to Hiriza, ' || coalesce(v_org, 'your organization'),
      'Your organization ' || coalesce(v_org, '') || ' is set up on Hiriza.' || E'\n\n'
      || 'Next: complete your company profile and submit your business details for verification. '
      || 'You can draft vacancies straight away; they can be submitted for review once Hiriza verifies your business.',
      '/company/profile', 'Complete your profile', new.org_id, null, 'company_welcome:' || new.org_id);
  else
    perform public.enqueue_email(new.user_id, null, 'team_welcome',
      'You joined ' || coalesce(v_org, 'a team') || ' on Hiriza',
      'You are now a ' || replace(new.role::text, '_', ' ') || ' at ' || coalesce(v_org, 'your organization') || '.',
      '/company', 'Open the workspace', new.org_id, null, 'team_welcome:' || new.org_id || ':' || new.user_id);
  end if;
  return new;
end $$;
drop trigger if exists organization_members_email_joined on public.organization_members;
create trigger organization_members_email_joined after insert on public.organization_members
  for each row execute function public.email_on_member_joined();

-- Security alerts on membership changes, to the person affected.
create or replace function public.alert_on_member_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_org text; v_msg text;
begin
  if new.role is not distinct from old.role and new.status is not distinct from old.status then
    return new;
  end if;
  select name into v_org from public.organizations where id = new.org_id;
  v_msg := case
    when new.role = 'owner' and old.role <> 'owner' then 'You are now the owner of ' || v_org || '.'
    when old.role = 'owner' and new.role <> 'owner' then 'You are no longer the owner of ' || v_org
         || '. Your role is now ' || replace(new.role::text, '_', ' ') || '.'
    when new.status = 'removed' and old.status <> 'removed' then 'You no longer have access to ' || v_org || '.'
    when new.status = 'suspended' and old.status <> 'suspended' then 'Your access to ' || v_org || ' was suspended.'
    when new.status = 'active' and old.status <> 'active' then 'Your access to ' || v_org || ' is active again.'
    else 'Your role at ' || v_org || ' changed from ' || replace(old.role::text, '_', ' ')
         || ' to ' || replace(new.role::text, '_', ' ') || '.'
  end;
  perform public.push_notification(new.user_id, 'security_alert', 'Your access changed: ' || v_org,
    v_msg || ' If you did not expect this, contact your organization''s owner.',
    '/company/settings', 'organization_members', new.user_id::text, new.org_id);
  return new;
end $$;
drop trigger if exists organization_members_alert on public.organization_members;
create trigger organization_members_alert after update of role, status on public.organization_members
  for each row execute function public.alert_on_member_change();

-- Password and email changes on work accounts.
create or replace function public.alert_on_auth_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_work boolean;
begin
  select account_kind = 'work' into v_work from public.profiles where id = new.id;
  if not coalesce(v_work, false) then return new; end if;
  if new.encrypted_password is distinct from old.encrypted_password then
    perform public.push_notification(new.id, 'security_alert', 'Your Hiriza password was changed',
      'The password for ' || coalesce(new.email, 'your account') || ' was changed on '
      || to_char(now() at time zone 'UTC', 'DD Mon YYYY at HH24:MI') || ' UTC. If this was not you, reset it now and tell your organization''s owner.',
      '/company/settings', 'auth.users', new.id::text, null);
  end if;
  if new.email is distinct from old.email and old.email is not null then
    -- To the OLD address: whoever controls the new one already knows.
    perform public.enqueue_email(new.id, old.email, 'security_alert', 'The email on your Hiriza account was changed',
      'The sign-in email for your Hiriza account was changed from ' || old.email || ' to ' || coalesce(new.email, '') || '. '
      || 'If this was not you, contact Hiriza support immediately.',
      null, null, null, 'security_alert', 'email_changed:' || new.id || ':' || md5(coalesce(new.email, '')));
  end if;
  return new;
end $$;
drop trigger if exists auth_users_security_alert on auth.users;
create trigger auth_users_security_alert after update of encrypted_password, email on auth.users
  for each row execute function public.alert_on_auth_change();

-- Team invitations: to the invitee, with the link, on create and on every resend.
create or replace function public.email_on_invitation()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_org text; v_by text;
begin
  if tg_op = 'UPDATE' and new.token is not distinct from old.token then return new; end if;
  if new.accepted_at is not null or new.revoked_at is not null then return new; end if;
  select name into v_org from public.organizations where id = new.org_id;
  select full_name into v_by from public.profiles where id = new.invited_by;
  perform public.enqueue_email(null, new.email, 'team_invitation',
    coalesce(v_by, 'A colleague') || ' invited you to ' || coalesce(v_org, 'a team') || ' on Hiriza',
    coalesce(v_by, 'A colleague') || ' invited you to join ' || coalesce(v_org, 'their organization')
    || ' on Hiriza as a ' || replace(new.role::text, '_', ' ') || '.' || E'\n\n'
    || 'Sign in or create a work account with this email address (' || new.email || '), then open the link. '
    || 'The invitation expires on ' || to_char(new.expires_at, 'DD Mon YYYY') || '.'
    || case when new.send_count > 1 then E'\n\nThis replaces an earlier invitation; the earlier link no longer works.' else '' end,
    '/company/join?token=' || new.token, 'Accept the invitation', new.org_id, null,
    'invitation:' || new.id || ':' || new.send_count);
  return new;
end $$;
drop trigger if exists organization_invitations_email on public.organization_invitations;
create trigger organization_invitations_email after insert or update of token on public.organization_invitations
  for each row execute function public.email_on_invitation();

-- Verification submitted: confirmation to the people who manage the profile.
create or replace function public.email_on_verification_submitted()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_uid uuid; v_org text;
begin
  select name into v_org from public.organizations where id = new.org_id;
  for v_uid in select * from public.org_recipients(new.org_id, 'org.profile') loop
    perform public.enqueue_email(v_uid, null, 'verification_submitted',
      'We received ' || coalesce(v_org, 'your') || '''s verification request',
      'Thank you. Hiriza is reviewing the business details for ' || coalesce(v_org, 'your organization')
      || ' (attempt ' || new.attempt || '). We will email you when there is a decision. '
      || 'Until then you can keep drafting vacancies.',
      '/company/profile', 'View the request', new.org_id, 'organization_verified',
      'verification_submitted:' || new.id || ':' || v_uid);
  end loop;
  return new;
end $$;
drop trigger if exists verification_submissions_email on public.verification_submissions;
create trigger verification_submissions_email after insert on public.verification_submissions
  for each row execute function public.email_on_verification_submitted();

-- A vacancy entering review: confirmation to the vacancy team.
create or replace function public.email_on_job_submitted()
returns trigger language plpgsql security definer set search_path = public as $$
declare j public.jobs; v_uid uuid;
begin
  if new.to_status <> 'pending_review' then return new; end if;
  select * into j from public.jobs where id = new.job_id;
  for v_uid in select * from public.org_recipients(j.org_id, 'job.write') loop
    perform public.enqueue_email(v_uid, null, 'job_submitted',
      'Submitted for review: ' || j.title,
      '"' || j.title || '" is waiting for a Hiriza moderator. Candidates cannot see it yet. '
      || 'You will hear back when it is approved or if it needs changes.',
      '/company/jobs/' || j.id, 'View the vacancy', j.org_id, 'job_approved',
      'job_submitted:' || new.id || ':' || v_uid);
  end loop;
  return new;
end $$;
drop trigger if exists job_status_history_email on public.job_status_history;
create trigger job_status_history_email after insert on public.job_status_history
  for each row execute function public.email_on_job_submitted();

-- Wording now that vacancies are moderated.
create or replace function public.notify_organization_reviewed()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_uid uuid;
begin
  if new.verification_status = old.verification_status then return new; end if;
  if new.verification_status not in ('verified','rejected') then return new; end if;

  for v_uid in select user_id from public.organization_members
                where org_id = new.id and status = 'active' loop
    if new.verification_status = 'verified' then
      perform public.push_notification(
        v_uid, 'organization_verified', new.name || ' is verified',
        'You can now submit vacancies for review and search candidates who have chosen to be discoverable.',
        '/company', 'organizations', new.id::text, new.id);
    else
      perform public.push_notification(
        v_uid, 'organization_rejected', 'Verification needs attention',
        coalesce(new.verification_note, 'Your verification request was not approved.')
        || ' Update your details and submit again.',
        '/company/profile', 'organizations', new.id::text, new.id);
    end if;
  end loop;
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Worker interface (service role only)
-- ---------------------------------------------------------------------------
create or replace function public.email_backoff(p_attempts int)
returns interval language sql immutable set search_path = public as $$
  select case greatest(p_attempts, 1)
    when 1 then interval '1 minute' when 2 then interval '5 minutes' when 3 then interval '30 minutes'
    when 4 then interval '2 hours' else interval '6 hours' end
$$;

create or replace function public.email_claim_batch(p_limit int default 20)
returns table (id bigint, to_email text, template text, subject text, body_text text,
               action_path text, action_label text, attempts int)
language plpgsql security definer set search_path = public as $$
begin
  return query
    with due as (
      select o.id from public.email_outbox o
       where (o.status = 'pending' and o.next_attempt_at <= now())
          or (o.status = 'sending' and o.locked_at < now() - interval '10 minutes')
       order by o.next_attempt_at
       limit least(greatest(coalesce(p_limit, 20), 1), 100)
       for update skip locked
    )
    update public.email_outbox o
       set status = 'sending', locked_at = now(), attempts = o.attempts + 1
      from due where o.id = due.id
    returning o.id, o.to_email, o.template, o.subject, o.body_text, o.action_path, o.action_label, o.attempts;
end $$;

create or replace function public.email_mark_sent(p_id bigint, p_provider_id text)
returns void language sql security definer set search_path = public as $$
  update public.email_outbox
     set status = 'sent', sent_at = now(), locked_at = null, last_error = null,
         provider_message_id = left(p_provider_id, 200)
   where id = p_id and status = 'sending';
$$;

-- p_retryable false (for example an invalid address) stops at once.
create or replace function public.email_mark_failed(p_id bigint, p_error text, p_retryable boolean default true)
returns text language plpgsql security definer set search_path = public as $$
declare o public.email_outbox; v_status text;
begin
  select * into o from public.email_outbox where id = p_id for update;
  if not found or o.status <> 'sending' then return null; end if;
  v_status := case when not coalesce(p_retryable, true) or o.attempts >= o.max_attempts then 'dead' else 'pending' end;
  update public.email_outbox
     set status = v_status, locked_at = null, last_error = left(coalesce(p_error, 'unknown error'), 1000),
         next_attempt_at = case when v_status = 'pending' then now() + public.email_backoff(o.attempts) else next_attempt_at end
   where id = p_id;
  return v_status;
end $$;

-- ---------------------------------------------------------------------------
-- Administrator visibility
-- ---------------------------------------------------------------------------
create or replace function public.admin_email_outbox_summary()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'counts', coalesce((select jsonb_object_agg(status, n) from (
                 select status, count(*) n from public.email_outbox group by status) x), '{}'::jsonb),
    'oldest_pending', (select min(created_at) from public.email_outbox where status in ('pending', 'sending')),
    'recent_failures', coalesce((select jsonb_agg(jsonb_build_object(
                 'id', id, 'template', template, 'to_email', to_email, 'attempts', attempts,
                 'status', status, 'last_error', last_error, 'created_at', created_at) order by created_at desc)
               from (select * from public.email_outbox where last_error is not null
                      order by created_at desc limit 50) f), '[]'::jsonb));
end $$;

create or replace function public.admin_retry_email(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  update public.email_outbox
     set status = 'pending', next_attempt_at = now(), max_attempts = least(attempts + 3, 10), locked_at = null
   where id = p_id and status = 'dead';
  if not found then
    raise exception 'Only an email that has stopped retrying can be queued again.' using errcode = 'GZ001';
  end if;
  perform public.org_audit((select org_id from public.email_outbox where id = p_id), 'admin.email_requeued',
                           'email_outbox', p_id::text, '{}'::jsonb);
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.enqueue_email(uuid, text, text, text, text, text, text, uuid, public.notification_kind, text),
  public.push_notification(uuid, public.notification_kind, text, text, text, text, text, uuid),
  public.email_on_member_joined(), public.alert_on_member_change(), public.alert_on_auth_change(),
  public.email_on_invitation(), public.email_on_verification_submitted(), public.email_on_job_submitted(),
  public.email_claim_batch(int), public.email_mark_sent(bigint, text), public.email_mark_failed(bigint, text, boolean),
  public.admin_email_outbox_summary(), public.admin_retry_email(bigint)
  from public, anon, authenticated;
grant execute on function public.admin_email_outbox_summary(), public.admin_retry_email(bigint) to authenticated;
grant execute on function public.email_claim_batch(int), public.email_mark_sent(bigint, text),
  public.email_mark_failed(bigint, text, boolean) to service_role;
