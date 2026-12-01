-- Executable tests for migration 0005: question bank, timed online assessment, grading, admin bank tools.
\set ON_ERROR_STOP on
\set d '''55555555-5555-5555-5555-555555555555'''
\set e '''66666666-6666-6666-6666-666666666666'''
\set g '''77777777-7777-7777-7777-777777777777'''
\set adm '''99999999-9999-9999-9999-999999999999'''

-- Fixtures: three fresh students on the Software Development track.
insert into auth.users (id, email) values (:d, 'd@test.dev'), (:e, 'e@test.dev'), (:g, 'g@test.dev');
insert into public.student_profiles (user_id) values (:d), (:e), (:g);
update public.student_profiles set career_track_id = (select id from public.career_tracks where slug = 'software-development-engineer')
 where user_id in (:d, :e, :g);
update public.platform_settings set value = '60'::jsonb where key = 'oa_pass_mark';
update public.platform_settings set value = '0'::jsonb  where key = 'assessment_cooldown_days';

create temp table t_ctx (k text primary key, v text);
grant all on t_ctx to authenticated, service_role;

create or replace function pg_temp.sdk_oa() returns uuid language sql as
  $$ select id from public.assessment_templates where kind = 'oa'
       and career_track_id = (select id from public.career_tracks where slug = 'software-development-engineer') $$;

-- Helper (superuser): answer an attempt as a student. mode: 'correct' | 'wrong' | 'mixed' (10 right, 5 wrong, rest skipped)
create or replace function pg_temp.answer_oa(p_student uuid, p_session uuid, p_mode text) returns void language plpgsql as $$
declare q record; d int; idx int := 0;
begin
  perform set_config('request.jwt.claim.sub', p_student::text, false);
  for q in select sq.position, sq.option_order, b.correct_option
             from public.oa_session_questions sq join public.question_bank b on b.id = sq.question_id
            where sq.session_id = p_session order by sq.position loop
    idx := idx + 1;
    d := array_position(q.option_order, q.correct_option) - 1;
    if p_mode = 'wrong' then d := (d + 1) % 4;
    elsif p_mode = 'mixed' then
      if idx > 15 then continue; end if;          -- skipped
      if idx > 10 then d := (d + 1) % 4; end if;  -- wrong
    end if;
    perform public.save_oa_answer(p_session, q.position, d);
  end loop;
end $$;

-- ===== T45: unapproved (draft) questions are never served =====
update public.question_bank set status = 'draft';
set role authenticated;
set request.jwt.claim.sub = '55555555-5555-5555-5555-555555555555';
do $$ declare r record; begin
  select * into r from public.list_my_assessments() where kind = 'oa';
  assert r.blocked_reason like 'The question bank for this track isn%', 'T45 list reason: ' || coalesce(r.blocked_reason, 'null');
  begin perform public.start_assessment(pg_temp.sdk_oa()); raise exception 'T45 FAILED: started with no approved questions';
  exception when sqlstate 'GZ001' then null; end;
end $$;
reset role;

-- ===== T46: administrator question-bank tools =====
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ begin
  begin perform * from public.admin_bank_readiness(); raise exception 'T46 FAILED: student read readiness';
  exception when insufficient_privilege then null; end;
  begin perform public.admin_bank_import('[]'::jsonb); raise exception 'T46 FAILED: student imported';
  exception when insufficient_privilege then null; end;
  begin perform public.admin_bank_set_status(array[gen_random_uuid()], 'approved'); raise exception 'T46 FAILED: student approved';
  exception when insufficient_privilege then null; end;
end $$;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ declare res jsonb; ids uuid[]; n int; begin
  begin perform * from public.question_bank; raise exception 'T46 FAILED: admin read the raw bank';
  exception when insufficient_privilege then null; end;

  -- import: 1 valid, 1 duplicate of it, and several invalid rows (each reported, none aborting the import)
  res := public.admin_bank_import($j$[
    {"track_slug":"data-science","difficulty":"easy","topic":"SQL","prompt":"Which keyword removes duplicate rows in a SELECT?","options":["DISTINCT","UNIQUE ROWS","NODUP","REMOVE"],"correct":0},
    {"track_slug":"data-science","difficulty":"easy","topic":"SQL","prompt":"Which keyword removes duplicate rows in a SELECT?","options":["DISTINCT","UNIQUE ROWS","NODUP","REMOVE"],"correct":0},
    {"track_slug":"nope","difficulty":"easy","topic":"x","prompt":"Unknown track question text","options":["a","b","c","d"],"correct":0},
    {"track_slug":"data-science","difficulty":"extreme","topic":"x","prompt":"Bad difficulty question text","options":["a","b","c","d"],"correct":0},
    {"track_slug":"data-science","difficulty":"easy","topic":"x","prompt":"Only three options question","options":["a","b","c"],"correct":0},
    {"track_slug":"data-science","difficulty":"easy","topic":"x","prompt":"Duplicate options question text","options":["a","a","c","d"],"correct":0},
    {"track_slug":"data-science","difficulty":"easy","topic":"x","prompt":"Correct out of range question","options":["a","b","c","d"],"correct":5},
    {"track_slug":"data-science","difficulty":"easy","topic":"x","prompt":"Missing options entirely question","correct":1},
    {"track_slug":"data-science","difficulty":"easy","topic":"x","prompt":"Missing correct entirely question","options":["a","b","c","d"]}
  ]$j$::jsonb, 'test');
  assert (res->>'inserted')::int = 1, 'T46 inserted ' || (res->>'inserted');
  assert (res->>'duplicates')::int = 1, 'T46 duplicates';
  assert jsonb_array_length(res->'errors') = 7, 'T46 errors ' || jsonb_array_length(res->'errors');

  -- the imported question is a draft; drafts can be deleted, approved questions cannot
  select array_agg(id) into ids from public.admin_bank_list('data-science', 'draft', 200, 0) where source = 'test';
  assert array_length(ids, 1) = 1, 'T46 imported draft listed';
  assert public.admin_bank_delete_drafts(ids) = 1, 'T46 draft deleted';
  begin perform public.admin_bank_import('{"not":"a list"}'::jsonb); raise exception 'T46 FAILED: non-list accepted';
  exception when invalid_parameter_value then null; end;

  -- approve the whole starter bank in one go
  select array_agg(id) into ids from public.admin_bank_list(null, 'draft', 200, 0);
  assert array_length(ids, 1) = 120, 'T46 listed 120 drafts, got ' || coalesce(array_length(ids, 1), 0);
  assert public.admin_bank_set_status(ids, 'approved') = 120, 'T46 approved 120';
  assert (select count(*) from public.admin_bank_list(null, 'draft', 200, 0)) = 0, 'T46 no drafts left';

  -- readiness: each track has 6 easy / 10 medium / 8 hard approved against a need of 4 / 10 / 6
  assert (select bool_and(easy_approved = 6 and medium_approved = 10 and hard_approved = 8 and need_easy = 4 and need_medium = 10 and need_hard = 6)
            from public.admin_bank_readiness()), 'T46 readiness';
  assert (select count(*) from public.audit_logs where action in ('question_bank.imported', 'question_bank.status_changed', 'question_bank.drafts_deleted')) = 3, 'T46 audited: one import, one deletion, one approval';
end $$;
reset role;

-- ===== T47: attempts differ between students; options are shuffled permutations; mix is 4 / 10 / 6 =====
set role authenticated;
set request.jwt.claim.sub = '55555555-5555-5555-5555-555555555555';
do $$ declare sid uuid; begin
  sid := public.start_assessment(pg_temp.sdk_oa());
  insert into t_ctx values ('d1', sid::text);
end $$;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare sid uuid; begin
  sid := public.start_assessment(pg_temp.sdk_oa());
  insert into t_ctx values ('e1', sid::text);
end $$;
reset role;
do $$ declare d1 uuid := (select v::uuid from t_ctx where k = 'd1'); e1 uuid := (select v::uuid from t_ctx where k = 'e1'); begin
  assert (select count(*) from public.oa_session_questions where session_id = d1) = 20, 'T47 twenty questions';
  assert (select count(*) from public.oa_session_questions where session_id = d1 and difficulty = 'easy') = 4
     and (select count(*) from public.oa_session_questions where session_id = d1 and difficulty = 'medium') = 10
     and (select count(*) from public.oa_session_questions where session_id = d1 and difficulty = 'hard') = 6, 'T47 20/50/30 mix';
  assert (select count(distinct question_id) from public.oa_session_questions where session_id = d1) = 20, 'T47 no repeated question in one attempt';
  assert (select bool_and(array(select unnest(option_order) order by 1) = array[0, 1, 2, 3]) from public.oa_session_questions where session_id = d1), 'T47 permutation';
  assert (select array_agg(question_id order by position) from public.oa_session_questions where session_id = d1)
      <> (select array_agg(question_id order by position) from public.oa_session_questions where session_id = e1), 'T47 different students must get different attempts';
end $$;

-- ===== T48: another student cannot see or touch an attempt =====
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare d1 uuid := (select v::uuid from t_ctx where k = 'd1'); begin
  begin perform public.get_oa_attempt(d1); raise exception 'T48 FAILED: read another attempt'; exception when sqlstate 'GZ001' then null; end;
  begin perform public.save_oa_answer(d1, 1, 0); raise exception 'T48 FAILED: wrote another attempt'; exception when sqlstate 'GZ001' then null; end;
  begin perform public.submit_oa(d1); raise exception 'T48 FAILED: submitted another attempt'; exception when sqlstate 'GZ001' then null; end;
end $$;
reset role;

-- ===== T49: unseen questions come first on the next attempt =====
set role authenticated;
set request.jwt.claim.sub = '55555555-5555-5555-5555-555555555555';
do $$ declare d1 uuid := (select v::uuid from t_ctx where k = 'd1'); d2 uuid; begin
  perform public.submit_oa(d1);   -- all skipped
  assert (select score from public.assessment_results where session_id = d1) = 0, 'T49 skipping everything scores 0';
  d2 := public.start_assessment(pg_temp.sdk_oa());
  insert into t_ctx values ('d2', d2::text);
end $$;
reset role;
do $$ declare d1 uuid := (select v::uuid from t_ctx where k = 'd1'); d2 uuid := (select v::uuid from t_ctx where k = 'd2'); diff text; need int; avail int; got int; begin
  foreach diff in array array['easy', 'medium', 'hard'] loop
    need := case diff when 'easy' then 4 when 'medium' then 10 else 6 end;
    select count(*) into avail from public.question_bank b
     where b.career_track_id = (select id from public.career_tracks where slug = 'software-development-engineer')
       and b.status = 'approved' and b.difficulty = diff::public.question_difficulty
       and b.id not in (select question_id from public.oa_session_questions where session_id = d1);
    select count(*) into got from public.oa_session_questions sq
     where sq.session_id = d2 and sq.difficulty = diff::public.question_difficulty
       and sq.question_id not in (select question_id from public.oa_session_questions where session_id = d1);
    assert got = least(need, avail), 'T49 ' || diff || ': unseen served ' || got || ', expected ' || least(need, avail);
  end loop;
end $$;

-- ===== T50: grading maths with weights (1/2/3) and negative marking (0.25 of the weight) =====
do $$ declare d2 uuid := (select v::uuid from t_ctx where k = 'd2'); begin
  perform pg_temp.answer_oa('55555555-5555-5555-5555-555555555555', d2, 'mixed');
end $$;
set role authenticated;
set request.jwt.claim.sub = '55555555-5555-5555-5555-555555555555';
do $$ declare d2 uuid := (select v::uuid from t_ctx where k = 'd2'); begin perform public.submit_oa(d2); end $$;
reset role;
do $$ declare d2 uuid := (select v::uuid from t_ctx where k = 'd2'); exp_raw numeric; exp_max numeric; exp_pct numeric; an jsonb; c int; w int; k int; begin
  select sum(x.w * case when sq.selected_original is null then 0 when sq.selected_original = b.correct_option then 1 else -0.25 end), sum(x.w),
         count(*) filter (where sq.selected_original = b.correct_option),
         count(*) filter (where sq.selected_original is not null and sq.selected_original <> b.correct_option),
         count(*) filter (where sq.selected_original is null)
    into exp_raw, exp_max, c, w, k
    from public.oa_session_questions sq join public.question_bank b on b.id = sq.question_id
    cross join lateral (select case sq.difficulty when 'easy' then 1 when 'medium' then 2 else 3 end as w) x
   where sq.session_id = d2;
  exp_pct := round(greatest(0, exp_raw) / exp_max * 100, 2);
  select analysis into an from public.assessment_results where session_id = d2;
  assert c = 10 and w = 5 and k = 5, 'T50 fixture shape ' || c || '/' || w || '/' || k;
  assert (select score from public.assessment_results where session_id = d2) = exp_pct, 'T50 score ' || exp_pct;
  assert (an->>'correct')::int = 10 and (an->>'wrong')::int = 5 and (an->>'skipped')::int = 5, 'T50 analysis counts';
  assert (an->>'raw_marks')::numeric = round(exp_raw, 2) and (an->>'max_marks')::numeric = exp_max, 'T50 marks';
  assert (an->>'negative_mark')::numeric = 0.25 and (an->>'pass_mark')::numeric = 60, 'T50 rules recorded';
  assert (an->>'passed')::boolean = (exp_pct >= 60), 'T50 pass flag';
  assert (select sum((t->>'total')::int) from jsonb_array_elements(an->'by_topic') t) = 20, 'T50 topic totals cover all questions';
end $$;

-- ===== T51: the clock is enforced by the server; expired attempts are graded with what was saved =====
set role authenticated;
set request.jwt.claim.sub = '55555555-5555-5555-5555-555555555555';
do $$ declare d3 uuid; begin
  d3 := public.start_assessment(pg_temp.sdk_oa());
  insert into t_ctx values ('d3', d3::text);
end $$;
reset role;
do $$ declare d3 uuid := (select v::uuid from t_ctx where k = 'd3'); begin
  -- answer the first 6 questions correctly while time remains
  perform pg_temp.answer_oa('55555555-5555-5555-5555-555555555555', d3, 'correct');
  -- ...then move the clock: the attempt started 25 minutes ago and expired 5 minutes ago
  update public.assessment_sessions set started_at = now() - interval '25 minutes', expires_at = now() - interval '5 minutes' where id = d3;
end $$;
set role authenticated;
set request.jwt.claim.sub = '55555555-5555-5555-5555-555555555555';
do $$ declare d3 uuid := (select v::uuid from t_ctx where k = 'd3'); g jsonb; begin
  begin perform public.save_oa_answer(d3, 1, 0); raise exception 'T51 FAILED: answer accepted after time was up';
  exception when sqlstate 'GZ001' then assert sqlerrm = 'Time is up.', 'T51 message ' || sqlerrm; end;
  g := public.get_oa_attempt(d3);   -- viewing an expired attempt grades it automatically
  assert g->>'status' = 'scored', 'T51 expired attempt must be graded, got ' || (g->>'status');
  assert (g->'result'->'analysis'->>'auto_submitted')::boolean = true, 'T51 auto-submitted flag';
  assert (g->'result'->>'score')::numeric = 100, 'T51 answers saved before expiry still count';
  assert (select submitted_at from public.assessment_sessions where id = d3) <= (select expires_at from public.assessment_sessions where id = d3), 'T51 submission time capped at the deadline';
end $$;
reset role;

-- Student G leaves an attempt open and walks away. Opening the assessments list also finalizes it.
set role authenticated;
set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
do $$ declare g1 uuid; begin g1 := public.start_assessment(pg_temp.sdk_oa()); insert into t_ctx values ('g1', g1::text); end $$;
reset role;
update public.assessment_sessions set started_at = now() - interval '40 minutes', expires_at = now() - interval '20 minutes'
 where id = (select v::uuid from t_ctx where k = 'g1');
set role authenticated;
set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
do $$ begin perform * from public.list_my_assessments(); end $$;
reset role;
do $$ begin
  assert (select status from public.assessment_sessions where id = (select v::uuid from t_ctx where k = 'g1')) = 'scored', 'T51 abandoned attempt finalized';
end $$;

-- ===== T52: passing unlocks the AI interview =====
do $$ declare e1 uuid := (select v::uuid from t_ctx where k = 'e1'); begin
  perform pg_temp.answer_oa('66666666-6666-6666-6666-666666666666', e1, 'correct');
end $$;
set role authenticated;
set request.jwt.claim.sub = '66666666-6666-6666-6666-666666666666';
do $$ declare e1 uuid := (select v::uuid from t_ctx where k = 'e1'); r record; begin
  perform public.submit_oa(e1);
  select * into r from public.list_my_assessments() where kind = 'ai_interview';
  assert r.blocked_reason is null, 'T52 AI interview should be unlocked after passing, got ' || coalesce(r.blocked_reason, 'null');
end $$;
-- student G scored 0 (nothing answered), so the AI interview stays locked
set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
do $$ declare r record; begin
  select * into r from public.list_my_assessments() where kind = 'ai_interview';
  assert r.blocked_reason like 'Pass the online assessment first%', 'T52 G stays locked, got ' || coalesce(r.blocked_reason, 'null');
end $$;
reset role;

-- ===== T53: question statistics for calibration =====
do $$ begin
  assert (select sum(times_served) from public.question_bank) = (select count(*) from public.oa_session_questions), 'T53 times_served';
  assert (select sum(times_correct) from public.question_bank) =
    (select count(*) from public.oa_session_questions sq join public.question_bank b on b.id = sq.question_id
      join public.assessment_sessions s on s.id = sq.session_id
      where s.status = 'scored' and sq.selected_original = b.correct_option), 'T53 times_correct';
end $$;

-- ===== T54: settings validation and configurable plan =====
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ declare k text; v text; begin
  for k, v in select * from (values
    ('oa_duration_minutes','4'), ('oa_duration_minutes','121'), ('oa_duration_minutes','20.5'),
    ('oa_question_count','4'), ('oa_question_count','51'), ('oa_question_count','10.5'),
    ('oa_negative_mark','-0.1'), ('oa_negative_mark','1.5'),
    ('oa_mix_easy_pct','101'), ('oa_mix_medium_pct','-1'), ('oa_mix_easy_pct','12.5')) as t(k, v) loop
    begin perform public.admin_set_setting(k, v::jsonb); raise exception 'T54 FAILED: % = % accepted', k, v;
    exception when invalid_parameter_value then null; end;
  end loop;
  perform public.admin_set_setting('oa_question_count', '10'::jsonb);
  perform public.admin_set_setting('oa_negative_mark', '0'::jsonb);
end $$;
reset role;
do $$ declare p record; begin
  select * into p from public.oa_plan();
  assert p.n_easy = 2 and p.n_medium = 5 and p.n_hard = 3, 'T54 plan for 10 questions: ' || p.n_easy || '/' || p.n_medium || '/' || p.n_hard;
end $$;
-- an impossible mix (easy 60% + medium 60%) blocks the test instead of serving a broken one
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
select public.admin_set_setting('oa_mix_easy_pct', '60'::jsonb);
select public.admin_set_setting('oa_mix_medium_pct', '60'::jsonb);
reset role;
set role authenticated;
set request.jwt.claim.sub = '77777777-7777-7777-7777-777777777777';
do $$ declare r record; begin
  select * into r from public.list_my_assessments() where kind = 'oa';
  assert r.blocked_reason like 'The question bank for this track isn%', 'T54 broken mix must block, got ' || coalesce(r.blocked_reason, 'null');
end $$;
reset role;

\echo 'ALL ONLINE ASSESSMENT V2 TESTS PASSED'
