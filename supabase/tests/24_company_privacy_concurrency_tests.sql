-- HIRIZA 29-Nov-2026 privacy/concurrency regression tests (migration 0029).
-- This file is executed after the existing Company Side suites by run.sh/run-db-tests.mjs.
\set ON_ERROR_STOP on
reset role;
-- Fixture normalisation: suite 19 (T284) changed Ben to hiring_manager; these tests act as
-- Acme's recruiter, so put the role back (as the database owner, outside any client role).
update public.organization_members set role = 'recruiter'
 where user_id = 'bbbbbbbb-0000-0000-0000-000000000002'
   and org_id = (select id from public.organizations where slug = 'acme-robotics');


-- Contract regression: migration 0029 must preserve all 18 columns added by migration 0025.
do $$
declare
  v_out_columns integer;
  v_result text;
begin
  select cardinality(proallargtypes), pg_get_function_result(oid)
    into v_out_columns, v_result
    from pg_proc
   where oid = 'public.my_interviews()'::regprocedure;

  assert v_out_columns = 18,
    'HZ11 my_interviews() must retain its 18-column candidate response contract';
  assert position('candidate_response' in v_result) > 0
     and position('candidate_response_note' in v_result) > 0
     and position('candidate_responded_at' in v_result) > 0
     and position('can_respond' in v_result) > 0
     and position('candidate_suggested_slots' in v_result) > 0,
    'HZ11 my_interviews() must retain all candidate response fields';
end $$;

-- HZ-01: verify the public REST/RPC boundary as an anonymous visitor too.
reset role;
select set_config(
  'test.hz01_public_job',
  (select id::text from public.test_jobs() where status = 'published' order by published_at desc limit 1),
  false
);
set role anon;
do $$
declare
  v_job uuid := current_setting('test.hz01_public_job')::uuid;
  v_row record;
  v_detail jsonb;
begin
  assert not has_table_privilege('anon', 'public.organizations', 'SELECT'),
    'HZ01 anonymous REST cannot read the organizations table';
  assert not has_column_privilege('anon', 'public.organizations', 'name', 'SELECT')
     and not has_column_privilege('anon', 'public.organizations', 'slug', 'SELECT')
     and not has_column_privilege('anon', 'public.organizations', 'logo_path', 'SELECT')
     and not has_column_privilege('anon', 'public.organizations', 'industry', 'SELECT'),
    'HZ01 anonymous REST cannot read organization identity columns';
  assert not has_column_privilege('anon', 'public.jobs', 'org_id', 'SELECT')
     and not has_column_privilege('authenticated', 'public.jobs', 'org_id', 'SELECT'),
    'HZ01 anon/authenticated REST cannot map a job through jobs.org_id';
  assert not has_table_privilege('anon', 'public.organization_locations', 'SELECT'),
    'HZ01 anonymous REST cannot read employer office locations directly';
  assert not exists (
    select 1 from pg_policies
     where schemaname = 'public' and tablename = 'organizations' and policyname = 'orgs_select_verified'
  ), 'HZ01 public organization-directory RLS policy must be removed';
  assert not exists (
    select 1 from pg_policies
     where schemaname = 'public' and tablename = 'organization_locations' and policyname = 'org_locations_select_public'
  ), 'HZ01 public organization-location RLS policy must be removed';

  select * into v_row from public.search_jobs(null, null, null, null, null, null, 50, 0) limit 1;
  assert v_row.org_id is null, 'HZ01 anonymous search hides organization id';
  assert v_row.org_name = 'Confidential employer', 'HZ01 anonymous search uses neutral label';
  assert v_row.org_logo_path is null and v_row.org_industry is null,
    'HZ01 anonymous search hides employer logo and industry';
  v_detail := public.get_job(v_job);
  assert v_detail -> 'organization' ->> 'name' = 'Confidential employer',
    'HZ01 anonymous job detail hides company name';
  assert v_detail -> 'organization' ->> 'id' is null
     and v_detail -> 'organization' ->> 'slug' is null
     and v_detail -> 'organization' ->> 'website_url' is null
     and v_detail -> 'organization' ->> 'logo_path' is null,
    'HZ01 anonymous job detail hides all identity fields';
end $$;
reset role;

-- Authenticated candidates can query the organization relations, but RLS must reveal no
-- verified-company directory rows or private office locations. Company members retain access.
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  assert (select count(id) from public.organizations where slug = 'acme-robotics') = 0,
    'HZ01 candidate REST cannot read a verified company profile';
  assert (select count(*) from public.organization_locations) = 0,
    'HZ01 candidate REST cannot read verified employer office locations';
end $$;
reset role;

-- HZ-02: employers cannot use the Storage REST API to read resume objects directly.
reset role;
insert into storage.objects (bucket_id, name)
values ('resumes', 'aaaaaaaa-0000-0000-0000-000000000002/resume.pdf');

set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
begin
  assert not exists (
    select 1 from pg_policies
     where schemaname = 'storage' and tablename = 'objects' and policyname = 'resumes_select_employer'
  ), 'HZ02 employer Storage SELECT policy must be removed';
  assert (select count(*) from storage.objects where bucket_id = 'resumes') = 0,
    'HZ02 company member cannot directly read resume objects';
end $$;

-- The authorization RPC remains available to the Edge Function and writes exactly one access log.
-- A recruiter may not read the access log (audit.view), so the count is taken outside any client role.
reset role;
create temp table hz02_count as
  select count(*) as n from public.document_access_log
   where subject_id = 'aaaaaaaa-0000-0000-0000-000000000002' and actor_id = 'bbbbbbbb-0000-0000-0000-000000000002';
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_candidate uuid := 'aaaaaaaa-0000-0000-0000-000000000002';
  v_grant jsonb;
begin
  v_grant := public.company_request_resume(v_org, v_candidate);
  assert v_grant ->> 'bucket' = 'resumes', 'HZ02 audited RPC still grants eligible access';
  assert v_grant ->> 'path' = v_candidate::text || '/resume.pdf', 'HZ02 RPC returns the candidate-owned path';
end $$;
reset role;
do $$ begin
  assert (select count(*) from public.document_access_log
           where subject_id = 'aaaaaaaa-0000-0000-0000-000000000002' and actor_id = 'bbbbbbbb-0000-0000-0000-000000000002')
         = (select n from hz02_count) + 1, 'HZ02 exactly one access record is written';
end $$;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';


-- HZ-01: notification payloads and direct REST reads cannot reveal a legacy employer name.
reset role;
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_candidate uuid := 'aaaaaaaa-0000-0000-0000-000000000002';
begin
  -- Simulate a notification created before the privacy migration.
  insert into public.notifications (user_id, kind, title, body, link, entity_type, entity_id, org_id)
  values (v_candidate, 'message_received', 'Message from Acme Robotics',
          'Acme Robotics shared an update.', '/student/messages',
          'conversations', 'legacy-identity-fixture', v_org);

  -- New notifications must be neutral before either the email or in-app copy is persisted.
  perform public.push_notification(
    v_candidate, 'message_received', 'Message from Acme Robotics',
    'Acme Robotics sent a new message.', '/student/messages',
    'conversations', 'new-identity-fixture', v_org
  );
end $$;

set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$
declare
  v_row record;
begin
  assert not has_table_privilege('authenticated', 'public.notifications', 'SELECT'),
    'HZ01 direct notification REST SELECT must be revoked';
  begin
    perform count(*) from public.notifications;
    raise exception 'HZ01 FAILED: direct notification SELECT remained available';
  exception when insufficient_privilege then
    null;
  end;

  for v_row in select title, body, org_name from public.my_notifications()
                where title like '%Hiring team%' or body like '%Hiring team%' loop
    assert position('Acme Robotics' in v_row.title) = 0,
      'HZ01 legacy notification title must redact employer identity';
    assert position('Acme Robotics' in v_row.body) = 0,
      'HZ01 legacy notification body must redact employer identity';
    assert v_row.org_name = 'Hiring team',
      'HZ01 student notification organization label must be neutral';
  end loop;
  assert exists (
    select 1 from public.my_notifications()
     where title = 'Message from Hiring team' and body = 'Hiring team sent a new message.'
       and org_name = 'Hiring team'
  ), 'HZ01 newly written candidate notifications must be anonymized';
end $$;

-- HZ-03: direct inserts cannot create a sixth new question.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_job uuid;
begin
  v_job := public.company_upsert_job(v_org, null, jsonb_build_object(
    'title', 'HZ03 Question Cap Regression',
    'description', 'Regression fixture for the five-question database boundary.'
  ));
  perform set_config('test.hz03_question_job', v_job::text, false);
end $$;
reset role;
do $$
declare v_job uuid := current_setting('test.hz03_question_job')::uuid;
begin
  begin
    insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required)
    select v_job, n, 'Question ' || n, 'short_text', '{}'::text[], false
      from generate_series(1, 6) n;
    raise exception 'HZ03 FAILED: six questions were inserted';
  exception when others then
    if sqlerrm like 'HZ03 FAILED%' then raise; end if;
    assert sqlerrm like '%up to five%', 'HZ03 wrong error: ' || sqlerrm;
  end;
  assert (select count(*) from public.job_screening_questions where job_id = v_job) = 0,
    'HZ03 failed multi-row insert rolls back as a unit';
end $$;

-- HZ-03: create a legacy >5-question source as the database owner, then ensure duplication is blocked.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_job uuid;
begin
  v_job := public.company_upsert_job(v_org, null, jsonb_build_object(
    'title', 'HZ03 Legacy Over Limit Source',
    'description', 'Legacy source fixture for duplicate protection.'
  ));
  perform set_config('test.hz03_legacy_job', v_job::text, false);
end $$;
reset role;
alter table public.job_screening_questions disable trigger job_screening_question_limit;
insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required)
select current_setting('test.hz03_legacy_job')::uuid, n,
       'Legacy question ' || n, 'short_text', '{}'::text[], false
  from generate_series(1, 6) n;
alter table public.job_screening_questions enable trigger job_screening_question_limit;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
begin
  begin
    perform public.company_duplicate_job(current_setting('test.hz03_legacy_job')::uuid);
    raise exception 'HZ03 FAILED: duplicated a legacy job with more than five questions';
  exception when others then
    if sqlerrm like 'HZ03 FAILED%' then raise; end if;
    assert sqlerrm like '%more than five screening questions%', 'HZ03 duplicate wrong error: ' || sqlerrm;
  end;
end $$;

-- HZ-04/HZ-05: the two competing workflows serialize on the same job row and use the same timezone.
do $$
declare
  v_apply text := lower(pg_get_functiondef('public.apply_to_job(uuid,text,jsonb)'::regprocedure));
  v_questions text := lower(pg_get_functiondef('public.company_set_screening_questions(uuid,jsonb)'::regprocedure));
  v_search text := lower(pg_get_functiondef('public.search_jobs(text,uuid,public.employment_type,public.work_arrangement,public.experience_level,text,integer,integer)'::regprocedure));
  v_lifecycle text := lower(pg_get_functiondef('public.process_job_lifecycle()'::regprocedure));
  v_question_limit text := lower(pg_get_functiondef('public.enforce_job_screening_question_limit()'::regprocedure));
begin
  assert position('for update' in v_apply) > 0, 'HZ04 apply_to_job must lock the job row';
  assert position('for update' in v_questions) > 0, 'HZ04 question edits must lock the job row';
  assert position('for update' in v_question_limit) > 0, 'HZ04 direct question inserts must serialize on the job row';
  assert position('asia/kolkata' in v_apply) > 0, 'HZ05 apply_to_job must use the India business date';
  assert position('asia/kolkata' in v_search) > 0, 'HZ05 search_jobs must use the India business date';
  assert position('asia/kolkata' in v_lifecycle) > 0, 'HZ05 lifecycle must use the India business date';
end $$;

-- Explicit IST date boundary: 18:29:59 UTC is still the same India date; 18:30:00 UTC is next day.
do $$ begin
  assert ((timestamptz '2026-11-29 18:29:59+00' at time zone 'Asia/Kolkata')::date) = date '2026-11-29',
    'HZ05 last IST second of the day';
  assert ((timestamptz '2026-11-29 18:30:00+00' at time zone 'Asia/Kolkata')::date) = date '2026-11-30',
    'HZ05 first IST second of the next day';
end $$;

-- HZ-08: common punctuation and percent-encoded URL formatting variants are blocked.
-- job_fraud_screen() is internal (not executable by clients), so it is exercised as the owner.
reset role;
do $$
declare
  v_job public.jobs;
  v_result jsonb;
begin
  v_job := jsonb_populate_record(null::public.jobs,
    jsonb_build_object('title', 'Recruiter', 'description', 'Contact +91 (98765) 43210 for this job.'));
  v_result := public.job_fraud_screen(v_job);
  assert jsonb_array_length(v_result -> 'blocking') > 0, 'HZ08 formatted Indian mobile number blocked';

  v_job := jsonb_populate_record(null::public.jobs,
    jsonb_build_object('title', 'Recruiter', 'description', 'Contact https%3A%2F%2Fwa%2Eme%2F1234567890'));
  v_result := public.job_fraud_screen(v_job);
  assert exists (select 1 from jsonb_array_elements_text(v_result -> 'blocking') e where e like '%WhatsApp%'),
    'HZ08 percent-encoded WhatsApp URL blocked';

  v_job := jsonb_populate_record(null::public.jobs,
    jsonb_build_object('title', 'Recruiter', 'description', 'Experience with Python 3.11 and a 2026-2027 graduation cohort.'));
  v_result := public.job_fraud_screen(v_job);
  assert not exists (select 1 from jsonb_array_elements_text(v_result -> 'blocking') e where e like '%mobile number%'),
    'HZ08 ordinary versions and date ranges are not treated as phone numbers';
end $$;

reset role;
\echo 'HIRIZA 29-NOV PRIVACY / CONCURRENCY REGRESSION TESTS PASSED'
