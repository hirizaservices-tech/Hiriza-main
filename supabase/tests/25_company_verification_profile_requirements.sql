-- Company verification gate: Build Guide v2 required profile fields are checked
-- both in the Company UI and by the authoritative database RPC.
\set ON_ERROR_STOP on
reset role;

insert into auth.users (id, email, email_confirmed_at, phone, phone_confirmed_at, raw_user_meta_data)
values (
  'ffffffff-0000-0000-0000-000000000005',
  'owner@shopact.example.test',
  now(),
  '+919876520005',
  now(),
  '{"account_kind":"work","full_name":"Shop Act Owner"}'::jsonb
);

set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000005';
do $$
declare
  v_org uuid;
begin
  perform public.company_accept_employer_terms('2026-11-28-v1');
  v_org := public.company_create_organization(
    'Shop Act Services', 'https://shopact.example.test', 'Services', '1-10',
    null, 'SHOP-ACT-12345', null, null, null
  );

  -- Admin approval must enforce the same field gate for older/incomplete rows.
  perform set_config('request.jwt.claim.sub', 'ffffffff-0000-0000-0000-000000000003', true);
  begin
    perform public.admin_review_organization(v_org, 'verified', 'Attempted incomplete approval.');
    raise exception 'T250 FAILED: admin approved an incomplete company profile';
  exception when others then
    if sqlerrm like 'T250 FAILED%' then raise; end if;
    assert sqlerrm like '%founding year%', 'T250 wrong admin approval error: ' || sqlerrm;
  end;
  perform set_config('request.jwt.claim.sub', 'ffffffff-0000-0000-0000-000000000005', true);

  -- HZ-07: an otherwise valid company cannot submit before it records its founding year.
  begin
    perform public.company_submit_verification(v_org);
    raise exception 'T251 FAILED: verification accepted without a founding year';
  exception when others then
    if sqlerrm like 'T251 FAILED%' then raise; end if;
    assert sqlerrm like '%founding year%', 'T251 wrong missing-year error: ' || sqlerrm;
  end;
  assert (select verification_status from public.organizations where id = v_org) = 'unverified',
    'T251 failed validation must not change status';

  perform public.company_update_organization(v_org, jsonb_build_object(
    'founded_year', '2021',
    'business_id_type', 'other',
    'registered_address_line1', '22 Station Road',
    'registered_city', 'Ahmedabad',
    'registered_state', 'Gujarat',
    'registered_postal_code', '380009',
    'registered_country', 'India'
  ));

  -- A missing business identifier type is rejected even if a registration number exists.
  -- (The server checks the LinkedIn page before the identifier type, so add it first.)
  begin
    perform public.company_update_organization(v_org, jsonb_build_object(
      'business_id_type', '', 'linkedin_url', 'https://www.linkedin.com/company/shop-act-services'));
    perform public.company_submit_verification(v_org);
    raise exception 'T252A FAILED: verification accepted without an identifier type';
  exception when others then
    if sqlerrm like 'T252A FAILED%' then raise; end if;
    assert sqlerrm like '%identifier type%', 'T252A wrong missing-type error: ' || sqlerrm;
  end;
  perform public.company_update_organization(v_org, jsonb_build_object('business_id_type', 'other', 'linkedin_url', ''));

  -- A typed identifier is not sufficient if the mandatory company LinkedIn URL is absent.
  begin
    perform public.company_submit_verification(v_org);
    raise exception 'T252 FAILED: verification accepted without LinkedIn';
  exception when others then
    if sqlerrm like 'T252 FAILED%' then raise; end if;
    assert sqlerrm like '%LinkedIn page%', 'T252 wrong LinkedIn error: ' || sqlerrm;
  end;

  perform public.company_update_organization(v_org, jsonb_build_object(
    'linkedin_url', 'https://www.linkedin.com/company/shop-act-services',
    'business_id_type', 'llpin'
  ));
  -- LLPIN is a supported identifier in the Company Profile UI and must pass the server gate.
  perform public.company_submit_verification(v_org);

  assert (select verification_status from public.organizations where id = v_org) = 'pending',
    'T253 complete company profile can request verification';
  assert (select count(*) from public.organization_documents where org_id = v_org) = 0,
    'T253 supporting documents remain optional';
end $$;
