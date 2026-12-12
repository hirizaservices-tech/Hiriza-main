-- =============================================================================
-- 0027  Team-chat notifications: Slack, Microsoft Teams and signed webhooks
--
-- An organization can connect up to 10 destinations and choose which events
-- each one receives. Deliveries go through an outbox, exactly like email (0021):
-- written in the same transaction as the event, sent by the send-webhooks Edge
-- Function, retried with the same backoff, dead after 6 attempts. A destination
-- that fails 10 deliveries in a row is paused automatically.
--
-- PRIVACY. Chat channels are often wider than the hiring team, so messages carry
-- the vacancy title, what happened and a link into Hiriza. They never carry a
-- candidate's name, email, phone, resume or answers. Opening the link requires
-- signing in, and the usual permissions apply.
--
-- SECURITY.
--   * Destination URLs are secrets (anyone holding a Slack URL can post to it).
--     They are stored in a table no client can read; the API shows only a hint.
--   * Slack URLs must be https://hooks.slack.com/services/...; Teams URLs must be
--     on *.webhook.office.com or *.logic.azure.com (Teams Workflows); generic URLs
--     must be https on port 443 with a public host name (no IP literals,
--     localhost or internal names). The Edge Function re-checks and does not
--     follow redirects, so a destination cannot bounce a request elsewhere.
--   * Generic webhooks are signed (HMAC-SHA256 over "<timestamp>.<body>") with a
--     per-destination secret that is shown once, when it is created or rotated.
--
-- WhatsApp has no free incoming-webhook option; connect it through a generic
-- webhook to a provider such as Twilio, Zapier or Make.
-- =============================================================================

create table if not exists public.organization_webhooks (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references public.organizations (id) on delete cascade,
  channel     text not null check (channel in ('slack', 'teams', 'generic')),
  label       text not null check (char_length(btrim(label)) between 1 and 80),
  url         text not null check (char_length(url) between 12 and 1000),
  secret      text,
  events      text[] not null check (cardinality(events) between 1 and 20),
  active      boolean not null default true,
  created_by  uuid references public.profiles (id) on delete set null,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  last_success_at timestamptz,
  last_failure_at timestamptz,
  last_error  text check (last_error is null or char_length(last_error) <= 500),
  consecutive_failures int not null default 0,
  last_test_at timestamptz
);
create index if not exists organization_webhooks_org on public.organization_webhooks (org_id) where active;
alter table public.organization_webhooks enable row level security;
-- No policies and no grants: URLs and secrets are reachable only through the RPCs below.
revoke all on public.organization_webhooks from anon, authenticated;

create table if not exists public.webhook_deliveries (
  id            bigint generated always as identity primary key,
  webhook_id    uuid not null references public.organization_webhooks (id) on delete cascade,
  org_id        uuid not null references public.organizations (id) on delete cascade,
  event         text not null,
  payload       jsonb not null,
  status        text not null default 'pending' check (status in ('pending', 'sending', 'sent', 'dead')),
  attempts      int not null default 0,
  max_attempts  int not null default 6 check (max_attempts between 1 and 10),
  next_attempt_at timestamptz not null default now(),
  locked_at     timestamptz,
  last_error    text check (last_error is null or char_length(last_error) <= 1000),
  created_at    timestamptz not null default now(),
  sent_at       timestamptz
);
create index if not exists webhook_deliveries_due on public.webhook_deliveries (next_attempt_at)
  where status in ('pending', 'sending');
alter table public.webhook_deliveries enable row level security;
revoke all on public.webhook_deliveries from anon, authenticated;

create or replace function public.webhook_events()
returns text[] language sql immutable set search_path = public as $$
  select array['application_received', 'interview_response', 'job_submitted', 'job_approved',
               'job_rejected', 'job_expiring', 'job_expired', 'job_closed', 'verification_decided']
$$;

-- Returns null when the URL is acceptable for the channel, otherwise the reason.
create or replace function public.webhook_url_problem(p_channel text, p_url text)
returns text language plpgsql immutable set search_path = public as $$
declare
  m text[];
  v_host text;
  v_port text;
  v_path text;
begin
  if p_url is null or char_length(p_url) > 1000 then
    return 'Enter the webhook URL.';
  end if;
  m := regexp_match(p_url, '^https://([A-Za-z0-9.-]+)(:[0-9]+)?(/[^\s]*)?$');
  if m is null then
    return 'The URL must start with https:// and contain no spaces.';
  end if;
  v_host := lower(m[1]); v_port := m[2]; v_path := coalesce(m[3], '/');
  if v_port is not null and v_port <> ':443' then
    return 'Only the standard https port is allowed.';
  end if;
  if p_channel = 'slack' then
    if v_host <> 'hooks.slack.com' or v_path !~ '^/services/[A-Za-z0-9/_-]+$' then
      return 'Use a Slack incoming-webhook URL (https://hooks.slack.com/services/...).';
    end if;
  elsif p_channel = 'teams' then
    if v_host !~ '(^|\.)webhook\.office\.com$' and v_host !~ '\.logic\.azure\.com$' then
      return 'Use a Microsoft Teams webhook URL (from a Teams workflow or connector).';
    end if;
  elsif p_channel = 'generic' then
    if v_host ~ '^[0-9.]+$' or v_host !~ '\.' or v_host ~ '(^|\.)(localhost|local|internal|localdomain|lan|home|corp|intranet)$'
       or v_host ~ '(^|\.)(supabase\.co|supabase\.in)$' then
      return 'Use a public https address with a domain name (no IP addresses or internal names).';
    end if;
  else
    return 'Choose Slack, Microsoft Teams or a generic webhook.';
  end if;
  return null;
end $$;

-- A short, non-secret hint for lists: host and the last 4 characters.
create or replace function public.webhook_url_hint(p_url text)
returns text language sql immutable set search_path = public as $$
  select coalesce((regexp_match(p_url, '^https://([^/:]+)'))[1], 'webhook') || '/…' || right(p_url, 4)
$$;

-- ---------------------------------------------------------------------------
-- Queueing (internal)
-- ---------------------------------------------------------------------------
create or replace function public.enqueue_webhook_event(
  p_org uuid, p_event text, p_title text, p_text text, p_link text, p_only uuid default null
) returns int language plpgsql security definer set search_path = public as $$
declare v_n int; v_org text;
begin
  select name into v_org from public.organizations where id = p_org;
  insert into public.webhook_deliveries (webhook_id, org_id, event, payload)
  select w.id, p_org, p_event, jsonb_build_object(
           'event', p_event, 'occurred_at', now(), 'organization', v_org,
           'title', left(p_title, 200), 'text', left(p_text, 1000),
           'link', case when p_link ~ '^/[^/]' then left(p_link, 300) end)
    from public.organization_webhooks w
   where w.org_id = p_org
     and (p_only is null and w.active and p_event = any (w.events) or w.id = p_only);
  get diagnostics v_n = row_count;
  return v_n;
end $$;

create or replace function public.webhook_on_application()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_title text;
begin
  select title into v_title from public.jobs where id = new.job_id;
  perform public.enqueue_webhook_event(new.org_id, 'application_received',
    'New application: ' || coalesce(v_title, 'a vacancy'),
    'A candidate applied to "' || coalesce(v_title, 'a vacancy') || '".',
    '/company/applicants/' || new.id);
  return new;
end $$;
drop trigger if exists applications_webhook on public.applications;
create trigger applications_webhook after insert on public.applications
  for each row execute function public.webhook_on_application();

create or replace function public.webhook_on_interview_response()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_title text;
begin
  if new.candidate_response is not distinct from old.candidate_response
     and new.candidate_suggested_slots is not distinct from old.candidate_suggested_slots then
    return new;
  end if;
  if new.candidate_response = 'pending' then return new; end if;
  select j.title into v_title from public.applications a join public.jobs j on j.id = a.job_id
   where a.id = new.application_id;
  perform public.enqueue_webhook_event(new.org_id, 'interview_response',
    'Interview reply: ' || coalesce(v_title, 'a vacancy'),
    'A candidate ' || case new.candidate_response
        when 'accepted' then 'accepted'
        when 'declined' then 'declined'
        else 'asked for another time for' end
    || ' ' || new.round_name || ' (' || coalesce(v_title, 'a vacancy') || ') on '
    || to_char(new.scheduled_at at time zone 'UTC', 'DD Mon YYYY at HH24:MI') || ' UTC.'
    || case when cardinality(new.candidate_suggested_slots) > 0
            then ' They suggested ' || cardinality(new.candidate_suggested_slots) || ' other time(s).' else '' end,
    '/company/interviews');
  return new;
end $$;
drop trigger if exists company_interviews_webhook on public.company_interviews;
create trigger company_interviews_webhook after update of candidate_response, candidate_suggested_slots
  on public.company_interviews for each row execute function public.webhook_on_interview_response();

create or replace function public.webhook_on_job_status()
returns trigger language plpgsql security definer set search_path = public as $$
declare j public.jobs; v_event text; v_text text;
begin
  select * into j from public.jobs where id = new.job_id;
  if not found then return new; end if;
  if new.to_status = 'pending_review' then
    v_event := 'job_submitted'; v_text := 'was submitted for review.';
  elsif new.to_status = 'published' and new.from_status = 'pending_review' then
    v_event := 'job_approved'; v_text := 'was approved and is live for candidates.';
  elsif new.to_status = 'rejected' then
    v_event := 'job_rejected'; v_text := 'needs changes before it can go live.';
  elsif new.to_status = 'expired' then
    v_event := 'job_expired'; v_text := 'expired and is no longer visible. It can be renewed.';
  elsif new.to_status = 'closed' then
    v_event := 'job_closed'; v_text := 'was closed.';
  else
    return new;
  end if;
  perform public.enqueue_webhook_event(j.org_id, v_event, 'Vacancy update: ' || j.title,
    '"' || j.title || '" ' || v_text, '/company/jobs/' || j.id);
  return new;
end $$;
drop trigger if exists job_status_history_webhook on public.job_status_history;
create trigger job_status_history_webhook after insert on public.job_status_history
  for each row execute function public.webhook_on_job_status();

create or replace function public.webhook_on_job_expiring()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if old.expiry_reminder_sent_at is null and new.expiry_reminder_sent_at is not null then
    perform public.enqueue_webhook_event(new.org_id, 'job_expiring', 'Vacancy expiring: ' || new.title,
      '"' || new.title || '" expires on ' || to_char(new.expires_at at time zone 'UTC', 'DD Mon YYYY') || '. Renew it to keep it live.',
      '/company/jobs/' || new.id);
  end if;
  return new;
end $$;
drop trigger if exists jobs_webhook_expiring on public.jobs;
create trigger jobs_webhook_expiring after update of expiry_reminder_sent_at on public.jobs
  for each row execute function public.webhook_on_job_expiring();

create or replace function public.webhook_on_verification()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.verification_status is distinct from old.verification_status
     and new.verification_status in ('verified', 'rejected') then
    perform public.enqueue_webhook_event(new.id, 'verification_decided',
      case when new.verification_status = 'verified' then new.name || ' is verified on Hiriza'
           else 'Verification needs attention' end,
      case when new.verification_status = 'verified'
           then 'Vacancies can now be submitted for review.'
           else 'Hiriza could not verify the business details yet. Open the company profile to see why.' end,
      '/company/profile');
  end if;
  return new;
end $$;
drop trigger if exists organizations_webhook on public.organizations;
create trigger organizations_webhook after update of verification_status on public.organizations
  for each row execute function public.webhook_on_verification();

-- ---------------------------------------------------------------------------
-- Management (owner and company admins: org.settings)
-- ---------------------------------------------------------------------------
create or replace function public.company_list_webhooks(p_org uuid)
returns table (webhook_id uuid, channel text, label text, url_hint text, events text[], active boolean,
               created_at timestamptz, last_success_at timestamptz, last_failure_at timestamptz,
               last_error text, consecutive_failures int, pending int)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'org.settings');
  return query
    select w.id, w.channel, w.label, public.webhook_url_hint(w.url), w.events, w.active, w.created_at,
           w.last_success_at, w.last_failure_at, w.last_error, w.consecutive_failures,
           (select count(*)::int from public.webhook_deliveries d
             where d.webhook_id = w.id and d.status in ('pending', 'sending'))
      from public.organization_webhooks w
     where w.org_id = p_org
     order by w.created_at;
end $$;

-- p_id null creates; otherwise updates. p_url null on update keeps the stored URL.
-- Returns {"webhook_id": ..., "secret": ...}; the secret only when a generic
-- destination is created (it is never returned again; rotate to get a new one).
create or replace function public.company_save_webhook(
  p_org uuid, p_id uuid, p_channel text, p_label text, p_url text, p_events text[], p_active boolean default true
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  w public.organization_webhooks;
  v_url text := nullif(btrim(coalesce(p_url, '')), '');
  v_events text[];
  v_problem text;
  v_secret text;
begin
  perform public.require_org_capability(p_org, 'org.settings');
  select coalesce(array_agg(distinct e order by e), '{}') into v_events
    from unnest(coalesce(p_events, '{}')) e where e = any (public.webhook_events());
  if cardinality(v_events) = 0 then
    raise exception 'Choose at least one event to send.' using errcode = 'GZ001';
  end if;
  if exists (select 1 from unnest(coalesce(p_events, '{}')) e where not (e = any (public.webhook_events()))) then
    raise exception 'One of the events is not recognised.' using errcode = 'GZ001';
  end if;
  if coalesce(char_length(btrim(p_label)), 0) not between 1 and 80 then
    raise exception 'Give the destination a name of up to 80 characters.' using errcode = 'GZ001';
  end if;

  if p_id is null then
    if (select count(*) from public.organization_webhooks where org_id = p_org) >= 10 then
      raise exception 'An organization can connect up to 10 destinations.' using errcode = 'GZ001';
    end if;
    v_problem := public.webhook_url_problem(p_channel, v_url);
    if v_problem is not null then
      raise exception '%', v_problem using errcode = 'GZ001';
    end if;
    if p_channel = 'generic' then
      v_secret := 'whsec_' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    end if;
    insert into public.organization_webhooks (org_id, channel, label, url, secret, events, active, created_by)
    values (p_org, p_channel, btrim(p_label), v_url, v_secret, v_events, coalesce(p_active, true), auth.uid())
    returning * into w;
    perform public.org_audit(p_org, 'organization.webhook_created', 'organization_webhooks', w.id::text,
      jsonb_build_object('channel', p_channel, 'host', public.webhook_url_hint(v_url), 'events', v_events));
    return jsonb_build_object('webhook_id', w.id, 'secret', v_secret);
  end if;

  select * into w from public.organization_webhooks where id = p_id and org_id = p_org for update;
  if not found then
    raise exception 'That destination no longer exists.' using errcode = 'GZ001';
  end if;
  if p_channel is distinct from w.channel then
    raise exception 'The type of a destination cannot change. Remove it and add a new one.' using errcode = 'GZ001';
  end if;
  if v_url is not null then
    v_problem := public.webhook_url_problem(w.channel, v_url);
    if v_problem is not null then
      raise exception '%', v_problem using errcode = 'GZ001';
    end if;
  end if;
  update public.organization_webhooks
     set label = btrim(p_label), url = coalesce(v_url, url), events = v_events,
         active = coalesce(p_active, active),
         consecutive_failures = case when coalesce(p_active, active) and not active then 0 else consecutive_failures end,
         updated_at = now()
   where id = p_id;
  perform public.org_audit(p_org, 'organization.webhook_updated', 'organization_webhooks', p_id::text,
    jsonb_build_object('url_changed', v_url is not null, 'events', v_events, 'active', coalesce(p_active, w.active)));
  return jsonb_build_object('webhook_id', p_id, 'secret', null);
end $$;

create or replace function public.company_delete_webhook(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare w public.organization_webhooks;
begin
  select * into w from public.organization_webhooks where id = p_id;
  if not found then
    raise exception 'That destination no longer exists.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(w.org_id, 'org.settings');
  delete from public.organization_webhooks where id = p_id;
  perform public.org_audit(w.org_id, 'organization.webhook_deleted', 'organization_webhooks', p_id::text,
    jsonb_build_object('channel', w.channel, 'host', public.webhook_url_hint(w.url)));
end $$;

create or replace function public.company_test_webhook(p_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare w public.organization_webhooks;
begin
  select * into w from public.organization_webhooks where id = p_id for update;
  if not found then
    raise exception 'That destination no longer exists.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(w.org_id, 'org.settings');
  if w.last_test_at > now() - interval '1 minute' then
    raise exception 'A test was sent a moment ago. Wait a minute and try again.' using errcode = 'GZ001';
  end if;
  update public.organization_webhooks set last_test_at = now() where id = p_id;
  perform public.enqueue_webhook_event(w.org_id, 'test', 'Test from Hiriza',
    'If you can read this, "' || w.label || '" is connected to Hiriza.', '/company/settings', p_id);
end $$;

create or replace function public.company_rotate_webhook_secret(p_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare w public.organization_webhooks; v_secret text;
begin
  select * into w from public.organization_webhooks where id = p_id for update;
  if not found then
    raise exception 'That destination no longer exists.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(w.org_id, 'org.settings');
  if w.channel <> 'generic' then
    raise exception 'Only generic webhooks are signed.' using errcode = 'GZ001';
  end if;
  v_secret := 'whsec_' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  update public.organization_webhooks set secret = v_secret, updated_at = now() where id = p_id;
  perform public.org_audit(w.org_id, 'organization.webhook_secret_rotated', 'organization_webhooks', p_id::text, '{}'::jsonb);
  return v_secret;
end $$;

-- ---------------------------------------------------------------------------
-- Worker interface (service role only), same contract as the email outbox
-- ---------------------------------------------------------------------------
create or replace function public.webhook_claim_batch(p_limit int default 20)
returns table (id bigint, channel text, url text, secret text, event text, payload jsonb, attempts int)
language plpgsql security definer set search_path = public as $$
begin
  update public.webhook_deliveries d
     set status = 'dead', locked_at = null,
         last_error = left(coalesce(d.last_error || ' | ', '') || 'Worker stopped while sending; no attempts left.', 1000)
   where d.status = 'sending' and d.locked_at < now() - interval '10 minutes' and d.attempts >= d.max_attempts;
  return query
    with due as (
      select d.id from public.webhook_deliveries d
        join public.organization_webhooks w on w.id = d.webhook_id
       where ((d.status = 'pending' and d.next_attempt_at <= now())
           or (d.status = 'sending' and d.locked_at < now() - interval '10 minutes'))
         and (w.active or d.event = 'test')
       order by d.next_attempt_at
       limit least(greatest(coalesce(p_limit, 20), 1), 100)
       for update of d skip locked
    )
    update public.webhook_deliveries d
       set status = 'sending', locked_at = now(), attempts = d.attempts + 1
      from due, public.organization_webhooks w
     where d.id = due.id and w.id = d.webhook_id
    returning d.id, w.channel, w.url, w.secret, d.event, d.payload, d.attempts;
end $$;

create or replace function public.webhook_mark_sent(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v_hook uuid;
begin
  update public.webhook_deliveries set status = 'sent', sent_at = now(), locked_at = null, last_error = null
   where id = p_id and status = 'sending'
  returning webhook_id into v_hook;
  update public.organization_webhooks
     set last_success_at = now(), consecutive_failures = 0, last_error = null
   where id = v_hook;
end $$;

create or replace function public.webhook_mark_failed(p_id bigint, p_error text, p_retryable boolean default true)
returns text language plpgsql security definer set search_path = public as $$
declare d public.webhook_deliveries; v_status text;
begin
  select * into d from public.webhook_deliveries where id = p_id for update;
  if not found or d.status <> 'sending' then return null; end if;
  v_status := case when not coalesce(p_retryable, true) or d.attempts >= d.max_attempts then 'dead' else 'pending' end;
  update public.webhook_deliveries
     set status = v_status, locked_at = null, last_error = left(coalesce(p_error, 'unknown error'), 1000),
         next_attempt_at = case when v_status = 'pending' then now() + public.email_backoff(d.attempts) else next_attempt_at end
   where id = p_id;
  if v_status = 'dead' then
    -- Ten dead deliveries in a row pause the destination; the team re-enables it in Settings.
    update public.organization_webhooks
       set last_failure_at = now(), last_error = left(coalesce(p_error, 'unknown error'), 500),
           consecutive_failures = consecutive_failures + 1,
           active = case when consecutive_failures + 1 >= 10 then false else active end
     where id = d.webhook_id;
  else
    update public.organization_webhooks
       set last_failure_at = now(), last_error = left(coalesce(p_error, 'unknown error'), 500)
     where id = d.webhook_id;
  end if;
  return v_status;
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.webhook_url_problem(text, text), public.webhook_url_hint(text),
  public.enqueue_webhook_event(uuid, text, text, text, text, uuid),
  public.webhook_on_application(), public.webhook_on_interview_response(), public.webhook_on_job_status(),
  public.webhook_on_job_expiring(), public.webhook_on_verification(),
  public.company_list_webhooks(uuid), public.company_save_webhook(uuid, uuid, text, text, text, text[], boolean),
  public.company_delete_webhook(uuid), public.company_test_webhook(uuid), public.company_rotate_webhook_secret(uuid),
  public.webhook_claim_batch(int), public.webhook_mark_sent(bigint), public.webhook_mark_failed(bigint, text, boolean)
  from public, anon, authenticated;
grant execute on function
  public.company_list_webhooks(uuid), public.company_save_webhook(uuid, uuid, text, text, text, text[], boolean),
  public.company_delete_webhook(uuid), public.company_test_webhook(uuid), public.company_rotate_webhook_secret(uuid)
  to authenticated;
grant execute on function public.webhook_events() to authenticated;
grant execute on function public.webhook_claim_batch(int), public.webhook_mark_sent(bigint),
  public.webhook_mark_failed(bigint, text, boolean) to service_role;
