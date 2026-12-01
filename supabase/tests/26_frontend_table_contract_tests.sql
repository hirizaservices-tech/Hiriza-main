-- Frontend direct-table contract (added in the 30-Nov backend acceptance pass).
-- Every statement the browser sends straight to a table through the Data API is
-- replayed here as the same kind of signed-in user, under Supabase's default grants,
-- after all privilege changes (0022, 0029, 0031, 0032). A future REVOKE or policy
-- change that would break a screen fails this suite instead of failing in production.
\set ON_ERROR_STOP on
reset role;

create temp table fc (k text primary key, v text);
grant select, insert on fc to authenticated;
insert into fc select 'acme', id::text from public.organizations where slug = 'acme-robotics';

-- Job seeker (StudentShell, StudentProfile, Jobs, SessionRouter, AuthProvider)
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$
declare v_id uuid;
begin
  perform role from public.user_roles where user_id = auth.uid();
  perform account_status, account_kind, full_name from public.profiles where id = auth.uid();
  perform full_name from public.profiles where id = auth.uid();
  perform avatar_path from public.student_profiles where user_id = auth.uid();
  perform * from public.student_profiles where user_id = auth.uid();
  perform id, name from public.career_tracks where is_active order by sort_order;
  perform id, skill from public.student_skills where student_id = auth.uid() order by created_at;
  perform id, title, description, url from public.student_projects where student_id = auth.uid();
  perform granted from public.employer_visibility_consents where student_id = auth.uid() order by created_at desc limit 1;
  perform s.id, t.kind from public.assessment_sessions s left join public.assessment_templates t on t.id = s.template_id
   where s.student_id = auth.uid() limit 1;

  update public.profiles set full_name = full_name where id = auth.uid();
  update public.student_profiles
     set college = college, degree = degree, branch = branch, graduation_year = graduation_year,
         career_track_id = career_track_id, location = location, bio = bio, github_url = github_url,
         linkedin_url = linkedin_url, portfolio_url = portfolio_url
   where user_id = auth.uid();
  update public.student_profiles set resume_path = resume_path where user_id = auth.uid();

  insert into public.student_skills (student_id, skill) values (auth.uid(), 'FC contract skill') returning id into v_id;
  delete from public.student_skills where id = v_id;
  insert into public.employer_visibility_consents (student_id, granted) values (auth.uid(), true);
end $$;

-- A brand-new job seeker creates their own student_profiles row on first visit.
reset role;
insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at)
values ('dddddddd-0000-0000-0000-0000000000fc', 'fc-student@test.dev', '{"full_name":"FC Student"}'::jsonb, now());
delete from public.student_profiles where user_id = 'dddddddd-0000-0000-0000-0000000000fc';
set role authenticated;
set request.jwt.claim.sub = 'dddddddd-0000-0000-0000-0000000000fc';
insert into public.student_profiles (user_id) values ('dddddddd-0000-0000-0000-0000000000fc');

-- Company owner (CompanyProfile locations, Candidates/JobEditor track pickers)
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select v::uuid from fc where k = 'acme'); v_loc uuid;
begin
  perform * from public.organization_locations where org_id = v_org order by is_headquarters desc;
  insert into public.organization_locations (org_id, city, region, country, is_headquarters, label)
  values (v_org, 'FC City', null, 'India', false, null) returning id into v_loc;
  delete from public.organization_locations where id = v_loc;
  assert not exists (select 1 from public.organization_locations where id = v_loc), 'FC location removed';
  perform id, name from public.career_tracks;
end $$;

-- Administrator (AdminAudit, AdminSettings, AdminQuestionBank)
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$ begin
  perform id, action, entity_type, entity_id, details, created_at from public.audit_logs order by created_at desc limit 50;
  perform key, value from public.platform_settings;
  perform slug, name from public.career_tracks order by sort_order;
end $$;

-- The same tables stay closed to people who should not reach them.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare v_n int;
begin
  insert into public.organization_locations (org_id, city, country)
  values ((select v::uuid from fc where k = 'acme'), 'Hijack', 'India');
  raise exception 'FC FAILED: another company added a location';
exception when insufficient_privilege or check_violation then null;
  when others then
    if sqlerrm like 'FC FAILED%' then raise; end if;
    if sqlstate <> '42501' then raise exception 'FC unexpected error: % %', sqlstate, sqlerrm; end if;
end $$;
do $$ begin
  assert not exists (select 1 from public.audit_logs), 'FC FAILED: a company reads the platform audit log';
  assert not exists (select 1 from public.student_profiles where user_id = 'aaaaaaaa-0000-0000-0000-000000000002'),
    'FC FAILED: a company reads a student profile row';
end $$;

reset role;
\echo 'ALL FRONTEND TABLE CONTRACT TESTS PASSED'
