-- Phase 2: company profile persistence and isolation. Runs after 11.
\set ON_ERROR_STOP on
reset role;
create temp table p2 (k text primary key, v uuid);
insert into p2 select 'nova', id from public.organizations where slug = 'nova-labs';
insert into p2 select 'acme', id from public.organizations where slug = 'acme-robotics';
grant select on p2 to authenticated;

-- T210: an owner saves every profile field, and it reloads exactly.
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$
declare
  v_org uuid := (select v from p2 where k = 'nova');
  v jsonb;
begin
  perform public.company_update_organization(v_org, jsonb_build_object(
    'legal_name', 'Nova Labs Private Limited', 'tagline', 'Robots for small farms',
    'description', 'We build affordable field robots.', 'industry', 'Agritech',
    'company_size', '51-200', 'founded_year', '2019',
    'website_url', 'https://nova.test', 'linkedin_url', 'https://linkedin.com/company/nova',
    'business_id_type', 'CIN', 'registration_number', 'U72900PN2019PTC123456',
    'registered_address_line1', '4 Mill Road', 'registered_city', 'Pune',
    'registered_state', 'Maharashtra', 'registered_postal_code', '411001',
    'registered_country', 'India'));
  v := public.company_get_profile(v_org);
  assert v ->> 'legal_name' = 'Nova Labs Private Limited', 'T210 legal name';
  assert v ->> 'business_id_type' = 'cin', 'T210 id type normalised to lower case';
  assert (v ->> 'founded_year')::int = 2019, 'T210 founded year';
  assert v ->> 'registered_postal_code' = '411001', 'T210 postal code';
  assert v ->> 'registered_address_line1' = '4 Mill Road', 'T210 address';
  assert v -> 'me' ->> 'designation' = 'Head of Talent', 'T210 own designation';
  -- An absent key is left alone; an empty string clears.
  perform public.company_update_organization(v_org, '{"tagline": ""}'::jsonb);
  v := public.company_get_profile(v_org);
  assert v ->> 'tagline' is null, 'T210 empty string clears';
  assert v ->> 'legal_name' = 'Nova Labs Private Limited', 'T210 absent key untouched';
end $$;

-- T211: invalid values and unknown or protected fields are refused with readable errors.
do $$
declare v_org uuid := (select v from p2 where k = 'nova');
begin
  begin
    perform public.company_update_organization(v_org, '{"registered_postal_code": "!!"}'::jsonb);
    raise exception 'T211 FAILED: bad postal code accepted';
  exception when others then
    if sqlerrm like 'T211 FAILED%' then raise; end if;
    assert sqlerrm like '%registered postal code is not valid%', 'T211 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.company_update_organization(v_org, '{"business_id_type": "passport"}'::jsonb);
    raise exception 'T211 FAILED: unknown id type accepted';
  exception when others then
    if sqlerrm like 'T211 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_update_organization(v_org, '{"founded_year": "nineteen"}'::jsonb);
    raise exception 'T211 FAILED: non-numeric year accepted';
  exception when others then
    if sqlerrm like 'T211 FAILED%' then raise; end if;
    assert sqlerrm like '%founded year is not valid%', 'T211 wrong year error: ' || sqlerrm;
  end;
  -- verification_status is not on the allow-list, so it cannot be smuggled in.
  begin
    perform public.company_update_organization(v_org, '{"verification_status": "verified"}'::jsonb);
    raise exception 'T211 FAILED: verification status written';
  exception when others then
    if sqlerrm like 'T211 FAILED%' then raise; end if;
    assert sqlerrm like '%cannot be changed here%', 'T211 wrong protected error: ' || sqlerrm;
  end;
  begin
    perform public.company_update_organization(v_org, '{"name": "  "}'::jsonb);
    raise exception 'T211 FAILED: empty name accepted';
  exception when others then
    if sqlerrm like 'T211 FAILED%' then raise; end if;
  end;
  assert (select verification_status from public.organizations where id = v_org) = 'unverified', 'T211 still unverified';
end $$;

-- T212: a member updates their own details; a recruiter cannot edit the organization profile.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000002';
do $$
declare v_org uuid := (select v from p2 where k = 'nova');
begin
  perform public.org_update_my_details(v_org, 'Ivan Petrov', 'Senior Recruiter', '+91 90000 00000');
  assert (select job_title from public.organization_members where org_id = v_org and user_id = auth.uid()) = 'Senior Recruiter',
    'T212 designation saved on membership';
  assert (public.company_get_profile(v_org) -> 'me' ->> 'full_name') = 'Ivan Petrov', 'T212 name saved';
  begin
    perform public.org_update_my_details(v_org, null, null, 'not a phone');
    raise exception 'T212 FAILED: bad phone accepted';
  exception when others then if sqlerrm like 'T212 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_update_organization(v_org, '{"tagline": "hijack"}'::jsonb);
    raise exception 'T212 FAILED: a recruiter edited the organization profile';
  exception when others then
    if sqlerrm like 'T212 FAILED%' then raise; end if;
    assert sqlerrm like '%does not allow%', 'T212 wrong error: ' || sqlerrm;
  end;
end $$;

-- T213: isolation. Acme cannot read or edit Nova's private profile, nor update details in it.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare v_nova uuid := (select v from p2 where k = 'nova');
begin
  begin
    perform public.company_get_profile(v_nova);
    raise exception 'T213 FAILED: read another organization''s private profile';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T213 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_update_organization(v_nova, '{"tagline": "hijack"}'::jsonb);
    raise exception 'T213 FAILED: edited another organization';
  exception when others then if sqlerrm like 'T213 FAILED%' then raise; end if;
  end;
  begin
    perform public.org_update_my_details(v_nova, 'Hijacker', null, null);
    raise exception 'T213 FAILED: wrote details into another organization';
  exception when others then if sqlerrm like 'T213 FAILED%' then raise; end if;
  end;
  -- Nova is unverified, so its organization row is not even readable to Acme.
  assert (select count(id) from public.organizations where id = v_nova) = 0,
    'T213 FAILED: an unverified organization row is visible to another company';
end $$;

-- T214: candidates never see the registered address or business identifiers.
-- Acme is verified, so its public profile appears with job adverts; get_job must omit private fields.
reset role;
update public.organizations set registered_address_line1 = '9 Secret Lane', business_id_type = 'cin'
 where slug = 'acme-robotics';
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$
declare v jsonb;
begin
  v := public.get_job((select id from public.test_jobs() where title = 'Graduate Software Engineer'));
  assert not (v -> 'organization' ? 'registered_address_line1'), 'T214 FAILED: address in job advert';
  assert not (v -> 'organization' ? 'registration_number'), 'T214 FAILED: registration number in job advert';
  assert position('Secret Lane' in v::text) = 0, 'T214 FAILED: address leaked';
end $$;

-- T215: editing verification-critical fields after approval is audited separately,
-- and re-saving an unchanged value is not.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$ begin
  perform public.company_update_organization((select v from p2 where k = 'acme'),
    '{"registration_number": "REG-12345", "name": "Acme Robotics"}'::jsonb);
  -- Since 0022 the identity of a verified organization is changed through an account request.
  begin
    perform public.company_update_organization((select v from p2 where k = 'acme'),
      '{"registration_number": "REG-CHANGED"}'::jsonb);
    raise exception 'T215 FAILED: verified registration number changed';
  exception when others then
    if sqlerrm like 'T215 FAILED%' then raise; end if;
    assert sqlerrm like '%account request%', 'T215 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.company_update_organization((select v from p2 where k = 'acme'), '{"name": "Google"}'::jsonb);
    raise exception 'T215 FAILED: verified organization renamed itself';
  exception when others then if sqlerrm like 'T215 FAILED%' then raise; end if;
  end;
  -- The registered address can still move; it is audited for the reviewer.
  perform public.company_update_organization((select v from p2 where k = 'acme'),
    '{"registered_city": "Nashik"}'::jsonb);
end $$;
reset role;
do $$ begin
  assert (select count(*) from public.audit_logs where action = 'organization.verified_details_changed'
           and details ->> 'org_id' = (select v from p2 where k = 'acme')::text) = 1,
    'T215 post-approval change audited';
end $$;
update public.organizations set registration_number = 'REG-12345', registered_city = 'Pune' where slug = 'acme-robotics';

reset role;
\echo 'ALL COMPANY PROFILE TESTS PASSED'
