-- Executable tests for migration 0004: avatars, per-track eligibility, admin privacy, API key vault.
\set ON_ERROR_STOP on

-- ===== Per-track eligibility =====
-- Student A (AI/ML) has a real AI interview score of 80 and the threshold is 85 after test 03: not_yet.
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ begin
  assert public.get_my_eligibility()->>'state' = 'not_yet', 'T36 baseline';
end $$;
reset role;
update public.platform_settings set value = '70'::jsonb where key = 'ai_eligibility_threshold';  -- 80 >= 70
set role authenticated;
do $$ begin assert public.get_my_eligibility()->>'state' = 'eligible', 'T36 eligible in AI/ML'; end $$;
reset role;

-- A changes stream to Software Development. The AI/ML score must NOT carry over.
update public.student_profiles set career_track_id = (select id from public.career_tracks where slug = 'software-development-engineer')
 where user_id = '11111111-1111-1111-1111-111111111111';
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ declare r record; n int := 0; begin
  assert public.get_my_eligibility()->>'state' = 'pending', 'T37 old-track score must not count';
  -- ...and the new track's assessments are available immediately, even though the AI/ML OA is in cooldown.
  for r in select * from public.list_my_assessments() loop
    n := n + 1;
    if r.kind = 'oa' then assert r.blocked_reason is null, 'T37 new-track OA should be startable'; end if;
  end loop;
  assert n = 2, 'T37 expected the new track''s two assessments';
end $$;
reset role;
-- Switching back restores the old standing, and the old cooldown still applies (no way around it by switching).
update public.student_profiles set career_track_id = (select id from public.career_tracks where slug = 'ai-ml-engineer')
 where user_id = '11111111-1111-1111-1111-111111111111';
set role authenticated;
do $$ declare r record; begin
  assert public.get_my_eligibility()->>'state' = 'eligible', 'T37 back on AI/ML';
  select * into r from public.list_my_assessments() where kind = 'oa';
  -- cooldown was set back to 7 days in test 03, and the OA was submitted moments ago
  assert r.blocked_reason like 'You can retake this on %', 'T37 cooldown must survive a track switch, got ' || coalesce(r.blocked_reason, 'null');
end $$;
reset role;

-- ===== Avatars =====
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ begin
  update public.student_profiles set avatar_path = '11111111-1111-1111-1111-111111111111/avatar-1.png' where user_id = auth.uid();
  begin update public.student_profiles set avatar_path = '22222222-2222-2222-2222-222222222222/avatar-1.png' where user_id = auth.uid();
    raise exception 'T38 FAILED: foreign avatar path'; exception when check_violation then null; end;
  insert into storage.objects (bucket_id, name) values ('avatars', '11111111-1111-1111-1111-111111111111/avatar-1.png');
  begin insert into storage.objects (bucket_id, name) values ('avatars', '22222222-2222-2222-2222-222222222222/avatar-1.png');
    raise exception 'T38 FAILED: wrote into another folder'; exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin assert (select public from storage.buckets where id = 'avatars') = false, 'T38 avatars bucket public'; end $$;

-- ===== Admin privacy =====
-- T39: the admin cannot read student profile details or raw attempts directly.
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ begin
  assert (select count(*) from public.profiles) = 1, 'T39 admin sees other profiles';
  assert (select count(*) from public.student_profiles) = 0, 'T39 admin sees student profiles';
  assert (select count(*) from public.assessment_sessions) = 0, 'T39 admin reads raw sessions';
  assert (select count(*) from public.assessment_results) = 0, 'T39 admin reads raw results';
  assert (select count(*) from public.assessment_answers) = 0, 'T39 admin reads answers';
end $$;

-- T40: the anonymous view works, has no identity columns, and codes are stable and distinct per student.
do $$ declare n int; codes int; begin
  select count(*) into n from public.admin_list_attempts();
  assert n >= 4, 'T40 expected several attempts, got ' || n;
  assert (select bool_and(candidate_code ~ '^C-[0-9A-F]{6}$') from public.admin_list_attempts()), 'T40 code format';
  select count(distinct candidate_code) into codes from public.admin_list_attempts();
  assert codes >= 2, 'T40 distinct students must get distinct codes';
  assert (select count(*) from public.admin_list_attempts('ai_interview'::public.assessment_kind)) >= 1, 'T40 filter';
  assert (select count(*) from public.admin_score_summary()) >= 1, 'T40 summary';
end $$;
reset role;
-- the functions' result columns must contain none of the identity fields
do $$ declare fn text; names text[]; begin
  for fn in select unnest(array['admin_list_attempts', 'admin_score_summary']) loop
    select proargnames into names from pg_proc where proname = fn and pronamespace = 'public'::regnamespace;
    assert not (names && array['email', 'full_name', 'name', 'college', 'degree', 'branch', 'resume_path', 'avatar_path', 'phone', 'student_id', 'user_id']),
      'T40 identity column present in ' || fn || ': ' || array_to_string(names, ',');
  end loop;
end $$;

-- T41: students and professionals cannot use the admin views.
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ begin
  begin perform * from public.admin_list_attempts(); raise exception 'T41 FAILED: student read attempts';
  exception when insufficient_privilege then null; end;
  begin perform * from public.admin_score_summary(); raise exception 'T41 FAILED: student read summary';
  exception when insufficient_privilege then null; end;
end $$;
reset role;

-- ===== API keys =====
-- T42: only admins can manage keys; invalid input is rejected.
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ begin
  begin perform public.admin_save_api_key('gemini', 'AIzaSyFAKE-FAKE-FAKE-FAKE-1234'); raise exception 'T42 FAILED: student saved key';
  exception when insufficient_privilege then null; end;
  begin perform * from public.admin_list_api_keys(); raise exception 'T42 FAILED: student listed keys';
  exception when insufficient_privilege then null; end;
  begin perform public.admin_delete_api_key('gemini'); raise exception 'T42 FAILED: student deleted key';
  exception when insufficient_privilege then null; end;
end $$;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ begin
  begin perform public.admin_save_api_key('openai', 'AIzaSyFAKE-FAKE-FAKE-FAKE-1234'); raise exception 'T42 FAILED: unknown provider';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_save_api_key('gemini', 'short'); raise exception 'T42 FAILED: short key';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_save_api_key('gemini', 'has a space in the middle of it 12345'); raise exception 'T42 FAILED: key with spaces';
  exception when invalid_parameter_value then null; end;
end $$;

-- T43: saving stores the key, listing shows only the last 4 characters, and the audit log never contains the key.
select public.admin_save_api_key('gemini', 'AIzaSyFAKE-FAKE-FAKE-FAKE-1234');
do $$ begin
  assert (select last4 from public.admin_list_api_keys() where provider = 'gemini') = '1234', 'T43 last4';
  assert (select count(*) from public.admin_list_api_keys()) = 1, 'T43 list';
  begin perform * from public.integration_keys; raise exception 'T43 FAILED: admin read the key table';
  exception when insufficient_privilege then null; end;
  begin perform * from vault.decrypted_secrets; raise exception 'T43 FAILED: admin read decrypted secrets';
  exception when insufficient_privilege then null; end;
  begin perform public.get_api_key('gemini'); raise exception 'T43 FAILED: admin called get_api_key';
  exception when insufficient_privilege then null; end;
end $$;
reset role;
do $$ begin
  assert (select count(*) from public.audit_logs where action = 'api_key.saved') = 1, 'T43 audit saved';
  assert (select count(*) from public.audit_logs where details::text like '%FAKE%') = 0, 'T43 key leaked into audit log';
end $$;

-- T44: the service role (Edge Functions) can read it; replacing and deleting work and are audited.
set role service_role;
do $$ begin assert public.get_api_key('gemini') = 'AIzaSyFAKE-FAKE-FAKE-FAKE-1234', 'T44 service role read'; end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
select public.admin_save_api_key('gemini', 'AIzaSyNEWER-NEWER-NEWER-9999');
reset role;
set role service_role;
do $$ begin assert public.get_api_key('gemini') = 'AIzaSyNEWER-NEWER-NEWER-9999', 'T44 replaced'; end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
select public.admin_delete_api_key('gemini');
do $$ begin assert (select count(*) from public.admin_list_api_keys()) = 0, 'T44 deleted'; end $$;
reset role;
set role service_role;
do $$ begin assert public.get_api_key('gemini') is null, 'T44 key gone after delete'; end $$;
reset role;
do $$ begin
  assert (select count(*) from public.audit_logs where action = 'api_key.deleted') = 1, 'T44 audit deleted';
  assert (select count(*) from vault.secrets) = 0, 'T44 secret removed from vault';
end $$;

\echo 'ALL PRIVACY AND API KEY TESTS PASSED'
