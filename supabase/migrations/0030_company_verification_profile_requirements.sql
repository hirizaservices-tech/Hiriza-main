-- HIRIZA Company Side MVP: enforce the Build Guide's required company profile
-- fields before a company may request verified status or an administrator may
-- approve verification.
--
-- Registration and profile drafts remain editable while incomplete. The gate
-- applies only to verification. Supporting documents remain optional for MVP.
-- PAN is not accepted as the required business ID: the guide lists CIN, GSTIN,
-- Udyam or Shop Act. LLPIN is included for LLPs and `other` represents Shop Act
-- / another approved Indian business identifier.

create or replace function public.assert_company_verification_profile_complete(p_org uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.organizations;
begin
  select * into o
    from public.organizations
   where id = p_org;
  if not found then
    raise exception 'That organization does not exist.' using errcode = 'GZ001';
  end if;

  if coalesce(btrim(o.industry), '') = '' then
    raise exception 'Add your company industry on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if o.company_size is null then
    raise exception 'Choose your company size on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if o.founded_year is null or o.founded_year < 1800 or o.founded_year > extract(year from now())::integer then
    raise exception 'Add a valid company founding year on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.website_url), '') = '' then
    raise exception 'Add your company website on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.linkedin_url), '') = '' then
    raise exception 'Add your company LinkedIn page on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registered_address_line1), '') = '' then
    raise exception 'Add your registered office address line 1 on the Profile tab.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registered_city), '') = '' then
    raise exception 'Add your registered office city on the Profile tab.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registered_state), '') = '' then
    raise exception 'Add your registered office state on the Profile tab.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registered_postal_code), '') = ''
     or o.registered_postal_code !~ '^[A-Za-z0-9 -]{3,12}$' then
    raise exception 'Add a valid registered office postal code on the Profile tab.' using errcode = 'GZ001';
  end if;
  if o.business_id_type is null or o.business_id_type not in ('cin', 'llpin', 'gstin', 'udyam', 'other') then
    raise exception 'Choose a supported business identifier type (CIN, GSTIN, Udyam or Shop Act).' using errcode = 'GZ001';
  end if;
  if char_length(btrim(coalesce(o.registration_number, ''))) < 3 then
    raise exception 'Add your business registration number before requesting verification.' using errcode = 'GZ001';
  end if;
end;
$$;

-- This helper returns no organization data and is callable only by the owning
-- SECURITY DEFINER verification functions below.
revoke all on function public.assert_company_verification_profile_complete(uuid) from public, anon, authenticated;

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

  select * into o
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

  if coalesce((public.organization_verification_signals(p_org) ->> 'free_email')::boolean, false) then
    raise exception 'Use an official company-domain email address to request verified status. You may keep using this account while unverified.' using errcode = 'GZ001';
  end if;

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

create or replace function public.admin_review_organization(
  p_org uuid,
  p_decision public.org_verification_status,
  p_note text default null
) returns void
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
    if coalesce((public.organization_verification_signals(p_org) ->> 'free_email')::boolean, false) then
      raise exception 'A free-mail address cannot be approved as a verified company account. Ask the owner to use an official company-domain email.' using errcode = 'GZ001';
    end if;
  end if;
  if p_decision = 'rejected' and coalesce(btrim(p_note), '') = '' then
    raise exception 'Give a reason so the company knows what to fix.' using errcode = 'GZ001';
  end if;

  update public.organizations set
    verification_status = p_decision,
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

revoke all on function public.company_submit_verification(uuid) from public, anon;
grant execute on function public.company_submit_verification(uuid) to authenticated;
revoke all on function public.admin_review_organization(uuid, public.org_verification_status, text) from public, anon;
grant execute on function public.admin_review_organization(uuid, public.org_verification_status, text) to authenticated;
