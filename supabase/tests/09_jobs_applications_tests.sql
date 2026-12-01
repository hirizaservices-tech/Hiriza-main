-- Executable tests for migration 0009 (jobs, applications) and the cross-side contract.
-- Runs after 08, and reuses the organizations it built: Acme (verified) and Rival (unverified).
\set ON_ERROR_STOP on
-- Since migration 0031 no client role may SELECT public.jobs directly (job reads go
-- through get_job()/search_jobs()). The tests inspect job rows through this test-only
-- SECURITY DEFINER wrapper, which exists in the disposable test database only.
reset role;
create or replace function public.test_jobs() returns setof public.jobs
  language sql stable security definer set search_path = public as $t$ select * from public.jobs $t$;
grant execute on function public.test_jobs() to anon, authenticated, service_role;


\set s2 '''aaaaaaaa-0000-0000-0000-000000000002'''
\set s3 '''aaaaaaaa-0000-0000-0000-000000000003'''

-- Two more job seekers with complete, applyable profiles.
reset role;
insert into auth.users (id, email, raw_user_meta_data) values
  (:s2, 's2@test.dev', '{"full_name":"Priya Candidate"}'::jsonb),
  (:s3, 's3@test.dev', '{"full_name":"Rohit Candidate"}'::jsonb);

do $$
declare v_track uuid := (select id from public.career_tracks where slug = 'software-development-engineer');
begin
  insert into public.student_profiles (user_id, college, degree, branch, graduation_year, career_track_id, location, resume_path)
  values ('aaaaaaaa-0000-0000-0000-000000000002', 'IIIT Surat', 'B.Tech', 'CSE', 2026, v_track, 'Pune',
          'aaaaaaaa-0000-0000-0000-000000000002/resume.pdf'),
         ('aaaaaaaa-0000-0000-0000-000000000003', 'NIT Trichy', 'B.Tech', 'ECE', 2025, v_track, 'Chennai',
          'aaaaaaaa-0000-0000-0000-000000000003/resume.pdf');
  insert into public.student_skills (student_id, skill) values
    ('aaaaaaaa-0000-0000-0000-000000000002', 'Python'),
    ('aaaaaaaa-0000-0000-0000-000000000002', 'React'),
    ('aaaaaaaa-0000-0000-0000-000000000003', 'Verilog');
end $$;

-- ===== Acme recruiter (Ben, c2) writes a vacancy =====
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';

-- T110: a recruiter can create a draft.
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_track uuid := (select id from public.career_tracks where slug = 'software-development-engineer');
  v_job uuid;
begin
  v_job := public.company_upsert_job(v_org, null, jsonb_build_object(
    'title', 'Graduate Software Engineer',
    'description', 'Join the Acme platform team and help build our robotics control plane from the ground up.',
    'career_track_id', v_track,
    'employment_type', 'full_time',
    'work_arrangement', 'hybrid',
    'experience_level', 'entry',
    'location_city', 'Pune', 'location_country', 'India',
    'salary_min', 900000, 'salary_max', 1400000, 'salary_currency', 'INR', 'salary_period', 'year',
    'openings', 3,
    'skills', jsonb_build_array('Python', 'React', 'SQL', '  Python  ')
  ));
  assert (select status from public.test_jobs() where id = v_job) = 'draft', 'T110 new job is a draft';
  -- Skills are trimmed and de-duplicated by the server.
  assert (select array_length(skills, 1) from public.test_jobs() where id = v_job) = 3,
    'T110 skills should be trimmed and de-duplicated';
  assert (select published_at from public.test_jobs() where id = v_job) is null, 'T110 not published yet';
end $$;

-- T111: a draft is invisible to the public job search.
do $$ begin
  assert (select count(*) from public.search_jobs(null, null, null, null, null, null, 50, 0)) = 0,
    'T111 FAILED: a draft appeared in job search';
end $$;

-- T112: screening questions are validated.
do $$
declare v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
begin
  begin
    perform public.company_set_screening_questions(v_job, jsonb_build_array(
      jsonb_build_object('prompt', 'Pick one', 'kind', 'single_choice', 'options', jsonb_build_array('only one'))));
    raise exception 'T112 FAILED: a single-choice question with one option was accepted';
  exception when others then
    if sqlerrm like 'T112 FAILED%' then raise; end if;
  end;

  perform public.company_set_screening_questions(v_job, jsonb_build_array(
    jsonb_build_object('prompt', 'Do you have the right to work in India?', 'kind', 'yes_no',
                       'is_required', true, 'knockout_expected', true),
    jsonb_build_object('prompt', 'Link to your best project', 'kind', 'short_text', 'is_required', false)));
  assert (select count(*) from public.job_screening_questions where job_id = v_job) = 2, 'T112 two questions';
end $$;

-- T113 (revised for Phase 6 moderation, 2026-11-22): an unverified organization cannot even
-- submit a vacancy for review, let alone publish one. Rival is unverified, so its
-- own recruiter cannot publish, however the request is phrased.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'rival-dynamics');
  v_job uuid;
begin
  v_job := public.company_upsert_job(v_org, null, jsonb_build_object(
    'title', 'Unverified Role',
    'description', 'This vacancy belongs to an organization that has not been verified by Hiriza yet.'));
  begin
    perform public.company_submit_job(v_job);
    raise exception 'T113 FAILED: an unverified organization submitted a vacancy';
  exception when others then
    if sqlerrm like 'T113 FAILED%' then raise; end if;
    assert sqlerrm like '%verified%', 'T113 wrong error: ' || sqlerrm;
  end;
  assert (select status from public.test_jobs() where id = v_job) = 'draft', 'T113 still a draft';
end $$;

-- T114: Rival cannot see or touch Acme's vacancy. The job id is staged outside any client role,
-- the way an attacker who learned an id some other way would have it.
reset role;
create temp table acme_job (id uuid, org uuid);
-- The outsider is handed Acme's organization id directly: since 0029 non-members cannot
-- look it up, but the server must still refuse someone who learned it elsewhere.
insert into acme_job select id, org_id from public.test_jobs() where title = 'Graduate Software Engineer';
grant select on acme_job to authenticated;

set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare v_acme_job uuid := (select id from acme_job);
begin
  assert v_acme_job is not null, 'T114 fixture: no job staged';
  -- Acme's draft is not even visible as a row.
  -- Since 0031 the job table refuses every client read outright (stronger than "no rows").
  begin
    perform 1 from public.jobs where id = v_acme_job;
    raise exception 'T114 FAILED: read another organization''s draft vacancy';
  exception when insufficient_privilege then null;
  end;
  assert (select count(*) from public.job_screening_questions where job_id = v_acme_job) = 0,
    'T114 FAILED: read another organization''s screening questions';

  begin
    perform public.company_set_job_status(v_acme_job, 'closed');
    raise exception 'T114 FAILED: closed another organization''s vacancy';
  exception when others then
    if sqlerrm like 'T114 FAILED%' then raise; end if;
    assert sqlerrm like '%not a member%', 'T114 wrong status error: ' || sqlerrm;
  end;

  begin
    perform public.company_upsert_job(
      (select org from acme_job), v_acme_job,
      '{"title":"Hijacked"}'::jsonb);
    raise exception 'T114 FAILED: upserted into another organization';
  exception when others then
    if sqlerrm like 'T114 FAILED%' then raise; end if;
    assert sqlerrm like '%not a member%', 'T114 wrong upsert error: ' || sqlerrm;
  end;

  begin
    perform public.company_duplicate_job(v_acme_job);
    raise exception 'T114 FAILED: duplicated another organization''s vacancy';
  exception when others then
    if sqlerrm like 'T114 FAILED%' then raise; end if;
  end;

  begin
    perform public.company_set_screening_questions(v_acme_job, '[]'::jsonb);
    raise exception 'T114 FAILED: rewrote another organization''s screening questions';
  exception when others then
    if sqlerrm like 'T114 FAILED%' then raise; end if;
  end;
end $$;

-- T114b: nothing was changed, checked outside any client role.
reset role;
do $$ begin
  assert (select title from public.test_jobs() where id = (select id from acme_job)) = 'Graduate Software Engineer',
    'T114b FAILED: the vacancy was modified';
  assert (select status from public.test_jobs() where id = (select id from acme_job)) = 'draft',
    'T114b FAILED: the vacancy status was changed';
  assert (select count(*) from public.test_jobs() where title = 'Graduate Software Engineer (copy)') = 0,
    'T114b FAILED: a copy was created by an outsider';
  assert (select count(*) from public.job_screening_questions
           where job_id = (select id from acme_job)) = 2,
    'T114b FAILED: screening questions were changed';
end $$;

-- ===== Acme publishes =====
-- T115 (revised for Phase 6 moderation, 2026-11-22): a verified company can no longer publish
-- directly. It submits the vacancy, and a Hiriza administrator approves it.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  begin
    perform public.company_set_job_status(v_job, 'published');
    raise exception 'T115 FAILED: published without review';
  exception when others then
    if sqlerrm like 'T115 FAILED%' then raise; end if;
    assert sqlerrm like '%Submit this vacancy for review%', 'T115 wrong error: ' || sqlerrm;
  end;
  perform public.company_upsert_job(v_org, v_job,
                                    '{"category": "engineering"}'::jsonb);
  perform public.company_submit_job(v_job);
  assert (select status from public.test_jobs() where id = v_job) = 'pending_review', 'T115 pending review';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$
declare v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
begin
  perform public.admin_review_job(v_job, true, null);
  assert (select status from public.test_jobs() where id = v_job) = 'published', 'T115 published';
  assert (select published_at from public.test_jobs() where id = v_job) is not null, 'T115 published_at set';
end $$;

-- T116: an analyst can read the numbers but cannot write a vacancy.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000004';
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  assert public.org_role_of(v_org) = 'analyst', 'T116 fixture: expected analyst';
  assert (select count(*) from public.company_list_jobs(v_org, null)) = 1, 'T116 analyst reads the job list';
  begin
    perform public.company_upsert_job(v_org, null, jsonb_build_object(
      'title', 'Analyst Overreach', 'description', 'An analyst should never be able to create this vacancy at all.'));
    raise exception 'T116 FAILED: an analyst created a vacancy';
  exception when others then
    if sqlerrm like 'T116 FAILED%' then raise; end if;
    assert sqlerrm like '%does not allow%', 'T116 wrong error: ' || sqlerrm;
  end;
  -- An analyst must not reach applicant records.
  begin
    perform public.company_list_applications(v_org, null, null, null, 50, 0);
    raise exception 'T116 FAILED: an analyst read the applicant list';
  exception when others then
    if sqlerrm like 'T116 FAILED%' then raise; end if;
  end;
end $$;

-- ===== CROSS-SIDE: the published vacancy reaches candidate discovery =====
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';

-- T117: the candidate sees Acme's published vacancy, and never Rival's unverified draft.
do $$
declare
  v_count int;
  v_title text;
  v_total bigint;
begin
  select count(*) into v_count from public.search_jobs(null, null, null, null, null, null, 50, 0);
  assert v_count = 1, 'T117 expected exactly one discoverable vacancy, got ' || v_count;
  select title, total_count into v_title, v_total
    from public.search_jobs(null, null, null, null, null, null, 50, 0);
  assert v_title = 'Graduate Software Engineer', 'T117 wrong vacancy: ' || v_title;
  assert v_total = 1, 'T117 total_count';
  -- Public job discovery keeps employer identity confidential before an application.
  assert (select org_name from public.search_jobs(null, null, null, null, null, null, 50, 0)) = 'Confidential employer',
    'T117 employer name is anonymized';
  assert (select org_id from public.search_jobs(null, null, null, null, null, null, 50, 0)) is null,
    'T117 employer id is hidden';
  assert (select org_logo_path from public.search_jobs(null, null, null, null, null, null, 50, 0)) is null,
    'T117 employer logo is hidden';
  assert (select org_industry from public.search_jobs(null, null, null, null, null, null, 50, 0)) is null,
    'T117 employer industry is hidden';
  assert (select count(*) from public.search_jobs('Acme Robotics', null, null, null, null, null, 50, 0)) = 0,
    'T117 cannot infer employer through company-name search';
  -- Filters work and do not leak.
  assert (select count(*) from public.search_jobs('React', null, null, null, null, null, 50, 0)) = 1, 'T117 skill search';
  assert (select count(*) from public.search_jobs('Nonexistent', null, null, null, null, null, 50, 0)) = 0, 'T117 miss';
  assert (select count(*) from public.search_jobs(null, null, 'internship', null, null, null, 50, 0)) = 0, 'T117 type filter';
  assert (select count(*) from public.search_jobs(null, null, null, 'hybrid', null, null, 50, 0)) = 1, 'T117 arrangement filter';
  assert (select count(*) from public.search_jobs(null, null, null, null, null, 'Pune', 50, 0)) = 1, 'T117 location filter';
end $$;

-- T117b: the ordinary student created in test 08 can discover the vacancy once
-- the verified employer publishes it. This assertion belongs after T110-T117
-- create and publish the job; test 08 runs before this fixture exists.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert public.is_active_student(), 'T117b original student remains active';
  assert not public.is_work_account(), 'T117b original student is not a work account';
  assert exists (
    select 1
      from public.search_jobs(null, null, null, null, null, null, 50, 0)
     where org_name = 'Confidential employer'
  ), 'T117b original student discovers vacancies without employer identity';
end $$;

-- Restore Priya (s2), whose application flow is tested by T118 onward.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';

-- T118: the candidate receives the advert and questions, but never employer identity or internal fields.
do $$
declare v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
        v jsonb;
begin
  v := public.get_job(v_job);
  assert (v -> 'organization' ->> 'name') = 'Confidential employer', 'T118 employer name is anonymized';
  assert v -> 'organization' ->> 'id' is null, 'T118 employer id hidden';
  assert v -> 'organization' ->> 'slug' is null, 'T118 employer slug hidden';
  assert v -> 'organization' ->> 'website_url' is null, 'T118 employer website hidden';
  assert v -> 'organization' ->> 'logo_path' is null, 'T118 employer logo hidden';
  assert v -> 'organization' ->> 'description' is null, 'T118 employer description hidden';
  assert v -> 'organization' ->> 'tagline' is null, 'T118 employer tagline hidden';
  assert v -> 'organization' ->> 'industry' is null, 'T118 employer industry hidden';
  assert v -> 'organization' ->> 'company_size' is null, 'T118 employer size hidden';
  assert jsonb_array_length(v -> 'organization' -> 'locations') = 0, 'T118 employer office locations hidden';
  assert (v -> 'organization' ->> 'verification_status') = 'verified', 'T118 verified employer';
  assert jsonb_array_length(v -> 'screening_questions') = 2, 'T118 screening questions';
  -- jsonb_build_object turns a NULL into JSON null, not SQL NULL.
  assert jsonb_typeof(v -> 'my_application') = 'null', 'T118 not applied yet';
  assert (v ->> 'is_team_member') = 'false', 'T118 not a team member';
  assert (v -> 'job' ->> 'salary_min') = '900000.00', 'T118 public salary is shown';
end $$;

-- T119: a required knockout question must be answered, and a wrong answer rejects straight away.
do $$
declare
  v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
  v_app uuid;
  v_q   uuid;
begin
  -- Since 0022 candidates read the questions through get_job(), not the table.
  assert not exists (select 1 from public.job_screening_questions where job_id = v_job),
    'T119 FAILED: candidate read the screening table (knockout answers)';
  select (q ->> 'id')::uuid into v_q from jsonb_array_elements(public.get_job(v_job) -> 'screening_questions') q
   where q ->> 'kind' = 'yes_no';
  assert (select q ->> 'knockout_expected' from jsonb_array_elements(public.get_job(v_job) -> 'screening_questions') q
           where q ->> 'kind' = 'yes_no') is null, 'T119 FAILED: knockout answer shown to candidate';
  begin
    perform public.apply_to_job(v_job, 'Keen to join.', '[]'::jsonb);
    raise exception 'T119 FAILED: applied without answering a required question';
  exception when others then
    if sqlerrm like 'T119 FAILED%' then raise; end if;
    assert sqlerrm like '%required screening%', 'T119 wrong error: ' || sqlerrm;
  end;

  v_app := public.apply_to_job(v_job, 'Keen to join Acme.', jsonb_build_array(
    jsonb_build_object('question_id', v_q, 'answer_bool', true)));
  assert (select status from public.applications where id = v_app) = 'submitted', 'T119 submitted';
  -- The resume path is snapshotted at the moment of applying.
  assert (select resume_path from public.applications where id = v_app)
         = 'aaaaaaaa-0000-0000-0000-000000000002/resume.pdf', 'T119 resume snapshot';
  assert (select count(*) from public.application_status_history where application_id = v_app) = 1,
    'T119 history row written';
end $$;

-- T120: applying twice to the same vacancy is refused.
do $$
declare
  v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
  v_q   uuid := (select (q ->> 'id')::uuid
                   from jsonb_array_elements(public.get_job((select id from public.test_jobs() where title = 'Graduate Software Engineer'))
                                             -> 'screening_questions') q
                  where q ->> 'kind' = 'yes_no');
begin
  begin
    perform public.apply_to_job(v_job, 'again', jsonb_build_array(
      jsonb_build_object('question_id', v_q, 'answer_bool', true)));
    raise exception 'T120 FAILED: applied twice';
  exception when others then
    if sqlerrm like 'T120 FAILED%' then raise; end if;
    assert sqlerrm like '%already applied%', 'T120 wrong error: ' || sqlerrm;
  end;
end $$;

-- T121: a knockout answer rejects the application immediately, with a reason recorded.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$
declare
  v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
  v_q   uuid := (select (q ->> 'id')::uuid
                   from jsonb_array_elements(public.get_job((select id from public.test_jobs() where title = 'Graduate Software Engineer'))
                                             -> 'screening_questions') q
                  where q ->> 'kind' = 'yes_no');
  v_app uuid;
begin
  v_app := public.apply_to_job(v_job, null, jsonb_build_array(
    jsonb_build_object('question_id', v_q, 'answer_bool', false)));
  assert (select status from public.applications where id = v_app) = 'rejected',
    'T121 a failed knockout answer should reject the application';
  assert (select count(*) from public.application_status_history
           where application_id = v_app and actor_side = 'system') = 1, 'T121 system history row';
end $$;

-- T122: a candidate sees their own applications and nobody else's.
do $$ begin
  assert (select count(*) from public.my_applications()) = 1, 'T122 own applications only';
  assert (select count(*) from public.applications) = 1,
    'T122 FAILED: a candidate can read another candidate''s application row';
end $$;

-- T123: a candidate cannot change their own application status, only withdraw it.
do $$
declare v_app uuid := (select application_id from public.my_applications());
begin
  begin
    perform public.company_set_application_status(v_app, 'hired', 'self-hire', null);
    raise exception 'T123 FAILED: a candidate moved their own application';
  exception when others then
    if sqlerrm like 'T123 FAILED%' then raise; end if;
    assert sqlerrm like '%not a member%', 'T123 wrong error: ' || sqlerrm;
  end;
  begin
    update public.applications set status = 'hired' where id = v_app;
    raise exception 'T123 FAILED: a candidate wrote to applications directly';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T123 FAILED%' then raise; end if;
  end;
  assert (select status from public.applications where id = v_app) = 'rejected', 'T123 status unchanged';
end $$;

-- T124: the transition table is exactly as specified, for both sides.
do $$ begin
  -- A candidate may only withdraw.
  assert      public.application_transition_allowed('submitted',   'withdrawn', 'candidate');
  assert      public.application_transition_allowed('offer',       'withdrawn', 'candidate');
  assert not  public.application_transition_allowed('submitted',   'hired',     'candidate');
  assert not  public.application_transition_allowed('submitted',   'shortlisted','candidate');
  assert not  public.application_transition_allowed('withdrawn',   'submitted', 'candidate');
  -- Terminal states are terminal for the company too.
  assert not  public.application_transition_allowed('hired',       'rejected',  'company');
  assert not  public.application_transition_allowed('withdrawn',   'in_review', 'company');
  -- Rejection is always available, and a rejected application can be reopened.
  assert      public.application_transition_allowed('submitted',   'rejected',  'company');
  assert      public.application_transition_allowed('interview',   'rejected',  'company');
  assert      public.application_transition_allowed('rejected',    'in_review', 'company');
  assert not  public.application_transition_allowed('rejected',    'hired',     'company');
  -- A stage cannot be skipped.
  assert not  public.application_transition_allowed('submitted',   'offer',     'company');
  assert not  public.application_transition_allowed('submitted',   'hired',     'company');
  assert not  public.application_transition_allowed('in_review',   'hired',     'company');
  assert      public.application_transition_allowed('submitted',   'in_review', 'company');
  assert      public.application_transition_allowed('shortlisted', 'interview', 'company');
  assert      public.application_transition_allowed('offer',       'hired',     'company');
  -- An unknown side is never allowed anything.
  assert not  public.application_transition_allowed('submitted',   'in_review', 'admin');
end $$;

-- ===== CROSS-SIDE: the application reaches the employer's dashboard =====
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';

-- T125: both applications appear for Acme, with the candidate details an employer is entitled to.
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_count int;
  r record;
begin
  select count(*) into v_count from public.company_list_applications(v_org, null, null, null, 50, 0);
  assert v_count = 2, 'T125 expected two applications, got ' || v_count;
  select * into r from public.company_list_applications(v_org, null, 'submitted', null, 50, 0);
  assert r.candidate_name = 'Priya Candidate', 'T125 candidate name';
  -- Since 0018 contact is held back until the shortlist stage; the candidate is reached through HIRIZA.
  assert r.candidate_email is null, 'T125 email withheld before shortlist';
  assert r.has_resume, 'T125 resume present';
  assert r.college = 'IIIT Surat', 'T125 education';
  assert 'Python' = any (r.skills), 'T125 skills';
  -- The employer notification was written by a trigger, not by any client.
  assert (select count(*) from public.my_notifications()
           where kind = 'application_received') = 2, 'T125 team notified';
end $$;

-- T126: the full application view carries screening answers, history and assessment results.
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_app uuid;
  v jsonb;
begin
  select application_id into v_app from public.company_list_applications(v_org, null, 'submitted', null, 50, 0);
  v := public.company_get_application(v_app);
  assert (v -> 'candidate' ->> 'full_name') = 'Priya Candidate', 'T126 candidate';
  assert (v -> 'candidate' ->> 'email') is null and not (v -> 'candidate' ->> 'contact_released')::boolean,
    'T126 contact withheld before shortlist';
  assert v ? 'eligibility' and v ? 'interviews', 'T126 eligibility and interviews present';
  assert jsonb_array_length(v -> 'screening_answers') = 1, 'T126 screening answer recorded';
  assert jsonb_array_length(v -> 'history') >= 1, 'T126 history';
  assert (v -> 'application' ->> 'status') = 'submitted', 'T126 status';
end $$;

-- T127: a stage cannot be skipped, and rejection needs a reason.
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_app uuid;
begin
  select application_id into v_app from public.company_list_applications(v_org, null, 'submitted', null, 50, 0);
  begin
    perform public.company_set_application_status(v_app, 'hired', 'straight to hired', null);
    raise exception 'T127 FAILED: skipped the pipeline';
  exception when others then
    if sqlerrm like 'T127 FAILED%' then raise; end if;
    assert sqlerrm like '%cannot move%', 'T127 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.company_set_application_status(v_app, 'rejected', null, null);
    raise exception 'T127 FAILED: rejected with no reason';
  exception when others then
    if sqlerrm like 'T127 FAILED%' then raise; end if;
    assert sqlerrm like '%reason%', 'T127 wrong reason error: ' || sqlerrm;
  end;
end $$;

-- T128: shortlisting works and every move is recorded.
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_app uuid;
begin
  select application_id into v_app
    from public.company_list_applications(v_org, null, 'submitted', null, 50, 0);
  perform public.company_set_application_status(v_app, 'in_review', 'Screening complete.', null);
  perform public.company_set_application_status(v_app, 'shortlisted', 'Strong project work.',
                                                'We would like to speak with you.');
  assert (select status from public.applications where id = v_app) = 'shortlisted', 'T128 shortlisted';
  assert (select count(*) from public.application_status_history where application_id = v_app) = 3,
    'T128 every move is recorded';
end $$;

-- T128b: a recruiter cannot read the platform audit log or anybody's notifications, so these are
-- checked outside any client role. They are what the CANDIDATE will be shown.
reset role;
do $$
declare
  v_app uuid := (select a.id from public.applications a
                  join public.profiles p on p.id = a.candidate_id
                 where p.email = 's2@test.dev');
  v_cand uuid := (select id from public.profiles where email = 's2@test.dev');
begin
  assert (select count(*) from public.notifications
           where user_id = v_cand and kind = 'application_status_changed') = 2,
    'T128b the candidate is notified on each move';
  assert (select count(*) from public.audit_logs
           where action = 'application.status_changed' and entity_id = v_app::text) = 2, 'T128b audited';
  -- The withdrawn-by-knockout application generated no candidate status notification, because the
  -- trigger only speaks for moves the employer made.
  assert (select count(*) from public.notifications
           where kind = 'application_status_changed'
             and user_id = (select id from public.profiles where email = 's3@test.dev')) = 1,
    'T128b the auto-rejected candidate is told once';
end $$;

set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';

-- T129: internal notes and ratings exist for the team and are never exposed to the candidate.
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_app uuid;
begin
  select application_id into v_app from public.company_list_applications(v_org, null, 'shortlisted', null, 50, 0);
  perform public.company_rate_application(v_app, 4);
  perform public.company_add_application_note(v_app, 'Ask about the robotics simulator project.');
  assert (public.company_get_application(v_app) -> 'application' ->> 'internal_rating')::int = 4, 'T129 rating saved';
  assert (select count(*) from public.application_notes where application_id = v_app) = 1, 'T129 note saved';
end $$;

-- ===== CROSS-SIDE: the candidate sees the new status, and nothing internal =====
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$
declare r record;
begin
  select * into r from public.my_applications();
  assert r.status = 'shortlisted', 'T130 the candidate sees the status the company set';
  assert r.candidate_message = 'We would like to speak with you.', 'T130 candidate-facing message';
  assert r.org_name = 'Acme Robotics', 'T130 employer identity is disclosed on the candidate own application after applying';
  -- The candidate receives the employer identity from their own application RPC;
  -- the raw organization directory remains closed to candidate REST reads.
  assert (public.get_job(r.job_id) -> 'organization' ->> 'name') = 'Confidential employer',
    'T130 job detail remains anonymous after application';
  -- Internal notes and the internal rejection reason are never readable by the candidate.
  assert (select count(*) from public.application_notes) = 0,
    'T130 FAILED: a candidate read the employer''s internal notes';
  -- Since 0022 the internal columns are not readable through the table API at all.
  begin
    perform internal_rating from public.applications limit 1;
    raise exception 'T130 FAILED: candidate read internal_rating';
  exception when insufficient_privilege then null;
  end;
  begin
    perform rejection_reason from public.applications limit 1;
    raise exception 'T130 FAILED: candidate read rejection_reason';
  exception when insufficient_privilege then null;
  end;
  begin
    perform note from public.application_status_history limit 1;
    raise exception 'T130 FAILED: candidate read history notes';
  exception when insufficient_privilege then null;
  end;
  -- The candidate does see their own status history, which is their own record.
  assert (select count(*) from public.application_status_history) = 3, 'T130 own history visible';
  -- Unread notifications arrived for the real events only.
  assert (select count(*) from public.my_notifications(true, 50)) = 2, 'T130 notifications';
end $$;

-- T131: withdrawing is the candidate's own decision and closes the application.
do $$
declare v_app uuid := (select application_id from public.my_applications());
begin
  perform public.withdraw_application(v_app, 'Accepted another offer.');
  assert (select status from public.applications where id = v_app) = 'withdrawn', 'T131 withdrawn';
  -- It cannot be withdrawn twice.
  begin
    perform public.withdraw_application(v_app, null);
    raise exception 'T131 FAILED: withdrew twice';
  exception when others then
    if sqlerrm like 'T131 FAILED%' then raise; end if;
  end;
end $$;

-- T132: once withdrawn, the company cannot move it either.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
  v_app uuid;
begin
  select application_id into v_app from public.company_list_applications(v_org, null, 'withdrawn', null, 50, 0);
  begin
    perform public.company_set_application_status(v_app, 'interview', 'ignore the withdrawal', null);
    raise exception 'T132 FAILED: moved a withdrawn application';
  exception when others then
    if sqlerrm like 'T132 FAILED%' then raise; end if;
    assert sqlerrm like '%cannot move%', 'T132 wrong error: ' || sqlerrm;
  end;
end $$;

-- T133: screening questions cannot be rewritten once people have answered them.
do $$
declare v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
begin
  begin
    perform public.company_set_screening_questions(v_job, '[]'::jsonb);
    raise exception 'T133 FAILED: rewrote questions after answers existed';
  exception when others then
    if sqlerrm like 'T133 FAILED%' then raise; end if;
    assert sqlerrm like '%already answered%', 'T133 wrong error: ' || sqlerrm;
  end;
end $$;

-- T134: duplicating a vacancy copies the questions and starts as a draft.
do $$
declare
  v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
  v_new uuid;
begin
  v_new := public.company_duplicate_job(v_job);
  assert (select status from public.test_jobs() where id = v_new) = 'draft', 'T134 copy is a draft';
  assert (select title from public.test_jobs() where id = v_new) = 'Graduate Software Engineer (copy)', 'T134 title';
  assert (select count(*) from public.job_screening_questions where job_id = v_new) = 2, 'T134 questions copied';
  assert (select published_at from public.test_jobs() where id = v_new) is null, 'T134 not published';
end $$;

-- T135: pausing a vacancy removes it from discovery and blocks new applications.
do $$
declare v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
begin
  perform public.company_set_job_status(v_job, 'paused');
  assert (select status from public.test_jobs() where id = v_job) = 'paused', 'T135 paused';
end $$;

-- A candidate who has NOT applied can no longer discover or open it.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$
declare v_job uuid := (select id from acme_job);
begin
  assert (select count(*) from public.search_jobs(null, null, null, null, null, null, 50, 0)) = 0,
    'T135 FAILED: a paused vacancy is still discoverable';
  begin
    perform public.get_job(v_job);
    raise exception 'T135 FAILED: a paused advert is readable by someone who never applied';
  exception when others then
    if sqlerrm like 'T135 FAILED%' then raise; end if;
    assert sqlerrm like '%not open%', 'T135 wrong error: ' || sqlerrm;
  end;
end $$;

-- T135b: a candidate who DID apply keeps access to the advert, so pausing a vacancy does not hide
-- it from the people already in its pipeline.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$
declare
  v_job uuid := (select id from acme_job);
  v jsonb;
begin
  v := public.get_job(v_job);
  assert (v -> 'job' ->> 'title') = 'Graduate Software Engineer', 'T135b applicant can still read the advert';
  assert (v -> 'my_application' ->> 'status') = 'rejected', 'T135b own application attached';
  -- It is still gone from open discovery.
  assert (select count(*) from public.search_jobs(null, null, null, null, null, null, 50, 0)) = 0,
    'T135b FAILED: paused vacancy back in discovery';
  -- Applying again is refused while it is paused.
  begin
    perform public.apply_to_job(v_job, null, '[]'::jsonb);
    raise exception 'T135b FAILED: applied to a paused vacancy';
  exception when others then
    if sqlerrm like 'T135b FAILED%' then raise; end if;
  end;
end $$;

-- T136: restore the vacancy for the files that follow.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_job uuid := (select id from public.test_jobs() where title = 'Graduate Software Engineer');
begin
  perform public.company_set_job_status(v_job, 'published');
  assert (select status from public.test_jobs() where id = v_job) = 'published', 'T136 republished';
end $$;

reset role;
\echo 'ALL JOBS AND APPLICATION TESTS PASSED'
