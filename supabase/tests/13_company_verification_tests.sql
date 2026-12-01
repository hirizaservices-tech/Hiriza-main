-- Phase 3: company verification. Runs after 12.
\set ON_ERROR_STOP on
reset role;

-- T220: the domain helpers.
do $$ begin
  assert public.email_domain('Ava@Acme.CO.in') = 'acme.co.in', 'T220 email domain';
  assert public.url_host('https://www.Careers.Acme.co.in:8443/jobs?x=1') = 'careers.acme.co.in', 'T220 host';
  assert public.url_host('acme.test') = 'acme.test', 'T220 host without scheme';
  assert public.domains_match('acme.co.in', 'careers.acme.co.in'), 'T220 subdomain matches';
  assert public.domains_match('mail.acme.com', 'acme.com'), 'T220 parent matches';
  assert not public.domains_match('acme.com', 'notacme.com'), 'T220 FAILED: suffix trick matched';
  assert not public.domains_match(null, 'acme.com'), 'T220 null never matches';
end $$;

-- Work accounts: a matching business domain, a mismatched business domain, and a free-mail domain.
insert into auth.users (id, email, email_confirmed_at, phone, phone_confirmed_at, raw_user_meta_data) values
  ('ffffffff-0000-0000-0000-000000000001', 'kiran@kiranbakes.test', now(), '+919876520001', now(), '{"account_kind":"work","full_name":"Kiran"}'::jsonb),
  ('ffffffff-0000-0000-0000-000000000002', 'lee@othercorp.test', now(), '+919876520002', now(), '{"account_kind":"work","full_name":"Lee"}'::jsonb),
  ('ffffffff-0000-0000-0000-000000000003', 'admin3@test.dev', now(), null, null, '{}'::jsonb),
  ('ffffffff-0000-0000-0000-000000000004', 'free-mail@gmail.com', now(), '+919876520004', now(), '{"account_kind":"work","full_name":"Free Mail Owner"}'::jsonb);
update public.user_roles set role = 'admin' where user_id = 'ffffffff-0000-0000-0000-000000000003';

-- T221: a matching business-domain account submits without uploading a supporting document.
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$
declare v_org uuid;
begin
  perform public.company_accept_employer_terms('2026-11-28-v1');
  v_org := public.company_create_organization('Kiran Bakes', 'https://kiranbakes.test', 'Food', '1-10',
                                              null, 'UDYAM-MH-01', null, null, null);
  perform public.company_update_organization(v_org, jsonb_build_object(
    'founded_year', '2020', 'linkedin_url', 'https://www.linkedin.com/company/kiran-bakes',
    'business_id_type', 'udyam', 'registered_address_line1', '8 Market Road',
    'registered_city', 'Pune', 'registered_state', 'Maharashtra',
    'registered_postal_code', '411001', 'registered_country', 'India'));
  perform public.company_submit_verification(v_org);
  assert (select count(*) from public.organization_documents where org_id = v_org) = 0, 'T221 documents optional';
  assert (select verification_status from public.organizations where id = v_org) = 'pending', 'T221 submitted';
end $$;

set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000002';
do $$
declare v_org uuid;
begin
  perform public.company_accept_employer_terms('2026-11-28-v1');
  v_org := public.company_create_organization('Lee Logistics', 'https://leelogistics.test', 'Logistics',
                                              '11-50', null, 'CIN-L-1', null, null, null);
  perform public.company_update_organization(v_org, jsonb_build_object(
    'founded_year', '2018', 'linkedin_url', 'https://www.linkedin.com/company/lee-logistics',
    'business_id_type', 'cin', 'registered_address_line1', '5 Transport Lane',
    'registered_city', 'Ahmedabad', 'registered_state', 'Gujarat',
    'registered_postal_code', '380001', 'registered_country', 'India'));
  perform public.company_submit_verification(v_org);
end $$;

-- T221b: free-mail accounts can register, but cannot submit for verified status.
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000004';
do $$
declare v_org uuid;
begin
  perform public.company_accept_employer_terms('2026-11-28-v1');
  v_org := public.company_create_organization('Free Mail Services', 'https://freemail.test', 'Services', '1-10', null, 'REG-FREE-1', null, null, null);
  perform public.company_update_organization(v_org, jsonb_build_object(
    'founded_year', '2022', 'linkedin_url', 'https://www.linkedin.com/company/free-mail-services',
    'business_id_type', 'other', 'registered_address_line1', '3 Commerce Street',
    'registered_city', 'Mumbai', 'registered_state', 'Maharashtra',
    'registered_postal_code', '400001', 'registered_country', 'India'));
  begin
    perform public.company_submit_verification(v_org);
    raise exception 'T221b FAILED: a free-mail domain submitted for verification';
  exception when others then
    if sqlerrm like 'T221b FAILED%' then raise; end if;
    assert sqlerrm like '%official company-domain%', 'T221b wrong error: ' || sqlerrm;
  end;
  assert (select verification_status from public.organizations where id = v_org) = 'unverified', 'T221b remains unverified';
end $$;

-- T222: the reviewer sees the right flags for each.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000003';
do $$
declare
  v_kiran uuid := (select id from public.organizations where slug = 'kiran-bakes');
  v_free  uuid := (select id from public.organizations where slug = 'free-mail-services');
  v_lee   uuid := (select id from public.organizations where slug = 'lee-logistics');
  v_acme  uuid := (select id from public.organizations where slug = 'acme-robotics');
  r jsonb;
begin
  r := public.admin_get_organization_review(v_kiran);
  assert not (r -> 'signals' ->> 'free_email')::boolean, 'T222 Kiran uses a business domain';
  assert (r -> 'signals' ->> 'email_matches_website')::boolean, 'T222 Kiran domain matches';
  assert jsonb_array_length(r -> 'history') = 1, 'T222 one business-domain submission recorded';
  assert (r -> 'history' -> 0 ->> 'decision') = 'pending', 'T222 open submission';
  r := public.admin_get_organization_review(v_free);
  assert (r -> 'signals' ->> 'free_email')::boolean, 'T222 free email flagged';
  assert exists (select 1 from jsonb_array_elements_text(r -> 'signals' -> 'warnings') w where w like '%free email provider%'),
    'T222 free email warning';
  assert jsonb_array_length(r -> 'history') = 0, 'T222 blocked free-mail verification is not submitted';

  r := public.admin_get_organization_review(v_lee);
  assert not (r -> 'signals' ->> 'free_email')::boolean, 'T222 company domain is not free';
  assert not (r -> 'signals' ->> 'email_matches_website')::boolean, 'T222 mismatch detected';
  assert exists (select 1 from jsonb_array_elements_text(r -> 'signals' -> 'warnings') w where w like '%does not match the website%'),
    'T222 mismatch warning';

  -- acme.test email and https://acme.test website match.
  r := public.admin_get_organization_review(v_acme);
  assert (r -> 'signals' ->> 'email_matches_website')::boolean, 'T222 matching domain recognised';

  assert (select count(*) from public.admin_organization_flags('pending')) >= 2, 'T222 flags list';
  assert not (select free_email from public.admin_organization_flags('pending') where org_id = v_kiran), 'T222 business domain list flag';
  begin
    perform public.admin_review_organization(v_free, 'verified', 'Attempt to approve a free-mail account.');
    raise exception 'T222 FAILED: admin approved a free-mail account as verified';
  exception when others then
    if sqlerrm like 'T222 FAILED%' then raise; end if;
    assert sqlerrm like '%free-mail address cannot be approved%', 'T222 wrong free-mail approval error: ' || sqlerrm;
  end;
  assert (select verification_status from public.organizations where id = v_free) = 'unverified',
    'T222 free-mail company remains unverified';
end $$;

-- T223: rejection with a reason, then the company sees the history and resubmits.
do $$ begin
  perform public.admin_review_organization((select id from public.organizations where slug = 'kiran-bakes'),
    'rejected', 'Provide additional evidence of ownership for kiranbakes.test.');
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$
declare
  v_org uuid := (select org_id from public.my_organizations());
  r record;
begin
  assert (select verification_status from public.organizations where id = v_org) = 'rejected', 'T223 rejected';
  select * into r from public.company_verification_history(v_org) limit 1;
  assert r.decision = 'rejected', 'T223 history shows rejection';
  assert r.decision_note like 'Provide additional evidence%', 'T223 reason visible to the company';
  -- Still cannot publish anything: drafts only.
  assert not public.is_org_verified(v_org), 'T223 not verified';

  perform public.company_add_document(v_org, 'domain_proof', v_org::text || '/dns.png', 'dns.png');
  perform public.company_submit_verification(v_org);
  assert (select count(*) from public.company_verification_history(v_org)) = 2, 'T223 second attempt recorded';
  assert (select attempt from public.company_verification_history(v_org) limit 1) = 2, 'T223 attempt numbering';
  assert (select decision from public.company_verification_history(v_org) where attempt = 1) = 'rejected',
    'T223 first attempt keeps its decision';
end $$;

-- T224: withdrawing a pending request, and only one open request at a time.
do $$
declare v_org uuid := (select org_id from public.my_organizations());
begin
  begin
    perform public.company_submit_verification(v_org);
    raise exception 'T224 FAILED: submitted twice';
  exception when others then
    if sqlerrm like 'T224 FAILED%' then raise; end if;
    assert sqlerrm like '%already being reviewed%', 'T224 wrong error: ' || sqlerrm;
  end;
  perform public.company_withdraw_verification(v_org);
  assert (select verification_status from public.organizations where id = v_org) = 'unverified', 'T224 withdrawn';
  assert (select decision from public.company_verification_history(v_org) limit 1) = 'withdrawn', 'T224 recorded';
  perform public.company_submit_verification(v_org);
  assert (select count(*) from public.company_verification_history(v_org)) = 3, 'T224 third attempt';
end $$;

-- T225: approval closes the open submission, activates the account and notifies.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000003';
do $$ begin
  perform public.admin_review_organization((select id from public.organizations where slug = 'kiran-bakes'),
    'verified', 'Domain proof checked.');
end $$;
reset role;
do $$
declare v_org uuid := (select id from public.organizations where slug = 'kiran-bakes');
begin
  assert (select decision from public.verification_submissions where org_id = v_org and attempt = 3) = 'verified', 'T225 closed';
  assert (select decided_by from public.verification_submissions where org_id = v_org and attempt = 3)
         = 'ffffffff-0000-0000-0000-000000000003', 'T225 reviewer recorded';
  assert (select count(*) from public.verification_submissions where org_id = v_org and decision = 'pending') = 0, 'T225 none open';
  assert (select account_status from public.profiles where id = 'ffffffff-0000-0000-0000-000000000001') = 'active', 'T225 activated';
  assert (select count(*) from public.notifications where org_id = v_org and kind = 'organization_rejected') = 1, 'T225 rejection notified';
  assert (select count(*) from public.notifications where org_id = v_org and kind = 'organization_verified') = 1, 'T225 approval notified';
  assert (select count(*) from public.audit_logs where action = 'organization.reviewed' and entity_id = v_org::text) = 2,
    'T225 both reviews audited';
end $$;

-- T226: the history and the signals are private. Another company and a recruiter get nothing.
-- Seed the target ID before switching to a non-member, since verified orgs are no
-- longer discoverable from the public organizations table.
reset role;
create temp table p_t226 (org_id uuid primary key);
insert into p_t226 select id from public.organizations where slug = 'kiran-bakes';
grant select on p_t226 to authenticated;
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000002';
do $$
declare v_kiran uuid;
begin
  select org_id into v_kiran from p_t226;
  assert (select count(*) from public.verification_submissions where org_id = v_kiran) = 0,
    'T226 FAILED: read another organization''s verification history';
  begin
    perform public.company_verification_history(v_kiran);
    raise exception 'T226 FAILED: history function served another organization';
  exception when others then if sqlerrm like 'T226 FAILED%' then raise; end if;
  end;
  begin
    perform public.admin_get_organization_review(v_kiran);
    raise exception 'T226 FAILED: a company used the admin review';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T226 FAILED%' then raise; end if;
  end;
  begin
    perform public.organization_verification_signals(v_kiran);
    raise exception 'T226 FAILED: signals callable by a client';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T226 FAILED%' then raise; end if;
  end;
end $$;

reset role;
\echo 'ALL COMPANY VERIFICATION TESTS PASSED'
