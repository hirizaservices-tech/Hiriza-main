-- Hiriza Company Side, Phase 2: company profile.
--
-- Adds the registered office address and the TYPE of business identifier, and
-- lets each team member keep their own name, designation and phone current.
-- The registered address is business-verification data: members and
-- administrators can read it, candidates cannot (it is never returned by
-- get_job or any candidate-facing function).

alter table public.organizations
  add column business_id_type text
    check (business_id_type is null or business_id_type in
           ('cin', 'llpin', 'gstin', 'udyam', 'pan', 'ein', 'company_number', 'vat', 'other')),
  add column registered_address_line1 text check (registered_address_line1 is null or char_length(registered_address_line1) <= 200),
  add column registered_address_line2 text check (registered_address_line2 is null or char_length(registered_address_line2) <= 200),
  add column registered_city          text check (registered_city is null or char_length(registered_city) <= 120),
  add column registered_state         text check (registered_state is null or char_length(registered_state) <= 120),
  add column registered_postal_code   text check (registered_postal_code is null or registered_postal_code ~ '^[A-Za-z0-9 -]{3,12}$'),
  add column registered_country       text check (registered_country is null or char_length(registered_country) <= 120);

-- The allow-list of fields an owner or company admin may change. Same behaviour
-- as migration 0008 for every existing key: an absent key is left alone, an
-- empty string clears the field, an unknown key is refused. Generic over the
-- allow-list so adding a field is a one-line change.
create or replace function public.company_update_organization(p_org uuid, p_patch jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_allowed text[] := array[
    'name','legal_name','tagline','description','industry','company_size','founded_year',
    'website_url','linkedin_url','careers_url','contact_email','contact_phone',
    'registration_number','tax_id','logo_path',
    'business_id_type','registered_address_line1','registered_address_line2',
    'registered_city','registered_state','registered_postal_code','registered_country'
  ];
  -- Fields the verification review relies on. Changing one of these on an
  -- organization that is already verified or under review is audited
  -- separately, so an administrator can see it happened after approval.
  v_sensitive text[] := array['name','legal_name','website_url','registration_number','tax_id',
    'business_id_type','registered_address_line1','registered_city','registered_postal_code',
    'registered_country'];
  v_key text;
  v_val text;
  v_old text;
  v_status public.org_verification_status;
  v_changed_sensitive text[] := '{}';
begin
  perform public.require_org_capability(p_org, 'org.profile');
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' or p_patch = '{}'::jsonb then
    raise exception 'Nothing to save.' using errcode = 'GZ001';
  end if;
  for v_key in select jsonb_object_keys(p_patch) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'That field cannot be changed here.' using errcode = 'GZ001';
    end if;
  end loop;
  if p_patch ? 'name' and coalesce(btrim(p_patch ->> 'name'), '') = '' then
    raise exception 'The organization name cannot be empty.' using errcode = 'GZ001';
  end if;

  select verification_status into v_status from public.organizations where id = p_org for update;

  for v_key in select jsonb_object_keys(p_patch) loop
    v_val := nullif(btrim(p_patch ->> v_key), '');
    if v_key = 'contact_email' then v_val := lower(v_val); end if;
    if v_key = 'business_id_type' then v_val := lower(v_val); end if;
    -- Only a real change counts: the profile form sends every field on each save.
    if v_key = any (v_sensitive) then
      execute format('select %I::text from public.organizations where id = $1', v_key)
        into v_old using p_org;
      if v_old is distinct from v_val then
        v_changed_sensitive := array_append(v_changed_sensitive, v_key);
      end if;
    end if;
    -- Column names come only from the fixed allow-list above, never from input.
    begin
      execute format('update public.organizations set %I = $1::%s where id = $2',
                     v_key,
                     case when v_key = 'founded_year' then 'int' else 'text' end)
        using v_val, p_org;
    exception
      when check_violation or invalid_text_representation or numeric_value_out_of_range then
        raise exception 'The value for % is not valid.', replace(v_key, '_', ' ') using errcode = 'GZ001';
    end;
  end loop;

  perform public.org_audit(p_org, 'organization.updated', 'organizations', p_org::text,
                           jsonb_build_object('fields', (select array_agg(k) from jsonb_object_keys(p_patch) k)));
  if v_status in ('verified', 'pending') and array_length(v_changed_sensitive, 1) > 0 then
    perform public.org_audit(p_org, 'organization.verified_details_changed', 'organizations', p_org::text,
                             jsonb_build_object('fields', v_changed_sensitive, 'status', v_status));
  end if;
end $$;

-- A member keeps their own name, designation and phone current. Their
-- designation is per organization (the same person can be "Recruiter" in one and
-- "Hiring manager" in another), so it is written to the membership row.
create or replace function public.org_update_my_details(
  p_org uuid,
  p_full_name text default null,
  p_designation text default null,
  p_phone text default null
) returns void language plpgsql security definer set search_path = public as $$
begin
  if public.org_role_of(p_org) is null then
    raise exception 'You are not a member of this organization.' using errcode = 'GZ001';
  end if;
  if p_full_name is not null and char_length(btrim(p_full_name)) not between 2 and 120 then
    raise exception 'Enter your full name (2-120 characters).' using errcode = 'GZ001';
  end if;
  if p_designation is not null and char_length(btrim(p_designation)) > 120 then
    raise exception 'Use 120 characters or fewer for your job title.' using errcode = 'GZ001';
  end if;
  if p_phone is not null and btrim(p_phone) <> '' and btrim(p_phone) !~ '^\+?[0-9 ()-]{7,20}$' then
    raise exception 'Enter a phone number with country code.' using errcode = 'GZ001';
  end if;

  update public.profiles set
    full_name   = coalesce(nullif(btrim(p_full_name), ''), full_name),
    designation = case when p_designation is not null then nullif(btrim(p_designation), '') else designation end,
    phone       = case when p_phone is not null then nullif(btrim(p_phone), '') else phone end
  where id = auth.uid();

  if p_designation is not null then
    update public.organization_members
       set job_title = nullif(btrim(p_designation), '')
     where org_id = p_org and user_id = auth.uid();
  end if;
end $$;

-- The full private profile for members: everything in organizations plus the
-- caller's own membership details. Candidates use get_job(), which never returns
-- the registered address or business identifiers.
create or replace function public.company_get_profile(p_org uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if public.org_role_of(p_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select to_jsonb(o) into v from public.organizations o where o.id = p_org;
  return v || jsonb_build_object(
    'me', (select jsonb_build_object(
              'full_name', p.full_name, 'email', p.email, 'phone', p.phone,
              'designation', m.job_title, 'role', m.role)
             from public.organization_members m join public.profiles p on p.id = m.user_id
            where m.org_id = p_org and m.user_id = auth.uid()),
    'locations', coalesce((select jsonb_agg(to_jsonb(l) order by l.is_headquarters desc, l.created_at)
                             from public.organization_locations l where l.org_id = p_org), '[]'::jsonb)
  );
end $$;

revoke execute on function public.org_update_my_details(uuid, text, text, text),
  public.company_get_profile(uuid) from public, anon;
grant execute on function public.org_update_my_details(uuid, text, text, text),
  public.company_get_profile(uuid) to authenticated;
