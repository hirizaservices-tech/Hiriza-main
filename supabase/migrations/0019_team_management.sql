-- =============================================================================
-- 0019  Team management (Phase 8)
--
-- Additive and backward compatible: every existing function keeps its signature.
--
--   * Invitations can be resent. Resending issues a fresh link (the old one stops
--     working), restarts the 14-day expiry, and is rate limited: once every 10
--     minutes and at most 5 times per invitation.
--   * An expired invitation no longer blocks inviting the same address again; it
--     is withdrawn automatically. An open one does, with a pointer to "Resend".
--   * org_list_invitations() gives each invitation a clear state (open, expired,
--     accepted, revoked). The joining link is returned for open invitations only.
--   * Company admins are managed by the owner: only the owner can invite, promote
--     to, demote from, suspend or remove the company admin role.
--   * Removing a member also takes them off upcoming interview panels and clears
--     them as hiring manager, so nothing keeps pointing at a former colleague.
--   * A member who is not the owner can leave an organization themselves.
--   * An invitee who already has a Hiriza account gets an in-app notification.
--     The email itself is sent through the outbox added in 0021.
-- =============================================================================

alter table public.organization_invitations
  add column if not exists send_count   int not null default 1 check (send_count between 1 and 6),
  add column if not exists last_sent_at timestamptz not null default now();

-- Who may manage a member or invitation with this role.
create or replace function public.can_manage_role(p_org uuid, p_role public.org_role)
returns boolean language sql stable security definer set search_path = public as $$
  select public.org_can(p_org, 'org.members')
     and (p_role not in ('owner', 'company_admin') or public.org_role_of(p_org) = 'owner')
$$;

create or replace function public.org_invite_member(p_org uuid, p_email text, p_role public.org_role, p_job_title text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_id    uuid;
  v_open  public.organization_invitations;
begin
  perform public.require_org_capability(p_org, 'org.members');
  if v_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' or char_length(v_email) > 200 then
    raise exception 'Enter a valid email address.' using errcode = 'GZ001';
  end if;
  if p_role is null then
    raise exception 'Choose a role.' using errcode = 'GZ001';
  end if;
  if p_role = 'owner' then
    raise exception 'Ownership is transferred, not invited.' using errcode = 'GZ001';
  end if;
  if not public.can_manage_role(p_org, p_role) then
    raise exception 'Only the owner can add a company admin.' using errcode = 'GZ001';
  end if;

  if exists (
    select 1 from public.organization_members m join public.profiles p on p.id = m.user_id
     where m.org_id = p_org and lower(p.email) = v_email and m.status in ('active','invited','suspended')
  ) then
    raise exception 'That person is already on your team.' using errcode = 'GZ001';
  end if;

  select * into v_open from public.organization_invitations
   where org_id = p_org and lower(email) = v_email and accepted_at is null and revoked_at is null
   for update;
  if found then
    if v_open.expires_at > now() then
      raise exception 'An invitation to that address is still open. Resend it instead.' using errcode = 'GZ001';
    end if;
    update public.organization_invitations set revoked_at = now() where id = v_open.id;
    perform public.org_audit(p_org, 'organization.invitation_expired_replaced', 'organization_invitations',
                             v_open.id::text, jsonb_build_object('email', v_email));
  end if;

  if (select count(*) from public.organization_invitations
       where org_id = p_org and accepted_at is null and revoked_at is null and expires_at > now()) >= 50 then
    raise exception 'You have 50 open invitations. Withdraw some before sending more.' using errcode = 'GZ001';
  end if;

  insert into public.organization_invitations (org_id, email, role, job_title, invited_by)
  values (p_org, v_email, p_role, left(nullif(btrim(p_job_title), ''), 120), auth.uid())
  returning id into v_id;

  perform public.org_audit(p_org, 'organization.member_invited', 'organization_invitations', v_id::text,
                           jsonb_build_object('email', v_email, 'role', p_role));
  return v_id;
end $$;

create or replace function public.org_resend_invitation(p_invitation uuid)
returns void language plpgsql security definer set search_path = public as $$
declare inv public.organization_invitations;
begin
  select * into inv from public.organization_invitations where id = p_invitation for update;
  if not found then
    raise exception 'That invitation no longer exists.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(inv.org_id, 'org.members');
  if not public.can_manage_role(inv.org_id, inv.role) then
    raise exception 'Only the owner can manage company admin invitations.' using errcode = 'GZ001';
  end if;
  if inv.accepted_at is not null then
    raise exception 'That invitation has already been accepted.' using errcode = 'GZ001';
  end if;
  if inv.revoked_at is not null then
    raise exception 'That invitation was withdrawn. Send a new one.' using errcode = 'GZ001';
  end if;
  if inv.last_sent_at > now() - interval '10 minutes' then
    raise exception 'That invitation was sent a few minutes ago. Try again in 10 minutes.' using errcode = 'GZ001';
  end if;
  if inv.send_count >= 6 then
    raise exception 'That invitation has been resent 5 times. Withdraw it and send a new one if needed.'
      using errcode = 'GZ001';
  end if;

  update public.organization_invitations
     set token = replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
         expires_at = now() + interval '14 days',
         send_count = send_count + 1,
         last_sent_at = now()
   where id = p_invitation;

  perform public.org_audit(inv.org_id, 'organization.invitation_resent', 'organization_invitations',
                           p_invitation::text, jsonb_build_object('email', inv.email, 'send_count', inv.send_count + 1));
end $$;

create or replace function public.org_revoke_invitation(p_invitation uuid)
returns void language plpgsql security definer set search_path = public as $$
declare inv public.organization_invitations;
begin
  select * into inv from public.organization_invitations where id = p_invitation for update;
  if not found then
    raise exception 'That invitation no longer exists.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(inv.org_id, 'org.members');
  if not public.can_manage_role(inv.org_id, inv.role) then
    raise exception 'Only the owner can manage company admin invitations.' using errcode = 'GZ001';
  end if;
  if inv.accepted_at is not null then
    raise exception 'That invitation has already been accepted.' using errcode = 'GZ001';
  end if;
  if inv.revoked_at is not null then
    return;
  end if;
  update public.organization_invitations set revoked_at = now() where id = p_invitation;
  perform public.org_audit(inv.org_id, 'organization.invitation_revoked', 'organization_invitations',
                           p_invitation::text, jsonb_build_object('email', inv.email));
end $$;

create or replace function public.org_list_invitations(p_org uuid, p_include_closed boolean default false)
returns table (
  invitation_id uuid,
  email         text,
  role          public.org_role,
  job_title     text,
  state         text,
  token         text,
  expires_at    timestamptz,
  created_at    timestamptz,
  last_sent_at  timestamptz,
  send_count    int,
  can_resend    boolean,
  invited_by_name text
)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'org.members');
  return query
    select i.id, i.email, i.role, i.job_title, s.state,
           case when s.state = 'open' then i.token end,
           i.expires_at, i.created_at, i.last_sent_at, i.send_count,
           (s.state in ('open', 'expired') and i.send_count < 6
            and i.last_sent_at <= now() - interval '10 minutes'
            and public.can_manage_role(p_org, i.role)),
           (select full_name from public.profiles where id = i.invited_by)
      from public.organization_invitations i
      cross join lateral (select case
          when i.accepted_at is not null then 'accepted'
          when i.revoked_at is not null then 'revoked'
          when i.expires_at <= now() then 'expired'
          else 'open' end as state) s
     where i.org_id = p_org
       and (p_include_closed or s.state in ('open', 'expired'))
     order by i.created_at desc
     limit 200;
end $$;

-- An invitee who already has an account hears about it in the app as well.
create or replace function public.notify_invitation()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_user uuid; v_org text;
begin
  if tg_op = 'UPDATE' and new.token is not distinct from old.token then
    return new;
  end if;
  if new.accepted_at is not null or new.revoked_at is not null then
    return new;
  end if;
  select id into v_user from public.profiles where lower(email) = lower(new.email) limit 1;
  if v_user is null then return new; end if;
  select name into v_org from public.organizations where id = new.org_id;
  perform public.push_notification(v_user, 'team_invitation',
    'You are invited to join ' || coalesce(v_org, 'a team') || ' on Hiriza',
    'Open the invitation to accept. It expires on ' || to_char(new.expires_at, 'DD Mon YYYY') || '.',
    '/company/join?token=' || new.token, 'organization_invitations', new.id::text, new.org_id);
  return new;
end $$;
drop trigger if exists organization_invitations_notify on public.organization_invitations;
create trigger organization_invitations_notify after insert or update of token on public.organization_invitations
  for each row execute function public.notify_invitation();

-- Removing someone tidies what points at them.
create or replace function public.detach_member(p_org uuid, p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from public.interview_assignments ia
   using public.company_interviews i
   where ia.interview_id = i.id and i.org_id = p_org and ia.user_id = p_user
     and i.status in ('scheduled', 'rescheduled') and i.scheduled_at > now();
  perform public.set_job_actor('company', 'Hiring manager left the team.');
  update public.jobs set hiring_manager_id = null
   where org_id = p_org and hiring_manager_id = p_user;
end $$;

create or replace function public.org_set_member_role(p_org uuid, p_user uuid, p_role public.org_role)
returns void language plpgsql security definer set search_path = public as $$
declare v_old public.org_role;
begin
  perform public.require_org_capability(p_org, 'org.members');
  select role into v_old from public.organization_members
   where org_id = p_org and user_id = p_user and status <> 'removed' for update;
  if v_old is null then
    raise exception 'That person is not on your team.' using errcode = 'GZ001';
  end if;
  if p_user = auth.uid() then
    raise exception 'You cannot change your own role.' using errcode = 'GZ001';
  end if;
  if p_role is null then
    raise exception 'Choose a role.' using errcode = 'GZ001';
  end if;
  if p_role = 'owner' then
    raise exception 'Use the ownership transfer action instead.' using errcode = 'GZ001';
  end if;
  if v_old = 'owner' then
    raise exception 'Transfer ownership before changing the owner''s role.' using errcode = 'GZ001';
  end if;
  if not public.can_manage_role(p_org, v_old) or not public.can_manage_role(p_org, p_role) then
    raise exception 'Only the owner can add or change a company admin.' using errcode = 'GZ001';
  end if;
  if v_old = p_role then
    return;
  end if;

  update public.organization_members set role = p_role
   where org_id = p_org and user_id = p_user;
  perform public.org_audit(p_org, 'organization.member_role_changed', 'organization_members', p_user::text,
                           jsonb_build_object('old', v_old, 'new', p_role));
end $$;

create or replace function public.org_set_member_status(p_org uuid, p_user uuid, p_status public.org_member_status)
returns void language plpgsql security definer set search_path = public as $$
declare v_role public.org_role; v_old public.org_member_status;
begin
  perform public.require_org_capability(p_org, 'org.members');
  if p_status is null or p_status not in ('active','suspended','removed') then
    raise exception 'Unknown status.' using errcode = 'GZ001';
  end if;
  if p_user = auth.uid() then
    raise exception 'You cannot change your own membership.' using errcode = 'GZ001';
  end if;
  select role, status into v_role, v_old from public.organization_members
   where org_id = p_org and user_id = p_user for update;
  if v_role is null then
    raise exception 'That person is not on your team.' using errcode = 'GZ001';
  end if;
  if v_role = 'owner' and p_status <> 'active' then
    raise exception 'Transfer ownership before removing the owner.' using errcode = 'GZ001';
  end if;
  if not public.can_manage_role(p_org, v_role) then
    raise exception 'Only the owner can suspend or remove a company admin.' using errcode = 'GZ001';
  end if;
  if v_old = 'removed' and p_status <> 'removed' then
    raise exception 'That person has left the team. Invite them again instead.' using errcode = 'GZ001';
  end if;
  if v_old = p_status then
    return;
  end if;

  update public.organization_members set status = p_status
   where org_id = p_org and user_id = p_user;
  if p_status = 'removed' then
    perform public.detach_member(p_org, p_user);
  end if;
  perform public.org_audit(p_org, 'organization.member_status_changed', 'organization_members', p_user::text,
                           jsonb_build_object('status', p_status, 'old_status', v_old, 'role', v_role));
end $$;

create or replace function public.org_leave_organization(p_org uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_role public.org_role;
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select role into v_role from public.organization_members
   where org_id = p_org and user_id = auth.uid() and status in ('active', 'suspended') for update;
  if v_role is null then
    raise exception 'You are not on this team.' using errcode = 'GZ001';
  end if;
  if v_role = 'owner' then
    raise exception 'Transfer ownership before you leave.' using errcode = 'GZ001';
  end if;
  update public.organization_members set status = 'removed'
   where org_id = p_org and user_id = auth.uid();
  perform public.detach_member(p_org, auth.uid());
  perform public.org_audit(p_org, 'organization.member_left', 'organization_members', auth.uid()::text,
                           jsonb_build_object('role', v_role));
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.can_manage_role(uuid, public.org_role), public.notify_invitation(), public.detach_member(uuid, uuid),
  public.org_resend_invitation(uuid), public.org_list_invitations(uuid, boolean), public.org_leave_organization(uuid)
  from public, anon, authenticated;
grant execute on function
  public.org_resend_invitation(uuid), public.org_list_invitations(uuid, boolean), public.org_leave_organization(uuid)
  to authenticated;
