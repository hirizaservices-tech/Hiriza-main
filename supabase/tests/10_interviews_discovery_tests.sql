-- Executable tests for migrations 0010 and 0011:
-- interviews and evaluations, talent pools, messaging, notifications, candidate discovery consent,
-- audited resume access, and the analytics figures.
-- Runs after 08 and 09.
\set ON_ERROR_STOP on
-- candidate_is_discoverable() is internal since 0022; the tests reach it through this
-- test-only wrapper, which exists in the test database only.
reset role;
create or replace function public.test_is_discoverable(p uuid) returns boolean
  language sql security definer set search_path = public as $t$ select public.candidate_is_discoverable(p) $t$;
grant execute on function public.test_is_discoverable(uuid) to authenticated;

reset role;
create temp table ids (k text primary key, v uuid);
insert into ids (k, v)
select 'acme', id from public.organizations where slug = 'acme-robotics';
insert into ids (k, v)
select 'rival', id from public.organizations where slug = 'rival-dynamics';
insert into ids (k, v)
select 'job', id from public.test_jobs() where title = 'Graduate Software Engineer';
insert into ids (k, v)
select 's2', id from public.profiles where email = 's2@test.dev';
insert into ids (k, v)
select 's3', id from public.profiles where email = 's3@test.dev';
insert into ids (k, v)
select 'app3', a.id from public.applications a
 join public.profiles p on p.id = a.candidate_id where p.email = 's3@test.dev';
grant select, insert on ids to authenticated;

-- s3's application was auto-rejected by the knockout question. Reopen it so there is a live
-- application to interview, using the company's own reopen path.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_app uuid := (select v from ids where k = 'app3');
begin
  perform public.company_set_application_status(v_app, 'in_review', 'Reopened after a manual check.', null);
  perform public.company_set_application_status(v_app, 'shortlisted', 'Good fit after all.', null);
  assert (select status from public.applications where id = v_app) = 'shortlisted', 'T140 fixture reopened';
end $$;

-- T141: a video interview needs a meeting link, an on-site one needs an address, and the time has
-- to be in the future.
do $$
declare v_app uuid := (select v from ids where k = 'app3');
begin
  begin
    perform public.company_schedule_interview(v_app, now() + interval '2 days', 'Technical round 1', 'video', 45, null, null, null, null, 'UTC');
    raise exception 'T141 FAILED: a video interview was scheduled with no link';
  exception when others then
    if sqlerrm like 'T141 FAILED%' then raise; end if;
    assert sqlerrm like '%meeting link%', 'T141 wrong link error: ' || sqlerrm;
  end;
  begin
    perform public.company_schedule_interview(v_app, now() + interval '2 days', 'Onsite', 'on_site', 45, null, null, null, null, 'UTC');
    raise exception 'T141 FAILED: an on-site interview was scheduled with no address';
  exception when others then
    if sqlerrm like 'T141 FAILED%' then raise; end if;
    assert sqlerrm like '%address%', 'T141 wrong address error: ' || sqlerrm;
  end;
  begin
    perform public.company_schedule_interview(v_app, now() - interval '5 days', 'Past', 'video', 45,
                                              'https://meet.test/x', null, null, null, 'UTC');
    raise exception 'T141 FAILED: scheduled an interview in the past';
  exception when others then
    if sqlerrm like 'T141 FAILED%' then raise; end if;
    assert sqlerrm like '%in the future%', 'T141 wrong time error: ' || sqlerrm;
  end;
end $$;

-- T142: scheduling works, assigns the interviewer, numbers the round, and moves the application
-- to the interview stage on its own.
do $$
declare
  v_app uuid := (select v from ids where k = 'app3');
  v_int uuid;
begin
  v_int := public.company_schedule_interview(
    v_app, now() + interval '3 days', 'Technical round 1', 'video', 60,
    'https://meet.test/acme-1', null, 'Bring a laptop.',
    array['bbbbbbbb-0000-0000-0000-000000000002'::uuid], 'Asia/Kolkata');
  assert (select round_number from public.company_interviews where id = v_int) = 1, 'T142 first round';
  assert (select status from public.company_interviews where id = v_int) = 'scheduled', 'T142 scheduled';
  assert (select count(*) from public.interview_assignments where interview_id = v_int) = 1, 'T142 assigned';
  assert (select status from public.applications where id = v_app) = 'interview',
    'T142 scheduling should move the application to the interview stage';
  insert into ids (k, v) values ('int1', v_int);
end $$;

-- T143: an interviewer has to come from the same organization.
do $$
declare v_app uuid := (select v from ids where k = 'app3');
begin
  begin
    perform public.company_schedule_interview(
      v_app, now() + interval '4 days', 'Technical round 2', 'video', 45,
      'https://meet.test/acme-2', null, null,
      array['bbbbbbbb-0000-0000-0000-000000000003'::uuid], 'UTC');
    raise exception 'T143 FAILED: assigned an interviewer from another organization';
  exception when others then
    if sqlerrm like 'T143 FAILED%' then raise; end if;
    assert sqlerrm like '%your own team%', 'T143 wrong error: ' || sqlerrm;
  end;
end $$;

-- T144: another organization cannot see or reschedule Acme's interview.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare v_int uuid := (select v from ids where k = 'int1');
begin
  assert (select count(*) from public.company_interviews where id = v_int) = 0,
    'T144 FAILED: read another organization''s interview';
  begin
    perform public.company_reschedule_interview(v_int, now() + interval '9 days', null);
    raise exception 'T144 FAILED: rescheduled another organization''s interview';
  exception when others then
    if sqlerrm like 'T144 FAILED%' then raise; end if;
    assert sqlerrm like '%not a member%', 'T144 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.company_list_interviews((select v from ids where k = 'acme'), null, null, null);
    raise exception 'T144 FAILED: listed another organization''s interviews';
  exception when others then
    if sqlerrm like 'T144 FAILED%' then raise; end if;
  end;
end $$;

-- ===== CROSS-SIDE: the candidate sees the interview =====
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';

-- T145: the candidate gets the time, the link and the instructions, and never the internal note.
do $$
declare r record;
begin
  select * into r from public.my_interviews();
  assert r.round_name = 'Technical round 1', 'T145 round name';
  assert r.meeting_url = 'https://meet.test/acme-1', 'T145 meeting link';
  assert r.instructions = 'Bring a laptop.', 'T145 instructions';
  assert r.org_name = 'Acme Robotics', 'T145 employer identity is available for an applicant interview';
  assert (select count(*) from public.my_notifications(true, 50)
           where kind = 'interview_scheduled') = 1, 'T145 notified once';
  assert (select org_name from public.my_notifications(true, 50)
           where kind = 'interview_scheduled' limit 1) = 'Hiring team',
    'T145 notification does not disclose employer identity';
  -- Evaluations about the candidate are never readable by the candidate.
  assert (select count(*) from public.interview_evaluations) = 0,
    'T145 FAILED: a candidate can read interview evaluations';
end $$;

-- T146: a candidate cannot schedule, move or cancel their own interview.
do $$
declare v_int uuid := (select v from ids where k = 'int1');
begin
  begin
    perform public.company_set_interview_status(v_int, 'completed', null);
    raise exception 'T146 FAILED: a candidate changed an interview';
  exception when others then
    if sqlerrm like 'T146 FAILED%' then raise; end if;
    assert sqlerrm like '%not a member%', 'T146 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.company_save_evaluation(v_int, 10, 'strong_yes', '{}'::jsonb, null, null, null, true);
    raise exception 'T146 FAILED: a candidate wrote their own evaluation';
  exception when others then
    if sqlerrm like 'T146 FAILED%' then raise; end if;
  end;
end $$;

-- ===== Evaluations and the interviewer boundary =====
-- Acme adds a dedicated interviewer, Eve, with the interviewer role.
reset role;
insert into auth.users (id, email, raw_user_meta_data)
values ('bbbbbbbb-0000-0000-0000-000000000005', 'eve@acme.test',
        '{"account_kind":"work","full_name":"Eve Interviewer"}'::jsonb);

set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select v from ids where k = 'acme');
begin
  perform public.org_invite_member(v_org, 'eve@acme.test', 'interviewer', 'Staff Engineer');
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000005';
do $$
declare v_token text := (select token from public.my_invitations());
begin
  perform public.org_accept_invitation(v_token);
  assert public.org_role_of((select v from ids where k = 'acme')) = 'interviewer', 'T147 interviewer joined';
end $$;

-- T147: an interviewer sees nothing until they are assigned, and never the applicant pipeline.
do $$
declare v_org uuid := (select v from ids where k = 'acme');
begin
  assert (select count(*) from public.company_list_interviews(v_org, null, null, null)) = 0,
    'T147 FAILED: an unassigned interviewer sees the calendar';
  begin
    perform public.company_list_applications(v_org, null, null, null, 50, 0);
    raise exception 'T147 FAILED: an interviewer read the applicant pipeline';
  exception when others then
    if sqlerrm like 'T147 FAILED%' then raise; end if;
    assert sqlerrm like '%does not allow%', 'T147 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.company_search_candidates(v_org, null, null, null, null, null, null, null, 25, 0);
    raise exception 'T147 FAILED: an interviewer searched candidates';
  exception when others then
    if sqlerrm like 'T147 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_funnel(v_org, null, 90);
    raise exception 'T147 FAILED: an interviewer read the analytics funnel';
  exception when others then
    if sqlerrm like 'T147 FAILED%' then raise; end if;
  end;
end $$;

-- T148: an interviewer cannot write an evaluation for an interview they are not on.
do $$
declare v_int uuid := (select v from ids where k = 'int1');
begin
  begin
    perform public.company_save_evaluation(v_int, 8, 'yes', '{}'::jsonb, null, null, null, true);
    raise exception 'T148 FAILED: wrote an evaluation without being assigned';
  exception when others then
    if sqlerrm like 'T148 FAILED%' then raise; end if;
    assert sqlerrm like '%not assigned%', 'T148 wrong error: ' || sqlerrm;
  end;
end $$;

-- Assign Eve to the interview.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_int uuid := (select v from ids where k = 'int1');
begin
  perform public.company_assign_interviewer(v_int, 'bbbbbbbb-0000-0000-0000-000000000005', false);
  assert (select count(*) from public.interview_assignments where interview_id = v_int) = 2, 'T149 two interviewers';
end $$;

-- T149: once assigned, Eve sees exactly that one round and can evaluate it.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000005';
do $$
declare
  v_org uuid := (select v from ids where k = 'acme');
  v_int uuid := (select v from ids where k = 'int1');
  r record;
begin
  assert (select count(*) from public.company_list_interviews(v_org, null, null, null)) = 1,
    'T149 assigned interviewer sees their round';
  select * into r from public.company_list_interviews(v_org, null, null, null);
  assert r.candidate_name = 'Rohit Candidate', 'T149 candidate name for the interviewer';

  -- A submission needs a recommendation.
  begin
    perform public.company_save_evaluation(v_int, 7, null, '{}'::jsonb, null, null, null, true);
    raise exception 'T149 FAILED: submitted with no recommendation';
  exception when others then
    if sqlerrm like 'T149 FAILED%' then raise; end if;
    assert sqlerrm like '%recommendation%', 'T149 wrong error: ' || sqlerrm;
  end;
  -- A draft is fine without one.
  perform public.company_save_evaluation(v_int, 7, null, '{}'::jsonb, 'Solid fundamentals.', null, null, false);
  assert (select submitted_at from public.interview_evaluations
           where interview_id = v_int and evaluator_id = auth.uid()) is null, 'T149 draft not submitted';
  -- Submitting works and the score range is enforced.
  begin
    perform public.company_save_evaluation(v_int, 44, 'yes', '{}'::jsonb, null, null, null, true);
    raise exception 'T149 FAILED: accepted an out-of-range score';
  exception when others then
    if sqlerrm like 'T149 FAILED%' then raise; end if;
  end;
  perform public.company_save_evaluation(
    v_int, 8, 'yes', '{"problem_solving": 8, "communication": 7}'::jsonb,
    'Strong on data structures.', 'Light on system design.', 'Would hire for the platform team.', true);
  assert (select submitted_at from public.interview_evaluations
           where interview_id = v_int and evaluator_id = auth.uid()) is not null, 'T149 submitted';
end $$;

-- T150: an interviewer reads only their OWN evaluation, never a colleague's.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_int uuid := (select v from ids where k = 'int1');
begin
  -- The recruiter writes one too, so there are two on the same round.
  perform public.company_save_evaluation(v_int, 6, 'neutral', '{}'::jsonb, null, 'Unsure on ownership.', null, true);
  assert (select count(*) from public.company_get_evaluations(v_int)) = 2,
    'T150 a recruiter reads every evaluation on the round';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000005';
do $$
declare
  v_int uuid := (select v from ids where k = 'int1');
  r record;
begin
  assert (select count(*) from public.company_get_evaluations(v_int)) = 1,
    'T150 FAILED: an interviewer read a colleague''s evaluation';
  select * into r from public.company_get_evaluations(v_int);
  assert r.is_mine, 'T150 the one row returned is their own';
  assert (select count(*) from public.interview_evaluations) = 1,
    'T150 FAILED: direct table read leaked a colleague''s evaluation';
end $$;

-- ===== Candidate discovery and consent =====
-- T151: nobody is discoverable yet. s2 and s3 have given no consent and have no real results.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
-- Note: earlier test files create their own students, some of whom qualify. These assertions are
-- therefore scoped to THIS file's candidates by name, not to the size of the whole result set.
do $$
declare
  v_org  uuid := (select i.v from ids i where i.k = 'acme');
  v_cand uuid := (select i.v from ids i where i.k = 's2');
begin
  assert not public.test_is_discoverable(v_cand),
    'T151 FAILED: a candidate was discoverable without consent';
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, null, null, null, null, 100, 0)) = 0,
    'T151 FAILED: a candidate without consent appeared in search';
end $$;

-- Give s2 a real assessment result (the platform's notion of a verified candidate).
reset role;
do $$
declare
  v_tpl uuid;
  v_sess uuid;
begin
  select id into v_tpl from public.assessment_templates
   where kind = 'ai_interview'
     and career_track_id = (select id from public.career_tracks where slug = 'software-development-engineer')
   limit 1;
  insert into public.assessment_sessions (student_id, template_id, status, submitted_at)
  values ((select v from ids where k = 's2'), v_tpl, 'scored', now())
  returning id into v_sess;
  insert into public.assessment_results (session_id, student_id, score, provider, is_demo, rubric_version)
  values (v_sess, (select v from ids where k = 's2'), 82, 'anthropic', false, 'v1');
end $$;

-- T152: a real result alone is not enough. Consent is still required.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org  uuid := (select i.v from ids i where i.k = 'acme');
  v_cand uuid := (select i.v from ids i where i.k = 's2');
begin
  assert not public.test_is_discoverable(v_cand),
    'T152 FAILED: a real result without consent made a candidate discoverable';
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, null, null, null, null, 100, 0)) = 0,
    'T152 FAILED: appeared in search without consent';
end $$;

-- s2 turns employer visibility on, using the Candidate Side's own append-only consent table.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  insert into public.employer_visibility_consents (student_id, granted, statement_version)
  values (auth.uid(), true, 'v1');
  assert (public.my_discovery_status() ->> 'discoverable') = 'true', 'T153 now discoverable';
  assert (public.my_discovery_status() ->> 'consent_granted') = 'true', 'T153 consent recorded';
end $$;

-- T153: with consent AND a real result, a verified employer can find them.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select i.v from ids i where i.k = 'acme');
  r record;
begin
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, null, null, null, null, 100, 0)) = 1,
    'T153 the consenting candidate is now discoverable';
  select * into r from public.company_search_candidates(v_org, 'Priya', null, null, null, null, null, null, 100, 0);
  assert r.full_name = 'Priya Candidate', 'T153 name';
  assert r.best_ai_score = 82, 'T153 score';
  assert r.already_applied, 'T153 flagged as already applied';
  assert 'Python' = any (r.skills), 'T153 skills';
  assert r.headline is not null, 'T153 generated headline';
  -- Filters narrow correctly, checked against this candidate only.
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, array['Verilog'], null, null, null, null, 100, 0)) = 0, 'T153 skill filter excludes';
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, array['Python'], null, null, null, null, 100, 0)) = 1, 'T153 skill filter matches';
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, 'Pune', null, null, null, 100, 0)) = 1, 'T153 location matches';
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, 'Chennai', null, null, null, 100, 0)) = 0, 'T153 location excludes';
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, null, 2027, null, null, 100, 0)) = 0, 'T153 graduation-year floor';
  -- A score floor above their result excludes them.
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, null, null, null, 90, 100, 0)) = 0, 'T153 score floor';
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, null, null, null, 80, 100, 0)) = 1, 'T153 score floor passes';
end $$;

-- T154: an UNVERIFIED organization can never search candidates, whatever its role allows.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare v_org uuid := (select i.v from ids i where i.k = 'rival');
begin
  assert public.org_role_of(v_org) = 'owner', 'T154 fixture: owner of an unverified organization';
  begin
    perform public.company_search_candidates(v_org, null, null, null, null, null, null, null, 25, 0);
    raise exception 'T154 FAILED: an unverified organization searched candidates';
  exception when others then
    if sqlerrm like 'T154 FAILED%' then raise; end if;
    assert sqlerrm like '%verified%', 'T154 wrong error: ' || sqlerrm;
  end;
  -- Nor can it read a discoverable candidate's profile.
  begin
    perform public.company_get_candidate(v_org, (select v from ids where k = 's2'));
    raise exception 'T154 FAILED: an unverified organization read a candidate profile';
  exception when others then
    if sqlerrm like 'T154 FAILED%' then raise; end if;
  end;
end $$;

-- T155: withdrawing consent removes the candidate from discovery immediately.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  insert into public.employer_visibility_consents (student_id, granted, statement_version)
  values (auth.uid(), false, 'v1');
  assert (public.my_discovery_status() ->> 'discoverable') = 'false', 'T155 no longer discoverable';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org  uuid := (select i.v from ids i where i.k = 'acme');
  v_cand uuid := (select i.v from ids i where i.k = 's2');
begin
  assert not public.test_is_discoverable(v_cand),
    'T155 FAILED: still discoverable after withdrawing consent';
  assert (select count(*) from public.company_search_candidates(
            v_org, 'Priya', null, null, null, null, null, null, 100, 0)) = 0,
    'T155 FAILED: a candidate stayed in search after withdrawing consent';
  -- They applied to Acme, so Acme keeps access to THAT application. Applying is its own consent.
  assert (select count(*) from public.company_list_applications(v_org, null, null, null, 50, 0)) = 2,
    'T155 applications are unaffected by the discovery setting';
  -- And the shortlist flags them as no longer discoverable rather than hiding them silently.
end $$;

-- Turn consent back on for the remaining tests.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
insert into public.employer_visibility_consents (student_id, granted, statement_version)
values ('aaaaaaaa-0000-0000-0000-000000000002', true, 'v1');

-- ===== Talent pool =====
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';

-- T156: a shortlist can only hold candidates the organization is allowed to see.
do $$
declare
  v_org uuid := (select v from ids where k = 'acme');
  v_pool uuid;
begin
  v_pool := public.company_create_pool(v_org, 'Platform 2026', 'Graduates for the platform team', '#176b88');
  insert into ids (k, v) values ('pool', v_pool);
  perform public.company_add_to_pool(v_pool, (select v from ids where k = 's2'), 'Strong React work.');
  assert (select count(*) from public.company_list_pool_candidates(v_pool)) = 1, 'T156 one member';

  -- A duplicate name is refused.
  begin
    perform public.company_create_pool(v_org, 'platform 2026', null, null);
    raise exception 'T156 FAILED: duplicate shortlist name accepted';
  exception when others then
    if sqlerrm like 'T156 FAILED%' then raise; end if;
  end;
end $$;

-- T157: a candidate who is neither an applicant nor discoverable cannot be saved.
do $$
declare v_pool uuid := (select v from ids where k = 'pool');
begin
  begin
    perform public.company_add_to_pool(v_pool, 'aaaaaaaa-0000-0000-0000-000000000001', null);
    raise exception 'T157 FAILED: saved a candidate who never consented and never applied';
  exception when others then
    if sqlerrm like 'T157 FAILED%' then raise; end if;
    assert sqlerrm like '%not discoverable%', 'T157 wrong error: ' || sqlerrm;
  end;
end $$;

-- T158: another organization cannot read or write Acme's shortlist.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare v_pool uuid := (select v from ids where k = 'pool');
begin
  assert (select count(*) from public.talent_pools where id = v_pool) = 0,
    'T158 FAILED: read another organization''s shortlist';
  assert (select count(*) from public.talent_pool_members) = 0,
    'T158 FAILED: read another organization''s saved candidates';
  begin
    perform public.company_add_to_pool(v_pool, (select v from ids where k = 's2'), null);
    raise exception 'T158 FAILED: wrote to another organization''s shortlist';
  exception when others then
    if sqlerrm like 'T158 FAILED%' then raise; end if;
  end;
end $$;

-- ===== Resume access =====
-- T159: an organization with an application may open the resume, and the read is recorded.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org  uuid := (select i.v from ids i where i.k = 'acme');
  v_cand uuid := (select i.v from ids i where i.k = 's2');
  v_out  jsonb;
begin
  assert public.resume_access_reason(v_org, v_cand) = 'application',
    'T159 access granted on the strength of the application';
  v_out := public.company_request_resume(v_org, v_cand);
  assert (v_out ->> 'bucket') = 'resumes', 'T159 bucket';
  assert (v_out ->> 'path') = 'aaaaaaaa-0000-0000-0000-000000000002/resume.pdf', 'T159 path';
  assert (v_out ->> 'reason') = 'application', 'T159 reason';
end $$;

-- T160: an organization with no application and no shortlist entry gets nothing.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare
  v_org  uuid := (select i.v from ids i where i.k = 'rival');
  v_cand uuid := (select i.v from ids i where i.k = 's2');
begin
  assert public.resume_access_reason(v_org, v_cand) is null,
    'T160 no grounds for access';
  begin
    perform public.company_request_resume(v_org, v_cand);
    raise exception 'T160 FAILED: opened a resume with no grounds';
  exception when others then
    if sqlerrm like 'T160 FAILED%' then raise; end if;
    assert sqlerrm like '%not allowed%', 'T160 wrong error: ' || sqlerrm;
  end;
  -- Nor through the storage policy.
  assert (select count(*) from storage.objects
           where bucket_id = 'resumes') = 0, 'T160 FAILED: resume object visible';
end $$;

-- T161: an interviewer has no grounds either: they evaluate, they do not screen resumes.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000005';
do $$
declare
  v_org  uuid := (select i.v from ids i where i.k = 'acme');
  v_cand uuid := (select i.v from ids i where i.k = 's2');
begin
  assert public.resume_access_reason(v_org, v_cand) is null,
    'T161 FAILED: an interviewer has resume access';
end $$;

-- T162: the candidate can see exactly who opened their resume. This is the transparency record.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$
declare v_out jsonb;
begin
  v_out := public.my_discovery_status();
  assert (v_out ->> 'resume_opened_count')::int = 1, 'T162 one recorded read';
  assert jsonb_array_length(v_out -> 'recent_resume_views') = 1, 'T162 listed';
  assert (v_out -> 'recent_resume_views' -> 0 ->> 'org_name') = 'Acme Robotics', 'T162 who opened it';
  assert (v_out -> 'recent_resume_views' -> 0 ->> 'reason') = 'application', 'T162 on what grounds';
  assert (select count(*) from public.document_access_log) = 1, 'T162 own log rows only';
end $$;

-- T163: one candidate cannot read another candidate's access log.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$ begin
  assert (select count(*) from public.document_access_log) = 0,
    'T163 FAILED: read another candidate''s document access log';
end $$;

-- ===== Messaging =====
-- T164: a company can only open a conversation with a candidate it has grounds to contact.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select v from ids where k = 'acme');
  v_conv uuid;
begin
  begin
    perform public.company_open_conversation(v_org, 'aaaaaaaa-0000-0000-0000-000000000001', null, 'Hello');
    raise exception 'T164 FAILED: messaged a candidate with no grounds';
  exception when others then
    if sqlerrm like 'T164 FAILED%' then raise; end if;
  end;

  v_conv := public.company_open_conversation(v_org, (select v from ids where k = 's2'), null, 'About your application');
  insert into ids (k, v) values ('conv', v_conv);
  perform public.send_message(v_conv, 'Hello Priya, are you free for a call this week?');
  -- Opening it twice returns the same thread.
  assert public.company_open_conversation(v_org, (select v from ids where k = 's2'), null, null) = v_conv,
    'T164 conversations are not duplicated';
end $$;

-- T165: the candidate sees the thread, can reply, and the unread counts work on both sides.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$
declare
  v_conv uuid := (select v from ids where k = 'conv');
  r record;
begin
  select * into r from public.list_conversations(null);
  assert r.conversation_id = v_conv, 'T165 thread visible to the candidate';
  assert r.unread_count = 1, 'T165 one unread message';
  assert r.org_name = 'Hiring team', 'T165 conversation employer identity remains hidden';
  assert r.org_id is null, 'T165 conversation organization id remains hidden';
  assert (select count(*) from public.my_notifications(true, 50) where kind = 'message_received') = 1,
    'T165 notified about the message';
  assert (select org_name from public.my_notifications(true, 50)
           where kind = 'message_received' limit 1) = 'Hiring team',
    'T165 notification does not disclose employer identity';

  perform public.mark_conversation_read(v_conv);
  select * into r from public.list_conversations(null);
  assert r.unread_count = 0, 'T165 marked read';

  perform public.send_message(v_conv, 'Yes, Thursday afternoon works well.');
  assert (select count(*) from public.messages where conversation_id = v_conv) = 2, 'T165 reply sent';
end $$;

-- T166: an unrelated candidate cannot read or write the thread.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$
declare v_conv uuid := (select v from ids where k = 'conv');
begin
  assert (select count(*) from public.conversations where id = v_conv) = 0,
    'T166 FAILED: read another candidate''s conversation';
  assert (select count(*) from public.messages) = 0,
    'T166 FAILED: read another candidate''s messages';
  begin
    perform public.send_message(v_conv, 'intruding');
    raise exception 'T166 FAILED: wrote into another candidate''s conversation';
  exception when others then
    if sqlerrm like 'T166 FAILED%' then raise; end if;
    assert sqlerrm like '%cannot write%', 'T166 wrong error: ' || sqlerrm;
  end;
end $$;

-- T167: a rival organization cannot read the thread either.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$ begin
  assert (select count(*) from public.conversations) = 0,
    'T167 FAILED: read another organization''s conversations';
  assert (select count(*) from public.messages) = 0,
    'T167 FAILED: read another organization''s messages';
  assert (select count(*) from public.list_conversations(null)) = 0, 'T167 nothing as a candidate either';
end $$;

-- T168: an analyst cannot read messages, because the analyst role has no message capability.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000004';
do $$
declare v_org uuid := (select v from ids where k = 'acme');
begin
  begin
    perform public.list_conversations(v_org);
    -- The function allows any member to call it, but the policy returns nothing for an analyst.
    assert (select count(*) from public.list_conversations(v_org)) = 0,
      'T168 FAILED: an analyst read the organization''s conversations';
  exception when others then
    if sqlerrm like 'T168 FAILED%' then raise; end if;
  end;
  assert (select count(*) from public.messages) = 0, 'T168 FAILED: an analyst read messages directly';
end $$;

-- ===== Analytics =====
-- T169: the dashboard and funnel report real counts, and an analyst may read them.
do $$
declare
  v_org uuid := (select i.v from ids i where i.k = 'acme');
  d jsonb;
  f jsonb;
begin
  d := public.company_dashboard(v_org);
  assert (d -> 'organization' ->> 'name') = 'Acme Robotics', 'T169 organization';
  assert (d ->> 'my_role') = 'analyst', 'T169 role reported';
  assert (d -> 'applications' ->> 'total')::int = 2, 'T169 two applications';
  assert (d -> 'jobs' ->> 'published')::int = 1, 'T169 one published vacancy';
  assert (d -> 'jobs' ->> 'draft')::int = 1, 'T169 one draft (the duplicate)';
  assert (d -> 'interviews' ->> 'upcoming')::int = 1, 'T169 one upcoming interview';
  assert (d -> 'team' ->> 'members')::int = 4, 'T169 four team members';

  f := public.company_funnel(v_org, null, 90);
  assert (f -> 'stages' -> 1 ->> 'count')::int = 2, 'T169 two applied';
  -- Both applications passed through review at some point, so the history-based count is 2.
  assert (f -> 'stages' -> 3 ->> 'count')::int = 2, 'T169 two shortlisted';
  assert (f -> 'stages' -> 4 ->> 'count')::int = 1, 'T169 one interviewed';
  assert (f -> 'stages' -> 6 ->> 'count')::int = 0, 'T169 nobody hired yet';
  assert (f -> 'rates' ->> 'application_to_hire') = '0.0', 'T169 hire rate';

  assert (select count(*) from public.company_timeseries(v_org, 7)) = 7, 'T169 seven days of series';
  assert (select count(*) from public.company_job_performance(v_org, 90)) = 2, 'T169 two vacancies reported';
end $$;

-- T170: an analyst still cannot read the organization's audit trail.
do $$
declare v_org uuid := (select v from ids where k = 'acme');
begin
  begin
    perform public.company_audit_log(v_org, 50);
    raise exception 'T170 FAILED: an analyst read the audit trail';
  exception when others then
    if sqlerrm like 'T170 FAILED%' then raise; end if;
    assert sqlerrm like '%does not allow%', 'T170 wrong error: ' || sqlerrm;
  end;
end $$;

-- T171: the owner can, and it is scoped to their own organization only.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare
  v_org uuid := (select i.v from ids i where i.k = 'acme');
  v_rival uuid := (select i.v from ids i where i.k = 'rival');
  v_count int;
begin
  select count(*) into v_count from public.company_audit_log(v_org, 200);
  assert v_count > 0, 'T171 the owner sees their own audit trail';
  assert not exists (
    select 1 from public.company_audit_log(v_org, 200)
     where (details ->> 'org_id') <> v_org::text), 'T171 scoped to one organization';
  begin
    perform public.company_audit_log(v_rival, 50);
    raise exception 'T171 FAILED: read another organization''s audit trail';
  exception when others then
    if sqlerrm like 'T171 FAILED%' then raise; end if;
  end;
end $$;

-- T172: hiring closes the loop, and the funnel picks it up.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select i.v from ids i where i.k = 'acme');
  v_app uuid := (select i.v from ids i where i.k = 'app3');
  f jsonb;
begin
  perform public.company_set_application_status(v_app, 'offer', 'Offer extended.', 'We would like to make you an offer.');
  perform public.company_set_application_status(v_app, 'hired', 'Offer accepted.', 'Welcome to Acme.');
  assert (select status from public.applications where id = v_app) = 'hired', 'T172 hired';

  f := public.company_funnel(v_org, null, 90);
  assert (f -> 'stages' -> 6 ->> 'count')::int = 1, 'T172 one hire in the funnel';
  assert (f -> 'rates' ->> 'offer_to_hire') = '100.0', 'T172 offer to hire rate';

  -- A hired application is terminal.
  begin
    perform public.company_set_application_status(v_app, 'rejected', 'changed our mind', null);
    raise exception 'T172 FAILED: moved a hired application';
  exception when others then
    if sqlerrm like 'T172 FAILED%' then raise; end if;
  end;
end $$;

-- T173: the candidate sees the hire on their own dashboard.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$
declare r record;
begin
  select * into r from public.my_applications();
  assert r.status = 'hired', 'T173 the candidate sees the hire';
  assert r.candidate_message = 'Welcome to Acme.', 'T173 the employer''s message';
  assert r.interview_count = 1, 'T173 interview count';
end $$;

-- T174: the administrator sees platform-wide company figures, and nobody else can.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$
declare v_out jsonb;
begin
  v_out := public.admin_company_overview();
  assert (v_out -> 'organizations' ->> 'total')::int = 2, 'T174 two organizations';
  assert (v_out -> 'organizations' ->> 'verified')::int = 1, 'T174 one verified';
  assert (v_out -> 'applications' ->> 'hired')::int = 1, 'T174 one hire';
  assert (v_out ->> 'interviews')::int = 1, 'T174 one interview';
  assert (select count(*) from public.admin_list_organizations(null)) = 2, 'T174 organization list';
  assert (select job_count from public.admin_list_organizations(null)
           where slug = 'acme-robotics') = 2, 'T174 real vacancy count';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$ begin
  begin
    perform public.admin_company_overview();
    raise exception 'T174 FAILED: a company owner read the platform overview';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T174 FAILED%' then raise; end if;
  end;
end $$;

reset role;
\echo 'ALL INTERVIEW, DISCOVERY AND ANALYTICS TESTS PASSED'
