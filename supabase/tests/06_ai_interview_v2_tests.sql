-- Executable tests for migration 0006: adaptive AI interview, transcript, consent, expiry, analysis.
\set ON_ERROR_STOP on
\set e '''66666666-6666-6666-6666-666666666666'''
\set g '''77777777-7777-7777-7777-777777777777'''
\set adm '''99999999-9999-9999-9999-999999999999'''

-- Known settings. Student E passed the online assessment in test 05; student G scored 0 there.
update public.platform_settings set value = '70'::jsonb where key = 'ai_eligibility_threshold';
update public.platform_settings set value = '0'::jsonb  where key = 'assessment_cooldown_days';
update public.platform_settings set value = '30'::jsonb where key = 'ai_interview_minutes';
update public.platform_settings set value = '60'::jsonb where key = 'oa_pass_mark';

create temp table t_ctx (k text primary key, v text);
grant all on t_ctx to authenticated, service_role;

create or replace function pg_temp.sdk_ai() returns uuid language sql as
  $$ select id from public.assessment_templates where kind = 'ai_interview'
       and career_track_id = (select id from public.career_tracks where slug = 'software-development-engineer') $$;

-- ===== T55: the old fixed-question interview functions are gone =====
do $$ begin
  assert to_regprocedure('public.save_answer(uuid,uuid,integer,text)') is null, 'T55 save_answer still exists';
  assert to_regprocedure('public.submit_assessment(uuid)') is null, 'T55 submit_assessment still exists';
end $$;

-- ===== T56: consent is required, recorded, and a locked student cannot start =====
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare s1 uuid; s2 uuid; exp timestamptz; begin
  begin perform public.start_assessment(pg_temp.sdk_ai()); raise exception 'T56 FAILED: started without consent';
  exception when sqlstate 'GZ001' then assert sqlerrm like 'Please confirm that you have read the notice%', 'T56 message ' || sqlerrm; end;
  begin perform public.start_assessment(pg_temp.sdk_ai(), false); raise exception 'T56 FAILED: started with consent=false';
  exception when sqlstate 'GZ001' then null; end;
  assert (select count(*) from public.assessment_sessions where student_id = auth.uid()
            and template_id = pg_temp.sdk_ai()) = 0, 'T56 a refused start must not create a session';

  s1 := public.start_assessment(pg_temp.sdk_ai(), true);
  s2 := public.start_assessment(pg_temp.sdk_ai());          -- resuming needs no second consent
  assert s1 = s2, 'T56 resume returns the same session';
  insert into t_ctx values ('e1', s1::text);
  select expires_at into exp from public.assessment_sessions where id = s1;
  assert exp - (select started_at from public.assessment_sessions where id = s1) = interval '30 minutes', 'T56 thirty-minute window';
  assert (select count(*) from public.assessment_consents where student_id = auth.uid() and session_id = s1 and kind = 'ai_interview_data') = 1, 'T56 consent recorded once';
end $$;
set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
do $$ begin
  begin perform public.start_assessment(pg_temp.sdk_ai(), true); raise exception 'T56 FAILED: locked student started the interview';
  exception when sqlstate 'GZ001' then assert sqlerrm like 'Pass the online assessment first%', 'T56 locked message ' || sqlerrm; end;
  assert (select count(*) from public.assessment_consents where student_id = auth.uid()) = 0, 'T56 no consent row for a refused start';
end $$;
reset role;

-- ===== T57: students cannot write turns, call service functions, or read hidden tables =====
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'e1'); begin
  begin perform public.append_turn(sid, 1, 'interviewer', 'intro', null, 'Hello?', 'ai'); raise exception 'T57 FAILED: student appended a turn';
  exception when insufficient_privilege then null; end;
  begin insert into public.ai_interview_turns (session_id, turn_no, role, content, source) values (sid, 1, 'interviewer', 'x', 'ai'); raise exception 'T57 FAILED: direct insert';
  exception when insufficient_privilege then null; end;
  begin perform public.finish_interview(sid); raise exception 'T57 FAILED: student closed an interview';
  exception when insufficient_privilege then null; end;
  begin perform * from public.ai_interview_context; raise exception 'T57 FAILED: context readable';
  exception when insufficient_privilege then null; end;
  begin insert into public.assessment_consents (student_id, kind) values (auth.uid(), 'ai_interview_data'); raise exception 'T57 FAILED: forged consent';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ===== T58: turn rules (service role only) =====
set role service_role;
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'e1'); begin
  assert public.append_turn(sid, 1, 'interviewer', 'intro', null, 'Welcome. Please introduce yourself.', 'ai') = true, 'T58 first turn';
  assert public.append_turn(sid, 1, 'interviewer', 'intro', null, 'A duplicate.', 'ai') = false, 'T58 duplicate turn is ignored, not an error';
  begin perform public.append_turn(sid, 4, 'candidate', null, null, 'Skipping ahead.', 'student'); raise exception 'T58 FAILED: out-of-order turn';
  exception when invalid_parameter_value then null; end;
  begin perform public.append_turn(sid, 2, 'interviewer', null, null, 'Wrong role for an even turn.', 'ai'); raise exception 'T58 FAILED: role/turn mismatch';
  exception when check_violation then null; end;
  begin perform public.append_turn(sid, 2, 'candidate', null, null, repeat('x', 3001), 'student'); raise exception 'T58 FAILED: oversized answer';
  exception when check_violation then null; end;
  begin perform public.append_turn(sid, 2, 'candidate', null, null, '', 'student'); raise exception 'T58 FAILED: empty answer';
  exception when check_violation then null; end;
  begin perform public.append_turn(sid, 2, 'candidate', null, null, 'Hi', 'robot'); raise exception 'T58 FAILED: unknown source';
  exception when check_violation then null; end;
  assert public.append_turn(sid, 2, 'candidate', null, null, 'I am Asha, a final-year student who enjoys building APIs.', 'student') = true, 'T58 candidate turn';
  assert public.append_turn(sid, 3, 'interviewer', 'background', 'APIs', 'Tell me about an API you built.', 'ai') = true, 'T58 third turn';
  assert (select count(*) from public.ai_interview_turns where session_id = sid) = 3, 'T58 three turns saved';
end $$;
reset role;

-- ===== T59: the student reads their own transcript; nobody else can =====
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'e1'); g jsonb; begin
  g := public.get_ai_interview(sid);
  assert g->>'status' = 'in_progress', 'T59 status';
  assert jsonb_array_length(g->'turns') = 3, 'T59 three turns';
  assert g->'turns'->0->>'role' = 'interviewer' and g->'turns'->1->>'role' = 'candidate', 'T59 order';
  assert g->'result' is null or jsonb_typeof(g->'result') = 'null', 'T59 no result yet';
  assert g::text !~ '"source"|"skill"|context', 'T59 payload leaks internals';
  assert (select count(*) from public.ai_interview_turns where session_id = sid) = 3, 'T59 direct read of own turns allowed';
end $$;
set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'e1'); begin
  assert (select count(*) from public.ai_interview_turns where session_id = sid) = 0, 'T59 other student reads transcript';
  begin perform public.get_ai_interview(sid); raise exception 'T59 FAILED: read another interview';
  exception when sqlstate 'GZ001' then null; end;
end $$;
reset role;

-- ===== T60: the server closes expired interviews and refuses late turns =====
update public.assessment_sessions set started_at = now() - interval '40 minutes', expires_at = now() - interval '10 minutes'
 where id = (select v::uuid from t_ctx where k = 'e1');
set role service_role;
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'e1'); begin
  begin perform public.append_turn(sid, 4, 'candidate', null, null, 'Late answer.', 'student'); raise exception 'T60 FAILED: late turn accepted';
  exception when invalid_parameter_value then assert sqlerrm = 'interview is not open', 'T60 message ' || sqlerrm; end;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'e1'); g jsonb; begin
  g := public.get_ai_interview(sid);     -- viewing an expired interview closes it
  assert g->>'status' = 'submitted', 'T60 expired interview must be closed, got ' || (g->>'status');
  assert (select submitted_at from public.assessment_sessions where id = sid) <= (select expires_at from public.assessment_sessions where id = sid), 'T60 submission time capped at the deadline';
  -- a closed-but-unscored interview blocks a new one until it is scored
  begin perform public.start_assessment(pg_temp.sdk_ai(), true); raise exception 'T60 FAILED: new interview while one awaits scoring';
  exception when sqlstate 'GZ001' then assert sqlerrm like 'Your last attempt is still being processed%', 'T60 message ' || sqlerrm; end;
end $$;
reset role;

-- ===== T61: scoring claims and the analysis report =====
set role service_role;
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'e1'); begin
  assert public.begin_scoring(sid) = true, 'T61 claim';
  begin perform public.record_ai_result(sid, 85, '{}'::jsonb, 'x', 'v1', 'anthropic', false, '"not an object"'::jsonb); raise exception 'T61 FAILED: non-object analysis';
  exception when invalid_parameter_value then null; end;
  perform public.record_ai_result(sid, 85, '{"communication":90}'::jsonb, 'You communicated clearly.', 'v1', 'anthropic', false,
    '{"skills":[{"skill":"APIs","score":80,"evidence":"Explained REST verbs."}],"strengths":["Clear"],"improvements":["More examples"],"summary":"Good."}'::jsonb);
  begin perform public.record_ai_result(sid, 10, '{}'::jsonb, 'dup', 'v1', 'anthropic', false); raise exception 'T61 FAILED: duplicate result';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare sid uuid := (select v::uuid from t_ctx where k = 'e1'); g jsonb; begin
  g := public.get_ai_interview(sid);
  assert g->>'status' = 'scored', 'T61 status scored';
  assert (g->'result'->>'score')::numeric = 85 and (g->'result'->>'is_demo')::boolean = false, 'T61 result';
  assert g->'result'->'analysis'->'skills'->0->>'skill' = 'APIs', 'T61 analysis stored';
  assert (g->'result'->'dimension_scores'->>'communication')::int = 90, 'T61 dimension scores returned';
  assert public.get_my_eligibility()->>'state' = 'eligible', 'T61 85 >= 70 is eligible';
end $$;
reset role;

-- ===== T62: a simulated result never counts; cooldown applies after a scored interview =====
update public.platform_settings set value = '7'::jsonb where key = 'assessment_cooldown_days';
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ begin
  begin perform public.start_assessment(pg_temp.sdk_ai(), true); raise exception 'T62 FAILED: retake inside cooldown';
  exception when sqlstate 'GZ001' then assert sqlerrm like 'You can retake this on %', 'T62 message ' || sqlerrm; end;
end $$;
reset role;
update public.platform_settings set value = '0'::jsonb where key = 'assessment_cooldown_days';

-- Student G's first scored interview is simulated: raise G's OA standing legitimately is not needed, so insert fixtures as superuser.
-- (G scored 0 on the OA, so G cannot start. Use E for a second, simulated attempt and check eligibility stays with the real score.)
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare s2 uuid; begin s2 := public.start_assessment(pg_temp.sdk_ai(), true); insert into t_ctx values ('e2', s2::text); end $$;
reset role;
set role service_role;
do $$ declare s2 uuid := (select v::uuid from t_ctx where k = 'e2'); begin
  perform public.append_turn(s2, 1, 'interviewer', 'intro', null, 'Welcome.', 'demo');
  perform public.append_turn(s2, 2, 'candidate', null, null, 'Hello.', 'student');
  assert public.finish_interview(s2) = true, 'T62 closes';
  assert public.finish_interview(s2) = false, 'T62 closing twice is a no-op';
  begin perform public.append_turn(s2, 3, 'interviewer', 'background', null, 'More?', 'demo'); raise exception 'T62 FAILED: turn after finish';
  exception when invalid_parameter_value then null; end;
  perform public.begin_scoring(s2);
  perform public.record_ai_result(s2, 95, '{}'::jsonb, 'SIMULATED', 'v1', 'demo', false);
end $$;
reset role;
do $$ declare s2 uuid := (select v::uuid from t_ctx where k = 'e2'); begin
  assert (select is_demo from public.assessment_results where session_id = s2) = true, 'T62 demo provider is always stored as simulated';
end $$;
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ begin
  assert (public.get_my_eligibility()->>'best_ai_score')::numeric = 85, 'T62 best real score unchanged by a simulated 95';
end $$;
reset role;

-- ===== T63: the interview time limit is an administrator setting with validation =====
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ declare v text; begin
  foreach v in array array['9', '91', '30.5'] loop
    begin perform public.admin_set_setting('ai_interview_minutes', v::jsonb); raise exception 'T63 FAILED: % accepted', v;
    exception when invalid_parameter_value then null; end;
  end loop;
  perform public.admin_set_setting('ai_interview_minutes', '45'::jsonb);
end $$;
reset role;
-- an abandoned interview that has expired is closed when the student opens their assessments list
update public.platform_settings set value = '30'::jsonb where key = 'ai_interview_minutes';
update public.platform_settings set value = '0'::jsonb where key = 'assessment_cooldown_days';
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare s3 uuid; begin s3 := public.start_assessment(pg_temp.sdk_ai(), true); insert into t_ctx values ('e3', s3::text); end $$;
reset role;
update public.assessment_sessions set started_at = now() - interval '50 minutes', expires_at = now() - interval '20 minutes'
 where id = (select v::uuid from t_ctx where k = 'e3');
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare r record; begin
  perform * from public.list_my_assessments();
  assert (select status from public.assessment_sessions where id = (select v::uuid from t_ctx where k = 'e3')) = 'submitted', 'T63 abandoned interview closed';
  select * into r from public.list_my_assessments() where kind = 'ai_interview';
  assert r.duration_minutes = 30 and r.question_count = 0, 'T63 list reports the time limit, not a question count';
end $$;
reset role;

\echo 'ALL AI INTERVIEW V2 TESTS PASSED'
