-- Phase 11: one company, end to end, on top of everything the earlier suites left behind.
-- Registration -> verification -> profile -> draft -> review -> live -> application ->
-- privacy -> shortlist -> interview response -> lifecycle -> team -> emails.
\set ON_ERROR_STOP on
reset role;

insert into auth.users (id, email, phone, phone_confirmed_at, raw_user_meta_data, email_confirmed_at) values
  ('77777777-0000-0000-0000-000000000001', 'olu@orbitfreight.test', '+919876530001', now(),
   '{"account_kind":"work","full_name":"Olu Owner","designation":"Founder","organization_name":"Orbit Freight"}'::jsonb, null),
  ('77777777-0000-0000-0000-000000000002', 'rae@orbitfreight.test', '+919876530002', now(),
   '{"account_kind":"work","full_name":"Rae Recruiter","designation":"Talent Partner"}'::jsonb, now());
create temp table e2e (k text primary key, v text);
grant select, insert, update on e2e to authenticated;

-- E1: an unconfirmed work account cannot create an organization.
set role authenticated;
set request.jwt.claim.sub = '77777777-0000-0000-0000-000000000001';
do $$ begin
  assert (public.company_session() ->> 'email_confirmed')::boolean = false, 'E1 unconfirmed';
  begin
    perform public.company_create_organization('Orbit Freight', 'https://orbitfreight.test', 'Logistics', '11-50',
                                               null, 'U12345MH2020PTC123456', null, null, null);
    raise exception 'E1 FAILED: unconfirmed account created an organization';
  exception when others then
    if sqlerrm like 'E1 FAILED%' then raise; end if;
    assert sqlerrm like '%Confirm your email%', 'E1 wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
update auth.users set email_confirmed_at = now() where id = '77777777-0000-0000-0000-000000000001';

-- E2: registration to verification, with profile persistence.
set role authenticated;
set request.jwt.claim.sub = '77777777-0000-0000-0000-000000000001';
do $$
declare v_org uuid; p jsonb;
begin
  perform public.company_accept_employer_terms('2026-11-28-v1');
  v_org := public.company_create_organization('Orbit Freight', 'https://orbitfreight.test', 'Logistics', '11-50',
                                             null, 'U12345MH2020PTC123456', null, null, null);
  insert into e2e values ('org', v_org::text);
  perform public.company_update_organization(v_org, jsonb_build_object(
    'legal_name', 'Orbit Freight Private Limited', 'business_id_type', 'cin',
    'founded_year', '2018', 'linkedin_url', 'https://www.linkedin.com/company/orbit-freight',
    'registered_address_line1', '4th Floor, Dock Road', 'registered_city', 'Mumbai',
    'registered_state', 'Maharashtra', 'registered_postal_code', '400001', 'registered_country', 'India',
    'description', 'Freight forwarding across western India.'));
  perform public.company_add_document(v_org, 'registration_certificate', v_org::text || '/cin.pdf', 'cin.pdf');
  perform public.company_submit_verification(v_org);
  p := public.company_get_profile(v_org);
  assert p ->> 'registered_city' = 'Mumbai' and p ->> 'business_id_type' = 'cin'
     and p ->> 'legal_name' = 'Orbit Freight Private Limited' and p -> 'me' ->> 'designation' = 'Founder',
    'E2 profile persisted';
  assert (select verification_status from public.organizations where id = v_org) = 'pending', 'E2 pending';
end $$;

-- E3: a draft is allowed while unverified, but cannot be submitted.
do $$
declare v_org uuid := (select v::uuid from e2e where k = 'org'); v_job uuid;
begin
  v_job := public.company_upsert_job(v_org, null, jsonb_build_object(
    'title', 'Freight Operations Executive',
    'description', 'Coordinate shipments, carriers and customs paperwork for our western India routes.',
    'employment_type', 'full_time', 'work_arrangement', 'on_site', 'location_city', 'Mumbai',
    'location_country', 'India', 'category', 'logistics', 'education_level', 'bachelors',
    'min_experience_years', 1, 'skills', jsonb_build_array('Excel', 'Logistics'),
    'application_deadline', (current_date + 30)::text));
  insert into e2e values ('job', v_job::text);
  begin
    perform public.company_submit_job(v_job);
    raise exception 'E3 FAILED: unverified company submitted a vacancy';
  exception when others then
    if sqlerrm like 'E3 FAILED%' then raise; end if;
    assert sqlerrm like '%verified%', 'E3 wrong error: ' || sqlerrm;
  end;
end $$;

-- E4: Hiriza verifies the business.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
select public.admin_review_organization((select v::uuid from e2e where k = 'org'), 'verified', 'Checked the CIN.');

-- E5: submission and moderation; the vacancy is invisible until approved.
reset role;
set role authenticated;
set request.jwt.claim.sub = '77777777-0000-0000-0000-000000000001';
select public.company_submit_job((select v::uuid from e2e where k = 'job'));

reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  assert not exists (select 1 from public.search_jobs('Freight Operations', null, null, null, null, null, 50, 0)),
    'E5 FAILED: pending vacancy searchable';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
select public.admin_review_job((select v::uuid from e2e where k = 'job'), true, null);

-- E6: a candidate applies; the company sees the application but not the contact details.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$
declare v_app uuid;
begin
  assert exists (select 1 from public.search_jobs('Freight Operations', null, null, null, null, null, 50, 0)), 'E6 live';
  v_app := public.apply_to_job((select v::uuid from e2e where k = 'job'), 'I run dispatch at a 3PL today.', '[]'::jsonb);
  insert into e2e values ('app', v_app::text);
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = '77777777-0000-0000-0000-000000000001';
do $$
declare d jsonb; v_app uuid := (select v::uuid from e2e where k = 'app');
begin
  d := public.company_get_application(v_app);
  assert d -> 'candidate' ->> 'email' is null, 'E6 FAILED: contact before shortlist';
  assert d -> 'eligibility' ->> 'overall' in ('meets_all', 'review', 'gaps'), 'E6 eligibility computed';
  perform public.company_set_application_status(v_app, 'shortlisted', null, null);
  assert public.company_get_application(v_app) -> 'candidate' ->> 'email' is not null, 'E6 contact after shortlist';
end $$;

-- E7: another company sees nothing of this.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$ begin
  assert not exists (select 1 from public.applications where id = (select v::uuid from e2e where k = 'app')), 'E7 FAILED: row';
  begin
    perform public.company_get_application((select v::uuid from e2e where k = 'app'));
    raise exception 'E7 FAILED: application read';
  exception when others then if sqlerrm like 'E7 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_upsert_job((select v::uuid from e2e where k = 'org'), (select v::uuid from e2e where k = 'job'),
                                      '{"title":"Hijacked"}');
    raise exception 'E7 FAILED: job edited';
  exception when others then if sqlerrm like 'E7 FAILED%' then raise; end if;
  end;
end $$;

-- E8: interview request answered through Hiriza.
reset role;
set role authenticated;
set request.jwt.claim.sub = '77777777-0000-0000-0000-000000000001';
do $$
declare v_iv uuid;
begin
  v_iv := public.company_schedule_interview((select v::uuid from e2e where k = 'app'), now() + interval '2 days',
            'Operations round', 'on_site', 45, null, '4th Floor, Dock Road, Mumbai', null, null, null);
  insert into e2e values ('iv', v_iv::text);
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
select public.candidate_respond_interview((select v::uuid from e2e where k = 'iv'), 'accepted', null);

-- E9: team. The owner invites a recruiter by email; the recruiter accepts and can work, but not manage the team.
reset role;
set role authenticated;
set request.jwt.claim.sub = '77777777-0000-0000-0000-000000000001';
do $$ begin
  perform public.org_invite_member((select v::uuid from e2e where k = 'org'), 'rae@orbitfreight.test', 'recruiter', null);
end $$;

reset role;
insert into e2e select 'token', token from public.organization_invitations
 where email = 'rae@orbitfreight.test' and accepted_at is null and revoked_at is null;

set role authenticated;
set request.jwt.claim.sub = '77777777-0000-0000-0000-000000000002';
do $$
declare v_org uuid := (select v::uuid from e2e where k = 'org');
begin
  perform public.org_accept_invitation((select v from e2e where k = 'token'));
  assert exists (select 1 from public.company_list_applications(v_org, null, null, null, 50, 0)), 'E9 recruiter sees applicants';
  begin
    perform public.org_invite_member(v_org, 'someone@orbitfreight.test', 'analyst', null);
    raise exception 'E9 FAILED: recruiter invited';
  exception when others then if sqlerrm like 'E9 FAILED%' then raise; end if;
  end;
  -- E10: lifecycle. Pause, resume, close.
  perform public.company_set_job_status((select v::uuid from e2e where k = 'job'), 'paused');
  perform public.company_set_job_status((select v::uuid from e2e where k = 'job'), 'published');
  perform public.company_set_job_status((select v::uuid from e2e where k = 'job'), 'closed');
  assert (select status from public.test_jobs() where id = (select v::uuid from e2e where k = 'job')) = 'closed', 'E10 closed';
  begin
    perform public.company_set_job_status((select v::uuid from e2e where k = 'job'), 'published');
    raise exception 'E10 FAILED: closed vacancy reopened';
  exception when others then if sqlerrm like 'E10 FAILED%' then raise; end if;
  end;
end $$;

-- E11: the communication trail for this company.
reset role;
do $$
declare v_org uuid := (select v::uuid from e2e where k = 'org'); v_job uuid := (select v::uuid from e2e where k = 'job');
begin
  assert exists (select 1 from public.email_outbox where org_id = v_org and template = 'company_welcome'), 'E11 welcome';
  assert exists (select 1 from public.email_outbox where org_id = v_org and template = 'verification_submitted'), 'E11 verification submitted';
  assert exists (select 1 from public.email_outbox where org_id = v_org and subject like '%is verified'), 'E11 verified';
  assert exists (select 1 from public.email_outbox where org_id = v_org and template = 'job_submitted'), 'E11 job submitted';
  assert exists (select 1 from public.email_outbox where org_id = v_org and subject like 'Vacancy approved:%'), 'E11 approved';
  assert exists (select 1 from public.email_outbox where org_id = v_org and subject like 'Vacancy closed:%'), 'E11 closed';
  assert exists (select 1 from public.email_outbox where org_id = v_org and template = 'team_invitation'), 'E11 invitation';
  assert exists (select 1 from public.email_outbox where org_id = v_org and template = 'team_welcome'), 'E11 team welcome';
  assert exists (select 1 from public.notifications where kind = 'interview_response' and org_id = v_org), 'E11 interview reply';
  assert (select array_agg(to_status::text order by created_at, id) from public.job_status_history where job_id = v_job)
         @> array['pending_review', 'published', 'paused', 'closed'], 'E11 status history';
  -- Nothing about Orbit reached another organization's members.
  assert not exists (select 1 from public.notifications n
                      where n.org_id = v_org
                        and n.user_id not in (select user_id from public.organization_members where org_id = v_org)
                        and n.user_id <> 'aaaaaaaa-0000-0000-0000-000000000002'
                        and n.user_id not in (select user_id from public.user_roles where role = 'admin')),
    'E11 FAILED: notification leaked outside the organization';
end $$;

\echo 'ALL END-TO-END RELEASE TESTS PASSED'
