-- Executable tests for migration 0007: camera consent, camera-required setting, integrity events, admin flag counts.
\set ON_ERROR_STOP on
\set e '''66666666-6666-6666-6666-666666666666'''

update public.platform_settings set value = '0'::jsonb where key = 'assessment_cooldown_days';
update public.platform_settings set value = '0'::jsonb where key = 'ai_interview_camera_required';

create temp table t_ctx (k text primary key, v text);
grant all on t_ctx to authenticated, service_role;
create or replace function pg_temp.sdk_ai() returns uuid language sql as
  $$ select id from public.assessment_templates where kind = 'ai_interview'
       and career_track_id = (select id from public.career_tracks where slug = 'software-development-engineer') $$;

-- Fixture: score the interview left over from test 06 so student E can start a new one.
do $$ declare old uuid; begin
  select id into old from public.assessment_sessions
   where student_id = '66666666-6666-6666-6666-666666666666' and status = 'submitted' limit 1;
  assert old is not null, 'T64 fixture: expected a closed interview awaiting scoring';
  insert into t_ctx values ('old', old::text);
end $$;
set role service_role;
do $$ declare old uuid := (select v::uuid from t_ctx where k = 'old'); begin
  perform public.begin_scoring(old);
  perform public.record_ai_result(old, 60, '{}'::jsonb, 'fixture', 'v1', 'anthropic', false);
end $$;
reset role;

-- ===== T64: camera consent is recorded separately and only when given =====
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare s uuid; begin
  s := public.start_assessment(pg_temp.sdk_ai(), true, true);
  insert into t_ctx values ('s1', s::text);
  assert (select count(*) from public.assessment_consents where session_id = s and kind = 'ai_interview_data') = 1, 'T64 data consent';
  assert (select count(*) from public.assessment_consents where session_id = s and kind = 'ai_interview_camera') = 1, 'T64 camera consent';
  assert (public.get_ai_interview(s)->>'camera_consent')::boolean = true, 'T64 camera consent reported';
end $$;
reset role;

-- ===== T65: integrity events are validated, scoped to the student's own open interview, and capped =====
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare s uuid := (select v::uuid from t_ctx where k = 's1'); g jsonb; begin
  perform public.record_integrity_event(s, 'tab_hidden', 5000, null);
  perform public.record_integrity_event(s, 'tab_hidden', 2500, null);
  perform public.record_integrity_event(s, 'paste', null, 420);
  perform public.record_integrity_event(s, 'face_missing', 8000, null);
  perform public.record_integrity_event(s, 'multiple_faces', 4000, 2);
  perform public.record_integrity_event(s, 'camera_lost', null, null);
  perform public.record_integrity_event(s, 'window_blur', 1200, null);
  g := public.get_ai_interview(s);
  assert (g->'integrity'->>'tab_hidden')::int = 2 and (g->'integrity'->>'paste')::int = 1 and (g->'integrity'->>'camera_lost')::int = 1, 'T65 counts per kind';
  assert (select count(*) from public.ai_interview_integrity_events where session_id = s) = 7, 'T65 student reads own notes';

  begin perform public.record_integrity_event(s, 'screenshot', null, null); raise exception 'T65 FAILED: unknown kind';
  exception when sqlstate 'GZ001' then null; end;
  begin perform public.record_integrity_event(s, 'tab_hidden', 3600001, null); raise exception 'T65 FAILED: huge duration';
  exception when sqlstate 'GZ001' then null; end;
  begin perform public.record_integrity_event(s, 'tab_hidden', -1, null); raise exception 'T65 FAILED: negative duration';
  exception when sqlstate 'GZ001' then null; end;
  begin perform public.record_integrity_event(s, 'paste', null, -5); raise exception 'T65 FAILED: negative detail';
  exception when sqlstate 'GZ001' then null; end;
  begin insert into public.ai_interview_integrity_events (session_id, kind) values (s, 'paste'); raise exception 'T65 FAILED: direct insert';
  exception when insufficient_privilege then null; end;
  begin delete from public.ai_interview_integrity_events; raise exception 'T65 FAILED: deleted notes';
  exception when insufficient_privilege then null; end;
end $$;
-- another student can neither write to nor read it
set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
do $$ declare s uuid := (select v::uuid from t_ctx where k = 's1'); begin
  begin perform public.record_integrity_event(s, 'tab_hidden', 100, null); raise exception 'T65 FAILED: wrote to another interview';
  exception when sqlstate 'GZ001' then null; end;
  assert (select count(*) from public.ai_interview_integrity_events where session_id = s) = 0, 'T65 other student reads notes';
end $$;
-- a runaway browser cannot flood the log
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare s uuid := (select v::uuid from t_ctx where k = 's1'); i int; begin
  for i in 1..320 loop perform public.record_integrity_event(s, 'window_blur', 10, null); end loop;
  assert (select count(*) from public.ai_interview_integrity_events where session_id = s) = 300, 'T65 capped at 300';
end $$;
reset role;

-- ===== T66: events after the interview closes are ignored; flags appear for admins without identity =====
set role service_role;
do $$ declare s uuid := (select v::uuid from t_ctx where k = 's1'); begin
  perform public.append_turn(s, 1, 'interviewer', 'intro', null, 'Welcome.', 'demo');
  perform public.append_turn(s, 2, 'candidate', null, null, 'Hello there.', 'student');
  assert public.finish_interview(s) = true, 'T66 closed';
end $$;
reset role;
update public.ai_interview_integrity_events set created_at = created_at;   -- no-op, keeps the table untouched by the next step
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare s uuid := (select v::uuid from t_ctx where k = 's1'); n int; begin
  select count(*) into n from public.ai_interview_integrity_events where session_id = s;
  perform public.record_integrity_event(s, 'paste', null, 10);
  assert (select count(*) from public.ai_interview_integrity_events where session_id = s) = n, 'T66 event after close ignored';
end $$;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ declare r record; begin
  select * into r from public.admin_list_attempts('ai_interview'::public.assessment_kind, 500)
   where integrity_flags = 300 limit 1;
  assert r.candidate_code ~ '^C-[0-9A-F]{6}$', 'T66 admin sees the flag count under an anonymous code';
  assert not (select proargnames && array['email', 'full_name', 'name', 'college', 'student_id', 'user_id', 'resume_path', 'avatar_path']
                from pg_proc where proname = 'admin_list_attempts' and pronamespace = 'public'::regnamespace), 'T66 identity column in admin attempts';
  assert (select count(*) from public.ai_interview_integrity_events) = 0, 'T66 admin must not see raw events, only counts';
end $$;
reset role;

-- ===== T67: the administrator can require the camera; it is enforced when starting =====
set role service_role;
do $$ declare s uuid := (select v::uuid from t_ctx where k = 's1'); begin
  perform public.begin_scoring(s);
  perform public.record_ai_result(s, 65, '{}'::jsonb, 'fixture', 'v1', 'anthropic', false);
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ begin
  begin perform public.admin_set_setting('ai_interview_camera_required', '2'::jsonb); raise exception 'T67 FAILED: 2 accepted';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_set_setting('ai_interview_camera_required', '0.5'::jsonb); raise exception 'T67 FAILED: 0.5 accepted';
  exception when invalid_parameter_value then null; end;
  perform public.admin_set_setting('ai_interview_camera_required', '1'::jsonb);
end $$;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare s2 uuid; begin
  begin perform public.start_assessment(pg_temp.sdk_ai(), true, false); raise exception 'T67 FAILED: started without the required camera consent';
  exception when sqlstate 'GZ001' then assert sqlerrm like 'This interview needs your camera%', 'T67 message ' || sqlerrm; end;
  assert (select count(*) from public.assessment_sessions where student_id = auth.uid() and status = 'in_progress') = 0, 'T67 a refused start must not create a session';
  assert (select camera_required from public.list_my_assessments() where kind = 'ai_interview') = true, 'T67 list reports the camera is required';
  assert (select camera_required from public.list_my_assessments() where kind = 'oa') is null, 'T67 online assessment has no camera rule';
  s2 := public.start_assessment(pg_temp.sdk_ai(), true, true);
  assert s2 is not null, 'T67 starts with camera consent';
end $$;
reset role;

\echo 'ALL VOICE AND CAMERA TESTS PASSED'
