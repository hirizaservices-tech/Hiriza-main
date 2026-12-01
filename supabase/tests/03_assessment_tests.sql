-- Executable tests for migration 0003 (assessments). Runs after 01 and 02, reusing their users.
\set ON_ERROR_STOP on

-- Fixtures (superuser): students A and C get the AI/ML track. Student B stays suspended from test 01.
insert into auth.users (id, email) values ('44444444-4444-4444-4444-444444444444', 'c@test.dev');
insert into public.student_profiles (user_id) values ('44444444-4444-4444-4444-444444444444');
update public.student_profiles set career_track_id = (select id from public.career_tracks where slug = 'ai-ml-engineer')
 where user_id in ('11111111-1111-1111-1111-111111111111', '44444444-4444-4444-4444-444444444444');
-- Known settings for this test: threshold 70, OA pass mark 60, cooldown 7 days.
update public.platform_settings set value = '70'::jsonb where key = 'ai_eligibility_threshold';
update public.platform_settings set value = '60'::jsonb where key = 'oa_pass_mark';
-- The starter questions arrive as drafts. In production an administrator approves them; the test does it directly.
update public.question_bank set status = 'approved';

-- T20: seed content exists: 10 templates, 15 interview questions, and a 120-question starter bank (24 per track: 6 easy, 10 medium, 8 hard).
do $$ begin
  assert (select count(*) from public.assessment_templates) = 10, 'T20 templates';
  assert (select count(*) from public.assessment_questions where options is not null) = 25, 'T20 mcq';
  assert (select count(*) from public.assessment_questions where options is null) = 15, 'T20 open';
  assert (select count(*) from public.assessment_answer_keys) = 25, 'T20 keys';
  assert (select count(*) from public.question_bank) = 120, 'T20 bank';
  assert (select count(*) from public.question_bank where career_track_id = (select id from public.career_tracks where slug = 'vlsi-engineer') and difficulty = 'medium') = 10, 'T20 medium per track';
end $$;

-- ===== Student A, before starting anything =====
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

-- T21: answer keys are unreadable; questions are hidden until the student has an attempt.
do $$ begin
  begin perform * from public.assessment_answer_keys; raise exception 'T21 FAILED: keys readable';
  exception when insufficient_privilege then null; end;
  assert (select count(*) from public.assessment_questions) = 0, 'T21 questions visible before start';
  begin perform * from public.question_bank; raise exception 'T21 FAILED: bank readable';
  exception when insufficient_privilege then null; end;
  begin perform * from public.oa_session_questions; raise exception 'T21 FAILED: attempt questions readable';
  exception when insufficient_privilege then null; end;
end $$;

-- T22: the list shows the student's own track only, with the AI interview locked behind the online assessment.
do $$ declare r record; n int := 0; begin
  for r in select * from public.list_my_assessments() loop
    n := n + 1;
    if r.kind = 'oa' then assert r.blocked_reason is null, 'T22 OA should be startable'; assert r.question_count = 20 and r.duration_minutes = 20, 'T22 OA 20 questions in 20 minutes'; end if;
    if r.kind = 'ai_interview' then assert r.blocked_reason like 'Pass the online assessment first%', 'T22 AI gate: ' || coalesce(r.blocked_reason, 'null'); end if;
  end loop;
  assert n = 2, 'T22 expected 2 rows, got ' || n;
end $$;

-- T23: starting the AI interview before the online assessment is refused.
do $$ declare ai uuid; begin
  select id into ai from public.assessment_templates where kind = 'ai_interview'
    and career_track_id = (select career_track_id from public.student_profiles where user_id = auth.uid());
  begin perform public.start_assessment(ai); raise exception 'T23 FAILED: AI interview started without OA';
  exception when sqlstate 'GZ001' then null; end;
end $$;

-- T24: a student cannot start an assessment from another track.
do $$ declare other uuid; begin
  select id into other from public.assessment_templates where kind = 'oa'
    and career_track_id <> (select career_track_id from public.student_profiles where user_id = auth.uid()) limit 1;
  begin perform public.start_assessment(other); raise exception 'T24 FAILED: started other track';
  exception when sqlstate 'GZ001' then null; end;
end $$;

-- T25: start the OA. Starting again resumes the same attempt. The browser gets 20 shuffled questions and no keys.
create temp table t_ctx (k text primary key, v text);
grant all on t_ctx to authenticated, service_role;
do $$ declare oa uuid; s1 uuid; s2 uuid; a jsonb; begin
  select id into oa from public.assessment_templates where kind = 'oa'
    and career_track_id = (select career_track_id from public.student_profiles where user_id = auth.uid());
  s1 := public.start_assessment(oa);
  s2 := public.start_assessment(oa);
  assert s1 = s2, 'T25 resume returns the same session';
  insert into t_ctx values ('oa_session', s1::text);
  a := public.get_oa_attempt(s1);
  assert a->>'status' = 'in_progress', 'T25 status';
  assert jsonb_array_length(a->'questions') = 20, 'T25 twenty questions';
  assert (select bool_and(jsonb_array_length(q->'options') = 4) from jsonb_array_elements(a->'questions') q), 'T25 four options each';
  assert a::text !~* '(correct|difficulty|explanation)', 'T25 payload leaks keys or difficulty';
  assert (a->>'expires_at')::timestamptz - (a->>'started_at')::timestamptz = interval '20 minutes', 'T25 twenty-minute window';
end $$;

-- T26: validation and refusals.
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'oa_session'); begin
  begin perform public.save_oa_answer(sid, 1, 9); raise exception 'T26 FAILED: out-of-range option';
  exception when sqlstate 'GZ001' then null; end;
  begin perform public.save_oa_answer(sid, 99, 0); raise exception 'T26 FAILED: unknown position';
  exception when sqlstate 'GZ001' then null; end;
  begin insert into public.assessment_results (session_id, student_id, score, rubric_version, provider)
        values (sid, auth.uid(), 100, 'v1', 'auto-graded'); raise exception 'T26 FAILED: wrote own result';
  exception when insufficient_privilege then null; end;
  begin update public.assessment_sessions set status = 'scored'; raise exception 'T26 FAILED: edited own session';
  exception when insufficient_privilege then null; end;
end $$;

-- Helper (runs as superuser): answer every question of an attempt correctly or wrongly, as the given student.
reset role;
create or replace function pg_temp.answer_oa(p_student uuid, p_session uuid, p_mode text) returns void language plpgsql as $$
declare q record; d int;
begin
  perform set_config('request.jwt.claim.sub', p_student::text, false);
  for q in select sq.position, sq.option_order, b.correct_option
             from public.oa_session_questions sq join public.question_bank b on b.id = sq.question_id
            where sq.session_id = p_session loop
    d := array_position(q.option_order, q.correct_option) - 1;   -- where the correct option is displayed
    if p_mode = 'wrong' then d := (d + 1) % 4; end if;
    perform public.save_oa_answer(p_session, q.position, d);
  end loop;
end $$;
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'oa_session'); begin
  perform pg_temp.answer_oa('11111111-1111-1111-1111-111111111111', sid, 'correct');
end $$;
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

-- T27: submitting grades from the hidden keys with a full analysis; no edits afterwards; submitting twice is harmless.
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'oa_session'); an jsonb; g jsonb; begin
  perform public.submit_oa(sid);
  assert (select status from public.assessment_sessions where id = sid) = 'scored', 'T27 status';
  assert (select score from public.assessment_results where session_id = sid) = 100, 'T27 score';
  assert (select provider from public.assessment_results where session_id = sid) = 'auto-graded', 'T27 provider';
  select analysis into an from public.assessment_results where session_id = sid;
  assert (an->>'correct')::int = 20 and (an->>'wrong')::int = 0 and (an->>'skipped')::int = 0, 'T27 counts';
  assert (an->>'passed')::boolean = true, 'T27 passed';
  assert (an->'by_difficulty'->'easy'->>'total')::int = 4 and (an->'by_difficulty'->'medium'->>'total')::int = 10
     and (an->'by_difficulty'->'hard'->>'total')::int = 6, 'T27 20/50/30 mix';
  assert jsonb_array_length(an->'by_topic') >= 3, 'T27 topic analysis';
  begin perform public.save_oa_answer(sid, 1, 0); raise exception 'T27 FAILED: edited answer after submit';
  exception when sqlstate 'GZ001' then null; end;
  perform public.submit_oa(sid);   -- second submit must not error or create a second result
  assert (select count(*) from public.assessment_results where session_id = sid) = 1, 'T27 one result';
  g := public.get_oa_attempt(sid);
  assert g->>'status' = 'scored' and (g->'result'->>'score')::numeric = 100 and g->'questions' is null, 'T27 result view hides questions';
end $$;

-- T28: cooldown blocks an immediate retake and names a date.
do $$ declare oa uuid; begin
  select id into oa from public.assessment_templates where kind = 'oa'
    and career_track_id = (select career_track_id from public.student_profiles where user_id = auth.uid());
  begin perform public.start_assessment(oa); raise exception 'T28 FAILED: retake inside cooldown';
  exception when sqlstate 'GZ001' then
    assert sqlerrm like 'You can retake this on %', 'T28 message: ' || sqlerrm;
  end;
end $$;

-- T29: the AI interview is now unlocked. Complete and submit it; it waits for the scoring function.
create or replace function pg_temp.run_ai_attempt(p_student uuid, p_texts boolean default true) returns uuid language plpgsql as $$
declare ai uuid; sid uuid;
begin
  perform set_config('request.jwt.claim.sub', p_student::text, false);
  select id into ai from public.assessment_templates where kind = 'ai_interview'
    and career_track_id = (select career_track_id from public.student_profiles where user_id = p_student);
  sid := public.start_assessment(ai, true);
  perform public.finish_interview(sid);   -- what the interview function does once the plan is complete
  return sid;
end $$;
reset role;
do $$ declare sid uuid; begin
  sid := pg_temp.run_ai_attempt('11111111-1111-1111-1111-111111111111');
  insert into t_ctx values ('ai_session', sid::text);
  assert (select status from public.assessment_sessions where id = sid) = 'submitted', 'T29 status submitted';
  assert (select count(*) from public.assessment_results where session_id = sid) = 0, 'T29 no result before scoring';
end $$;

-- T30: students cannot claim scoring or record an AI score. The service role can, exactly once.
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'ai_session'); begin
  begin perform public.begin_scoring(sid); raise exception 'T30 FAILED: student claimed scoring';
  exception when insufficient_privilege then null; end;
  begin perform public.record_ai_result(sid, 100, '{}'::jsonb, 'x', 'v1', 'anthropic', false);
    raise exception 'T30 FAILED: student recorded a score';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
set role service_role;
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'ai_session'); begin
  assert public.begin_scoring(sid) = true, 'T30 first claim wins';
  assert public.begin_scoring(sid) = false, 'T30 second claim loses';
  begin perform public.record_ai_result(sid, 150, '{}'::jsonb, 'x', 'v1', 'anthropic', false);
    raise exception 'T30 FAILED: out-of-range score accepted';
  exception when invalid_parameter_value then null; end;
  -- a simulated result: even if the caller claims it is real, 'demo' is stored as simulated
  perform public.record_ai_result(sid, 90, '{"communication":90}'::jsonb, 'SIMULATED', 'v1', 'demo', false);
  begin perform public.record_ai_result(sid, 10, '{}'::jsonb, 'dup', 'v1', 'anthropic', false);
    raise exception 'T30 FAILED: duplicate result accepted';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'ai_session'); begin
  assert (select is_demo from public.assessment_results where session_id = sid) = true, 'T30 demo flagged';
  assert (select count(*) from public.assessment_results where session_id = sid) = 1, 'T30 one result';
end $$;

-- T31: a simulated 90 does NOT make a student eligible.
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ declare e jsonb; begin
  e := public.get_my_eligibility();
  assert e->>'state' = 'pending', 'T31 demo score must not count, got ' || (e->>'state');
  assert (e->>'only_simulated_results')::boolean = true, 'T31 flag';
end $$;
reset role;

-- T32: a real score above the threshold makes the student eligible; below it, not yet. Threshold is applied server-side.
-- (cooldown set to 0 only for the test so a second attempt can start)
update public.platform_settings set value = '0'::jsonb where key = 'assessment_cooldown_days';
do $$ declare sid uuid; begin
  sid := pg_temp.run_ai_attempt('11111111-1111-1111-1111-111111111111');
  set local role service_role;
  perform public.begin_scoring(sid);
  perform public.record_ai_result(sid, 80, '{}'::jsonb, 'real', 'v1', 'anthropic', false);
  reset role;
  insert into t_ctx values ('ai_real', sid::text);
end $$;
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ declare e jsonb; begin
  e := public.get_my_eligibility();
  assert e->>'state' = 'eligible', 'T32 80 >= 70 should be eligible, got ' || (e->>'state');
end $$;
reset role;

-- Student C: answers every OA question wrongly, which with negative marking scores zero.
do $$ declare oa uuid; sid uuid; begin
  perform set_config('request.jwt.claim.sub', '44444444-4444-4444-4444-444444444444', false);
  select id into oa from public.assessment_templates where kind = 'oa'
    and career_track_id = (select career_track_id from public.student_profiles where user_id = '44444444-4444-4444-4444-444444444444');
  sid := public.start_assessment(oa);
  perform pg_temp.answer_oa('44444444-4444-4444-4444-444444444444', sid, 'wrong');
  perform public.submit_oa(sid);
end $$;
do $$ declare sc numeric; begin
  select score into sc from public.assessment_results where student_id = '44444444-4444-4444-4444-444444444444';
  assert sc = 0, 'T32 all-wrong answers must score 0 under negative marking, got ' || sc;
end $$;

-- T33: C failed the OA (below the pass mark), so the AI interview stays locked.
set role authenticated;
set request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
do $$ declare ai uuid; begin
  select id into ai from public.assessment_templates where kind = 'ai_interview'
    and career_track_id = (select career_track_id from public.student_profiles where user_id = auth.uid());
  begin perform public.start_assessment(ai); raise exception 'T33 FAILED: AI interview opened below pass mark';
  exception when sqlstate 'GZ001' then null; end;
  assert public.get_my_eligibility()->>'state' = 'pending', 'T33 pending';
end $$;
reset role;

-- T34: another student's attempt is invisible and unwritable.
set role authenticated;
set request.jwt.claim.sub = '44444444-4444-4444-4444-444444444444';
do $$ declare other uuid := (select v::uuid from t_ctx where k = 'ai_session'); begin
  assert (select count(*) from public.assessment_sessions where id = other) = 0, 'T34 sees other session';
  assert (select count(*) from public.assessment_results where session_id = other) = 0, 'T34 sees other result';
  assert (select count(*) from public.assessment_answers where session_id = other) = 0, 'T34 sees other answers';
  assert (select count(*) from public.ai_interview_turns where session_id = other) = 0, 'T34 sees other transcript';
  begin perform public.append_turn(other, 1, 'interviewer', 'intro', null, 'hijack', 'ai');
    raise exception 'T34 FAILED: wrote into another student attempt';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- T35: raising the threshold above A's best real score flips A to not_yet. New settings validate.
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
select public.admin_set_setting('ai_eligibility_threshold', '85'::jsonb);
select public.admin_set_setting('assessment_cooldown_days', '7'::jsonb);
select public.admin_set_setting('oa_pass_mark', '55'::jsonb);
do $$ begin
  begin perform public.admin_set_setting('assessment_cooldown_days', '7.5'::jsonb); raise exception 'T35 FAILED: fractional days';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_set_setting('assessment_cooldown_days', '61'::jsonb); raise exception 'T35 FAILED: 61 days';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_set_setting('oa_pass_mark', '-5'::jsonb); raise exception 'T35 FAILED: negative pass mark';
  exception when invalid_parameter_value then null; end;
end $$;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ declare e jsonb; begin
  e := public.get_my_eligibility();
  assert e->>'state' = 'not_yet', 'T35 80 < 85 should be not_yet, got ' || (e->>'state');
  begin perform public.admin_set_setting('oa_pass_mark', '10'::jsonb); raise exception 'T35 FAILED: student changed setting';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

\echo 'ALL ASSESSMENT TESTS PASSED'
