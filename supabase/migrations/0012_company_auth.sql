-- Hiriza Company Side, Phase 1: company authentication.
--
-- 1. Recruiter details at registration: designation and a contact phone are
--    captured with the work account, and the organization name typed at signup
--    is kept so onboarding does not ask for it twice.
-- 2. Email verification is enforced on the SERVER. A work account whose email is
--    not confirmed cannot create an organization or accept an invitation.
--    Before this migration, an invitation bound to an email could be redeemed by
--    anyone who registered that address without proving they own it.
-- 3. A session check function the app calls on load and on focus, so a member
--    who is removed or suspended loses the workspace promptly.
--
-- Backward compatible: personal signups behave exactly as before.

-- ---------------------------------------------------------------------------
-- Registration details
-- ---------------------------------------------------------------------------
alter table public.profiles
  add column designation      text check (designation is null or char_length(designation) <= 120),
  add column signup_org_name  text check (signup_org_name is null or char_length(signup_org_name) <= 160);

-- Same rules as migration 0008, plus three optional, privilege-free details for
-- work accounts. A role is still never read from client metadata.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_requested text := lower(coalesce(new.raw_user_meta_data ->> 'account_kind', 'personal'));
  v_is_work   boolean := v_requested = 'work';
  v_name      text := nullif(btrim(coalesce(new.raw_user_meta_data ->> 'full_name', '')), '');
  v_title     text := nullif(btrim(coalesce(new.raw_user_meta_data ->> 'designation', '')), '');
  v_org_name  text := nullif(btrim(coalesce(new.raw_user_meta_data ->> 'organization_name', '')), '');
  v_phone     text := nullif(btrim(coalesce(new.raw_user_meta_data ->> 'contact_phone', '')), '');
begin
  insert into public.profiles (
    id, email, phone, full_name, account_kind, account_status, designation, signup_org_name
  ) values (
    new.id,
    new.email,
    coalesce(new.phone, case when v_is_work then left(v_phone, 30) end),
    left(v_name, 120),
    case when v_is_work then 'work' else 'personal' end::public.account_kind,
    case when v_is_work then 'pending' else 'active' end::public.account_status,
    case when v_is_work then left(v_title, 120) end,
    case when v_is_work then left(v_org_name, 160) end
  );

  insert into public.user_roles (user_id, role)
  values (new.id, case when v_is_work then 'company' else 'student' end::public.app_role);

  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Email confirmation, read from the authoritative auth record
-- ---------------------------------------------------------------------------

-- True when the caller's CURRENT auth email is confirmed. Reads auth.users rather
-- than profiles.email, because profiles.email is a copy taken at signup and does
-- not follow later email changes.
create or replace function public.my_email_confirmed()
returns boolean language sql stable security definer set search_path = public, auth as $$
  select exists (
    select 1 from auth.users u
     where u.id = auth.uid() and u.email_confirmed_at is not null
  )
$$;

create or replace function public.my_confirmed_email()
returns text language sql stable security definer set search_path = public, auth as $$
  select lower(u.email) from auth.users u
   where u.id = auth.uid() and u.email_confirmed_at is not null
$$;

-- Migration 0008's body, with two additions: the email must be confirmed, and the
-- owner's designation from signup becomes their job title in the organization.
create or replace function public.company_create_organization(
  p_name     text,
  p_website  text default null,
  p_industry text default null,
  p_size     text default null,
  p_contact_email text default null,
  p_registration_number text default null,
  p_tax_id   text default null,
  p_hq_city  text default null,
  p_hq_country text default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_base text;
  v_slug text;
  v_n    int := 0;
  v_org  uuid;
begin
  if not public.is_work_account() then
    raise exception 'Only work accounts can create an organization.' using errcode = 'GZ001';
  end if;
  if not public.my_email_confirmed() then
    raise exception 'Confirm your email address first. Check your inbox for the confirmation link.'
      using errcode = 'GZ001';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 160 then
    raise exception 'Enter your organization name (2-160 characters).' using errcode = 'GZ001';
  end if;
  if exists (
    select 1 from public.organization_members m
    where m.user_id = auth.uid() and m.role = 'owner' and m.status = 'active'
  ) then
    raise exception 'This account already owns an organization.' using errcode = 'GZ001';
  end if;

  v_base := public.slugify(v_name);
  if v_base is null or char_length(v_base) < 3 then
    v_base := 'org-' || substr(md5(v_name || auth.uid()::text), 1, 8);
  end if;
  v_slug := left(v_base, 60);
  while exists (select 1 from public.organizations where slug = v_slug) loop
    v_n := v_n + 1;
    v_slug := left(v_base, 54) || '-' || v_n;
  end loop;

  insert into public.organizations (
    slug, name, website_url, industry, company_size, contact_email,
    registration_number, tax_id, created_by, verification_status
  ) values (
    v_slug, v_name, nullif(btrim(p_website), ''), nullif(btrim(p_industry), ''),
    nullif(btrim(p_size), ''), nullif(btrim(lower(p_contact_email)), ''),
    nullif(btrim(p_registration_number), ''), nullif(btrim(p_tax_id), ''),
    auth.uid(), 'unverified'
  ) returning id into v_org;

  insert into public.organization_members (org_id, user_id, role, status, job_title)
  values (v_org, auth.uid(), 'owner', 'active',
          (select designation from public.profiles where id = auth.uid()));

  if nullif(btrim(coalesce(p_hq_city, '')), '') is not null
     and nullif(btrim(coalesce(p_hq_country, '')), '') is not null then
    insert into public.organization_locations (org_id, city, country, is_headquarters, label)
    values (v_org, btrim(p_hq_city), btrim(p_hq_country), true, 'Headquarters');
  end if;

  perform public.org_audit(v_org, 'organization.created', 'organizations', v_org::text,
                           jsonb_build_object('name', v_name, 'slug', v_slug));
  return v_org;
end $$;

-- Migration 0008's body, comparing against the CONFIRMED auth email instead of the
-- profile copy, so an invitation can only be redeemed by someone who has proved
-- they own the address it was sent to.
create or replace function public.org_accept_invitation(p_token text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  inv public.organization_invitations;
  v_email text;
begin
  if not public.is_work_account() then
    raise exception 'Sign in with your work account to accept this invitation.' using errcode = 'GZ001';
  end if;
  v_email := public.my_confirmed_email();
  if v_email is null then
    raise exception 'Confirm your email address before accepting an invitation.' using errcode = 'GZ001';
  end if;

  select * into inv from public.organization_invitations
   where token = btrim(coalesce(p_token, '')) for update;
  if not found then
    raise exception 'That invitation link is not valid.' using errcode = 'GZ001';
  end if;
  if inv.accepted_at is not null then
    raise exception 'That invitation has already been used.' using errcode = 'GZ001';
  end if;
  if inv.revoked_at is not null then
    raise exception 'That invitation was withdrawn.' using errcode = 'GZ001';
  end if;
  if inv.expires_at < now() then
    raise exception 'That invitation has expired. Ask for a new one.' using errcode = 'GZ001';
  end if;
  if lower(inv.email) <> v_email then
    raise exception 'This invitation was sent to a different email address.' using errcode = 'GZ001';
  end if;

  insert into public.organization_members (org_id, user_id, role, status, job_title, invited_by)
  values (inv.org_id, auth.uid(), inv.role, 'active',
          coalesce(inv.job_title, (select designation from public.profiles where id = auth.uid())),
          inv.invited_by)
  on conflict (org_id, user_id) do update
    set role = excluded.role, status = 'active', job_title = excluded.job_title;

  update public.organization_invitations
     set accepted_at = now(), accepted_by = auth.uid()
   where id = inv.id;

  if public.is_org_verified(inv.org_id) then
    update public.profiles set account_status = 'active'
     where id = auth.uid() and account_status = 'pending';
  end if;

  perform public.org_audit(inv.org_id, 'organization.member_joined', 'organization_members', auth.uid()::text,
                           jsonb_build_object('role', inv.role));
  return inv.org_id;
end $$;

-- ---------------------------------------------------------------------------
-- Session check
-- ---------------------------------------------------------------------------

-- Everything the app needs to decide where a signed-in company user belongs, in
-- one call. The app runs it on load and when the window regains focus, so a
-- member who has been removed or suspended, or whose organization has been
-- un-verified, is moved out of the workspace without waiting for a reload.
-- It decides nothing: every protected function re-checks on its own.
create or replace function public.company_session()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_role   public.app_role;
  v_status public.account_status;
begin
  if auth.uid() is null then
    return jsonb_build_object('signed_in', false);
  end if;
  select r.role, p.account_status into v_role, v_status
    from public.user_roles r join public.profiles p on p.id = r.user_id
   where r.user_id = auth.uid();

  return jsonb_build_object(
    'signed_in', true,
    'app_role', v_role,
    'account_status', v_status,
    'email_confirmed', public.my_email_confirmed(),
    'active_memberships', (select count(*) from public.organization_members m
                            where m.user_id = auth.uid() and m.status = 'active'),
    'suspended_memberships', (select count(*) from public.organization_members m
                               where m.user_id = auth.uid() and m.status = 'suspended'),
    'designation', (select designation from public.profiles where id = auth.uid()),
    'signup_org_name', (select signup_org_name from public.profiles where id = auth.uid())
  );
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function public.my_email_confirmed(), public.my_confirmed_email(),
  public.company_session() from public, anon;
grant execute on function public.my_email_confirmed(), public.company_session() to authenticated;
-- my_confirmed_email is a helper for the functions above; clients have no use for it.
revoke execute on function public.my_confirmed_email() from authenticated;

-- The two new profile columns are written by the signup trigger and by the
-- profile functions in later migrations only.
revoke update (designation, signup_org_name) on public.profiles from authenticated;
