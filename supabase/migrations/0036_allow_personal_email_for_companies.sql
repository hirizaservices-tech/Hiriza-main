-- HIRIZA Company Side: accept personal email providers for company accounts.
-- Gmail and other valid email domains are accepted for registration, verification
-- submission, and admin approval. Email confirmation, verified phone, Employer
-- Terms, and required business-profile fields remain enforced. The existing
-- free_email signal is retained for reviewer context only; it is not a gate.

create or replace function public.company_accept_employer_terms(p_version text)
returns timestamptz
language plpgsql
security definer
set search_path = public
as $$
declare
  v_accepted_at timestamptz;
begin
  if auth.uid() is null or not public.is_work_account() then
    raise exception 'Sign in with your company account to accept the Employer Terms.' using errcode = '42501';
  end if;
  if not public.my_email_confirmed() then
    raise exception 'Confirm your email address before accepting the Employer Terms.' using errcode = 'GZ001';
  end if;
  if p_version is distinct from '2026-11-28-v1' then
    raise exception 'The Employer Terms version is not current. Reload and try again.' using errcode = 'GZ001';
  end if;
  insert into public.company_employer_terms_acceptances(user_id, terms_version)
  values (auth.uid(), p_version)
  on conflict (user_id, terms_version) do nothing;
  select accepted_at
    into v_accepted_at
    from public.company_employer_terms_acceptances
   where user_id = auth.uid() and terms_version = p_version;
  return v_accepted_at;
end;
$$;
revoke all on function public.company_accept_employer_terms(text) from public, anon;
grant execute on function public.company_accept_employer_terms(text) to authenticated;

create or replace function public.require_company_registration_prerequisites()
returns trigger
language plpgsql
security definer
set search_path = public, auth
as $$
begin
  if new.created_by is not null and new.created_by = auth.uid() and public.is_work_account() then
    if not public.my_email_confirmed() then
      raise exception 'Confirm your email address before creating an organization.' using errcode = 'GZ001';
    end if;
    if not public.my_phone_confirmed() then
      raise exception 'Verify the company representative mobile number before creating an organization.' using errcode = 'GZ001';
    end if;
    if not exists (
      select 1
        from public.company_employer_terms_acceptances a
       where a.user_id = auth.uid()
         and a.terms_version = '2026-11-28-v1'
    ) then
      raise exception 'Accept the current Employer Terms before creating an organization.' using errcode = 'GZ001';
    end if;
  end if;
  return new;
end;
$$;
revoke all on function public.require_company_registration_prerequisites() from public, anon, authenticated;

create or replace function public.company_submit_verification(p_org uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.organizations;
begin
  perform public.require_org_capability(p_org, 'org.profile');

  if not public.my_email_confirmed() then
    raise exception 'Confirm your email address before requesting verification.' using errcode = 'GZ001';
  end if;
  if not public.my_phone_confirmed() then
    raise exception 'Verify the company representative mobile number before requesting verification.' using errcode = 'GZ001';
  end if;

  select *
    into o
    from public.organizations
   where id = p_org
   for update;
  if not found then
    raise exception 'That organization does not exist.' using errcode = 'GZ001';
  end if;
  if o.verification_status = 'verified' then
    raise exception 'This organization is already verified.' using errcode = 'GZ001';
  end if;
  if o.verification_status = 'pending' then
    raise exception 'Your verification request is already being reviewed.' using errcode = 'GZ001';
  end if;

  perform public.assert_company_verification_profile_complete(p_org);

  -- Deliberately no email-domain restriction here. A confirmed Gmail or other
  -- personal provider address may submit when the business profile is complete.
  update public.organizations
     set verification_status = 'pending',
         verification_submitted_at = now(),
         verification_note = null
   where id = p_org;

  perform public.org_audit(
    p_org,
    'organization.verification_requested',
    'organizations',
    p_org::text,
    jsonb_build_object('resubmission', o.verification_status = 'rejected')
  );
end;
$$;
revoke all on function public.company_submit_verification(uuid) from public, anon;
grant execute on function public.company_submit_verification(uuid) to authenticated;

create or replace function public.admin_review_organization(
  p_org uuid,
  p_decision public.org_verification_status,
  p_note text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_old public.org_verification_status;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_decision not in ('verified', 'rejected', 'unverified') then
    raise exception 'Choose approve, reject, or reset.' using errcode = 'GZ001';
  end if;

  select verification_status
    into v_old
    from public.organizations
   where id = p_org
   for update;
  if v_old is null then
    raise exception 'That organization does not exist.' using errcode = 'GZ001';
  end if;

  if p_decision = 'verified' then
    perform public.assert_company_verification_profile_complete(p_org);
    -- Email-domain classification is not an approval gate. Business-profile
    -- completeness and the admin's review remain authoritative.
  end if;
  if p_decision = 'rejected' and coalesce(btrim(p_note), '') = '' then
    raise exception 'Give a reason so the company knows what to fix.' using errcode = 'GZ001';
  end if;

  update public.organizations
     set verification_status = p_decision,
         verification_note = left(nullif(btrim(p_note), ''), 1000),
         verified_at = case when p_decision = 'verified' then now() else null end,
         verified_by = case when p_decision = 'verified' then auth.uid() else null end
   where id = p_org;

  if p_decision = 'verified' then
    update public.profiles p
       set account_status = 'active'
     where p.account_status = 'pending'
       and p.id in (
         select m.user_id
           from public.organization_members m
          where m.org_id = p_org and m.status = 'active'
       );
  end if;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (
    auth.uid(),
    'organization.reviewed',
    'organizations',
    p_org::text,
    jsonb_build_object('old', v_old, 'new', p_decision, 'note', left(coalesce(p_note, ''), 1000))
  );
end;
$$;
revoke all on function public.admin_review_organization(uuid, public.org_verification_status, text) from public, anon;
grant execute on function public.admin_review_organization(uuid, public.org_verification_status, text) to authenticated;
