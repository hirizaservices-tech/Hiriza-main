-- Hiriza Phase 2c: Online assessment v2.
--  * A question bank per career track. Only APPROVED questions are ever served to students.
--  * Each attempt draws a fresh random set with a difficulty mix (default 20% easy, 50% medium, 30% hard),
--    prefers questions the student has not seen, and shuffles the options.
--  * A server-enforced time limit (default 20 minutes for 20 questions). Expired attempts are graded
--    automatically with the answers saved before time ran out.
--  * Weighted marks (easy 1, medium 2, hard 3) with optional negative marking. The score is a percentage
--    of the maximum weighted marks, so the pass mark scales with how hard the test was.
--  * An instant analysis (by difficulty, by topic, strong and weak topics) stored with the result.
-- Students can never read the bank, the answer keys, or another student's attempt.

create type public.question_difficulty as enum ('easy', 'medium', 'hard');
create type public.question_status     as enum ('draft', 'approved', 'retired');

-- ---------------------------------------------------------------------------
-- Question bank (no client access at all; reached only through functions below)
-- ---------------------------------------------------------------------------
create table public.question_bank (
  id              uuid primary key default gen_random_uuid(),
  career_track_id uuid not null references public.career_tracks (id),
  difficulty      public.question_difficulty not null,
  topic           text not null check (char_length(topic) between 1 and 80),
  prompt          text not null check (char_length(prompt) between 5 and 1000),
  options         jsonb not null check (jsonb_typeof(options) = 'array' and jsonb_array_length(options) = 4),
  correct_option  int  not null check (correct_option between 0 and 3),
  explanation     text check (explanation is null or char_length(explanation) <= 1000),
  status          public.question_status not null default 'draft',
  source          text not null default 'manual',
  times_served    int not null default 0,
  times_correct   int not null default 0,
  created_by      uuid references auth.users (id),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create index question_bank_pick on public.question_bank (career_track_id, difficulty, status);
create unique index question_bank_no_duplicates on public.question_bank (career_track_id, md5(lower(prompt)));
create trigger question_bank_updated_at before update on public.question_bank
  for each row execute function public.set_updated_at();
alter table public.question_bank enable row level security;
revoke all on public.question_bank from anon, authenticated;

-- ---------------------------------------------------------------------------
-- Per-attempt data
-- ---------------------------------------------------------------------------
alter table public.assessment_sessions add column expires_at timestamptz;
alter table public.assessment_results  add column analysis jsonb;

create table public.oa_session_questions (
  session_id        uuid not null references public.assessment_sessions (id) on delete cascade,
  position          int  not null check (position > 0),
  question_id       uuid not null references public.question_bank (id),
  difficulty        public.question_difficulty not null,
  -- The student sees option_order[0], option_order[1], ... (each is an index into the stored options).
  option_order      int[] not null,
  selected_original int check (selected_original is null or selected_original between 0 and 3),
  answered_at       timestamptz,
  primary key (session_id, position),
  unique (session_id, question_id)
);
create index oa_session_questions_question on public.oa_session_questions (question_id);
alter table public.oa_session_questions enable row level security;
revoke all on public.oa_session_questions from anon, authenticated;

-- Old, fixed online-assessment questions are no longer shown: only the interview questions stay visible.
drop policy if exists questions_select_own on public.assessment_questions;
create policy questions_select_own on public.assessment_questions for select
  using (exists (
    select 1 from public.assessment_sessions s
      join public.assessment_templates t on t.id = s.template_id
     where s.template_id = assessment_questions.template_id and s.student_id = auth.uid() and t.kind = 'ai_interview'));

-- Attempts started under the old fixed-question design cannot continue. (Development data only.)
delete from public.assessment_sessions s
 using public.assessment_templates t
 where t.id = s.template_id and t.kind = 'oa' and s.status = 'in_progress' and s.expires_at is null;

update public.assessment_templates
   set instructions = 'A timed multiple-choice test. Questions are drawn from a large bank, so each attempt is different. Wrong answers lose marks and skipped questions score zero, so only answer when you have a reason. The test is submitted automatically when time runs out.'
 where kind = 'oa';

-- ---------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------
insert into public.platform_settings (key, value, description) values
  ('oa_duration_minutes', '20'::jsonb,   'Minutes allowed for one online assessment attempt. Development default.'),
  ('oa_question_count',   '20'::jsonb,   'Number of questions in one online assessment attempt. Development default.'),
  ('oa_negative_mark',    '0.25'::jsonb, 'Fraction of a question''s marks lost for a wrong answer (0 turns negative marking off).'),
  ('oa_mix_easy_pct',     '20'::jsonb,   'Percent of easy questions in an attempt.'),
  ('oa_mix_medium_pct',   '50'::jsonb,   'Percent of medium questions in an attempt. Hard questions fill the rest.')
on conflict (key) do nothing;

create or replace function public.admin_set_setting(p_key text, p_value jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  old_value jsonb;
  n numeric;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if jsonb_typeof(p_value) <> 'number' then
    raise exception '% must be a number', p_key using errcode = '22023';
  end if;
  n := (p_value #>> '{}')::numeric;

  if p_key in ('ai_eligibility_threshold', 'oa_pass_mark') then
    if n < 0 or n > 100 then raise exception '% must be between 0 and 100', p_key using errcode = '22023'; end if;
  elsif p_key = 'assessment_cooldown_days' then
    if n < 0 or n > 60 or n <> floor(n) then raise exception 'assessment_cooldown_days must be a whole number from 0 to 60' using errcode = '22023'; end if;
  elsif p_key = 'oa_duration_minutes' then
    if n < 5 or n > 120 or n <> floor(n) then raise exception 'oa_duration_minutes must be a whole number from 5 to 120' using errcode = '22023'; end if;
  elsif p_key = 'oa_question_count' then
    if n < 5 or n > 50 or n <> floor(n) then raise exception 'oa_question_count must be a whole number from 5 to 50' using errcode = '22023'; end if;
  elsif p_key = 'oa_negative_mark' then
    if n < 0 or n > 1 then raise exception 'oa_negative_mark must be between 0 and 1' using errcode = '22023'; end if;
  elsif p_key in ('oa_mix_easy_pct', 'oa_mix_medium_pct') then
    if n < 0 or n > 100 or n <> floor(n) then raise exception '% must be a whole number from 0 to 100', p_key using errcode = '22023'; end if;
  else
    raise exception 'unknown setting' using errcode = '22023';
  end if;

  select value into old_value from public.platform_settings where key = p_key;
  insert into public.platform_settings (key, value, updated_by, updated_at)
  values (p_key, p_value, auth.uid(), now())
  on conflict (key) do update
    set value = excluded.value, updated_by = excluded.updated_by, updated_at = excluded.updated_at;
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'setting.updated', 'platform_settings', p_key, jsonb_build_object('old', old_value, 'new', p_value));
end $$;

-- ---------------------------------------------------------------------------
-- Internal helpers
-- ---------------------------------------------------------------------------
-- How many questions of each difficulty one attempt needs.
create or replace function public.oa_plan()
returns table (n_easy int, n_medium int, n_hard int)
language plpgsql stable security definer set search_path = public as $$
declare
  n int := public.get_setting_number('oa_question_count', 20)::int;
  ne int := round(n * public.get_setting_number('oa_mix_easy_pct', 20) / 100)::int;
  nm int := round(n * public.get_setting_number('oa_mix_medium_pct', 50) / 100)::int;
begin
  return query select ne, nm, n - ne - nm;
end $$;

create or replace function public.random_perm4()
returns int[] language sql volatile as $$
  select array_agg(g order by random()) from generate_series(0, 3) g
$$;

-- The one place that decides whether a student may begin an assessment (online assessment bank check added).
create or replace function public.assessment_block_reason(p_student uuid, p_template_id uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare
  t public.assessment_templates;
  plan record;
  v_track uuid;
  v_last timestamptz;
  v_cooldown int;
  v_oa_best numeric;
  v_oa_mark numeric;
begin
  select * into t from public.assessment_templates where id = p_template_id and is_active;
  if not found then return 'This assessment isn’t available.'; end if;

  select career_track_id into v_track from public.student_profiles where user_id = p_student;
  if v_track is null then return 'Select a career track on your profile first.'; end if;
  if v_track <> t.career_track_id then return 'This assessment belongs to a different career track.'; end if;

  if exists (select 1 from public.assessment_sessions
             where student_id = p_student and template_id = t.id and status = 'in_progress') then
    return null;
  end if;

  if exists (select 1 from public.assessment_sessions
             where student_id = p_student and template_id = t.id and status in ('submitted', 'scoring')) then
    return 'Your last attempt is still being processed.';
  end if;

  v_cooldown := public.get_setting_number('assessment_cooldown_days', 7)::int;
  select max(submitted_at) into v_last from public.assessment_sessions
   where student_id = p_student and template_id = t.id and status = 'scored';
  if v_last is not null and v_last + make_interval(days => v_cooldown) > now() then
    return 'You can retake this on ' || to_char(v_last + make_interval(days => v_cooldown), 'DD Mon YYYY') || '.';
  end if;

  if t.kind = 'oa' then
    select * into plan from public.oa_plan();
    if plan.n_hard < 0
       or (select count(*) from public.question_bank where career_track_id = t.career_track_id and status = 'approved' and difficulty = 'easy')   < plan.n_easy
       or (select count(*) from public.question_bank where career_track_id = t.career_track_id and status = 'approved' and difficulty = 'medium') < plan.n_medium
       or (select count(*) from public.question_bank where career_track_id = t.career_track_id and status = 'approved' and difficulty = 'hard')   < plan.n_hard then
      return 'The question bank for this track isn’t ready yet. Please check back soon.';
    end if;
  end if;

  if t.kind = 'ai_interview' then
    v_oa_mark := public.get_setting_number('oa_pass_mark', 60);
    select max(r.score) into v_oa_best
      from public.assessment_results r
      join public.assessment_sessions s on s.id = r.session_id
      join public.assessment_templates ot on ot.id = s.template_id
     where r.student_id = p_student and ot.kind = 'oa'
       and ot.career_track_id = t.career_track_id and not r.is_demo;
    if v_oa_best is null or v_oa_best < v_oa_mark then
      return 'Pass the online assessment first (minimum score ' || v_oa_mark::text || ').';
    end if;
  end if;

  return null;
end $$;

-- Grade an online-assessment attempt: weighted marks, negative marking, and the analysis.
create or replace function public.grade_oa_session(p_session uuid, p_auto boolean)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  t public.assessment_templates;
  v_penalty numeric := public.get_setting_number('oa_negative_mark', 0.25);
  v_mark numeric := public.get_setting_number('oa_pass_mark', 60);
  v_total int; v_correct int; v_wrong int; v_skipped int;
  v_max numeric; v_raw numeric; v_pct numeric;
  v_by_diff jsonb; v_by_topic jsonb; v_topic_scores jsonb; v_weak jsonb; v_strong jsonb;
  v_submitted timestamptz; v_used int; v_passed boolean;
begin
  select * into s from public.assessment_sessions where id = p_session for update;
  if not found or s.status <> 'in_progress' then return; end if;
  select * into t from public.assessment_templates where id = s.template_id;
  if t.kind <> 'oa' then return; end if;

  select count(*),
         count(*) filter (where sq.selected_original = b.correct_option),
         count(*) filter (where sq.selected_original is not null and sq.selected_original <> b.correct_option),
         count(*) filter (where sq.selected_original is null),
         coalesce(sum(x.w), 0),
         coalesce(sum(case when sq.selected_original is null then 0
                           when sq.selected_original = b.correct_option then x.w
                           else -v_penalty * x.w end), 0)
    into v_total, v_correct, v_wrong, v_skipped, v_max, v_raw
    from public.oa_session_questions sq
    join public.question_bank b on b.id = sq.question_id
    cross join lateral (select case sq.difficulty when 'easy' then 1 when 'medium' then 2 else 3 end as w) x
   where sq.session_id = p_session;

  v_pct := case when v_max > 0 then round(greatest(0, v_raw) / v_max * 100, 2) else 0 end;
  v_passed := v_pct >= v_mark;

  select coalesce(jsonb_object_agg(d, jsonb_build_object('total', n, 'correct', c, 'wrong', w, 'skipped', k)), '{}'::jsonb)
    into v_by_diff
    from (select sq.difficulty::text as d, count(*) as n,
                 count(*) filter (where sq.selected_original = b.correct_option) as c,
                 count(*) filter (where sq.selected_original is not null and sq.selected_original <> b.correct_option) as w,
                 count(*) filter (where sq.selected_original is null) as k
            from public.oa_session_questions sq join public.question_bank b on b.id = sq.question_id
           where sq.session_id = p_session group by sq.difficulty) q;

  select coalesce(jsonb_agg(jsonb_build_object('topic', topic, 'total', n, 'correct', c, 'wrong', w, 'skipped', k, 'pct', pct) order by pct, topic), '[]'::jsonb),
         coalesce(jsonb_object_agg(topic, pct), '{}'::jsonb),
         coalesce(jsonb_agg(topic order by pct, topic) filter (where n >= 2 and pct < 50), '[]'::jsonb),
         coalesce(jsonb_agg(topic order by pct desc, topic) filter (where n >= 2 and pct >= 75), '[]'::jsonb)
    into v_by_topic, v_topic_scores, v_weak, v_strong
    from (select b.topic, count(*) as n,
                 count(*) filter (where sq.selected_original = b.correct_option) as c,
                 count(*) filter (where sq.selected_original is not null and sq.selected_original <> b.correct_option) as w,
                 count(*) filter (where sq.selected_original is null) as k,
                 round(100.0 * count(*) filter (where sq.selected_original = b.correct_option) / count(*), 0) as pct
            from public.oa_session_questions sq join public.question_bank b on b.id = sq.question_id
           where sq.session_id = p_session group by b.topic) q;

  update public.question_bank b set times_correct = b.times_correct + 1
    from public.oa_session_questions sq
   where sq.session_id = p_session and sq.question_id = b.id and sq.selected_original = b.correct_option;

  v_submitted := case when p_auto and s.expires_at is not null then least(now(), s.expires_at) else now() end;
  v_used := greatest(0, extract(epoch from (v_submitted - s.started_at))::int);

  update public.assessment_sessions set status = 'scored', submitted_at = v_submitted where id = s.id;

  insert into public.assessment_results (session_id, student_id, score, dimension_scores, feedback, rubric_version, provider, is_demo, analysis)
  values (s.id, s.student_id, v_pct, v_topic_scores,
          v_correct || ' of ' || v_total || ' correct, ' || v_wrong || ' wrong, ' || v_skipped || ' skipped. ' ||
            case when v_passed then 'You passed.' else 'You did not reach the pass mark.' end,
          t.rubric_version, 'auto-graded', false,
          jsonb_build_object(
            'total', v_total, 'correct', v_correct, 'wrong', v_wrong, 'skipped', v_skipped,
            'raw_marks', round(v_raw, 2), 'max_marks', v_max, 'percent', v_pct,
            'negative_mark', v_penalty, 'pass_mark', v_mark, 'passed', v_passed,
            'time_used_seconds', v_used, 'auto_submitted', p_auto,
            'by_difficulty', v_by_diff, 'by_topic', v_by_topic, 'weak_topics', v_weak, 'strong_topics', v_strong));
end $$;

-- Grade any of this student's attempts whose time has run out.
create or replace function public.finalize_expired_oa(p_student uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in
    select s.id from public.assessment_sessions s
      join public.assessment_templates t on t.id = s.template_id
     where s.student_id = p_student and t.kind = 'oa' and s.status = 'in_progress'
       and s.expires_at is not null and s.expires_at < now()
  loop
    perform public.grade_oa_session(r.id, true);
  end loop;
end $$;

-- Build a fresh attempt: random questions, unseen first, difficulty mix, shuffled options.
create or replace function public.create_oa_session(p_student uuid, p_template_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  t public.assessment_templates;
  plan record;
  v_sid uuid;
  v_inserted int;
begin
  select * into t from public.assessment_templates where id = p_template_id;
  select * into plan from public.oa_plan();

  insert into public.assessment_sessions (student_id, template_id, expires_at)
  values (p_student, p_template_id, now() + make_interval(mins => public.get_setting_number('oa_duration_minutes', 20)::int))
  returning id into v_sid;

  with ranked as (
    select b.id, b.difficulty,
           row_number() over (
             partition by b.difficulty
             order by (case when exists (
                         select 1 from public.oa_session_questions sq
                           join public.assessment_sessions s2 on s2.id = sq.session_id
                          where s2.student_id = p_student and sq.question_id = b.id) then 1 else 0 end),
                      random()) as rn
      from public.question_bank b
     where b.career_track_id = t.career_track_id and b.status = 'approved'
  ), chosen as (
    select id, difficulty from ranked
     where rn <= case difficulty when 'easy' then plan.n_easy when 'medium' then plan.n_medium else plan.n_hard end
  ), ordered as (
    select id, difficulty, row_number() over (order by random())::int as pos from chosen
  )
  insert into public.oa_session_questions (session_id, position, question_id, difficulty, option_order)
  select v_sid, pos, id, difficulty, public.random_perm4() from ordered;

  get diagnostics v_inserted = row_count;
  if v_inserted <> plan.n_easy + plan.n_medium + plan.n_hard then
    raise exception 'The question bank for this track isn’t ready yet. Please check back soon.' using errcode = 'GZ001';
  end if;

  update public.question_bank set times_served = times_served + 1
   where id in (select question_id from public.oa_session_questions where session_id = v_sid);
  return v_sid;
end $$;

-- ---------------------------------------------------------------------------
-- Student-facing functions
-- ---------------------------------------------------------------------------
create or replace function public.start_assessment(p_template_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_reason text;
  v_sid uuid;
  v_kind public.assessment_kind;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  perform public.finalize_expired_oa(auth.uid());

  v_reason := public.assessment_block_reason(auth.uid(), p_template_id);
  if v_reason is not null then
    raise exception '%', v_reason using errcode = 'GZ001';
  end if;

  select id into v_sid from public.assessment_sessions
   where student_id = auth.uid() and template_id = p_template_id and status = 'in_progress';
  if found then return v_sid; end if;

  select kind into v_kind from public.assessment_templates where id = p_template_id;
  if v_kind = 'oa' then
    return public.create_oa_session(auth.uid(), p_template_id);
  end if;

  insert into public.assessment_sessions (student_id, template_id) values (auth.uid(), p_template_id)
  returning id into v_sid;
  return v_sid;
end $$;

-- Interview answers only. Online assessments use save_oa_answer / submit_oa.
create or replace function public.save_answer(p_session_id uuid, p_question_id uuid, p_selected int default null, p_text text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  q public.assessment_questions;
  v_text text := nullif(btrim(coalesce(p_text, '')), '');
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select * into s from public.assessment_sessions where id = p_session_id and student_id = auth.uid();
  if not found then raise exception 'session not found' using errcode = 'GZ001'; end if;
  if s.status <> 'in_progress' then raise exception 'This attempt has already been submitted.' using errcode = 'GZ001'; end if;
  if (select kind from public.assessment_templates where id = s.template_id) = 'oa' then
    raise exception 'session not found' using errcode = 'GZ001';
  end if;

  select * into q from public.assessment_questions where id = p_question_id and template_id = s.template_id;
  if not found then raise exception 'question not found' using errcode = 'GZ001'; end if;

  if q.options is not null then
    if p_selected is null or p_selected < 0 or p_selected >= jsonb_array_length(q.options) then
      raise exception 'Choose one of the options.' using errcode = 'GZ001';
    end if;
    v_text := null;
  else
    if v_text is null then raise exception 'Write an answer first.' using errcode = 'GZ001'; end if;
    if char_length(v_text) > 4000 then raise exception 'Answers can be up to 4,000 characters.' using errcode = 'GZ001'; end if;
    p_selected := null;
  end if;

  insert into public.assessment_answers (session_id, question_id, selected_option, answer_text)
  values (p_session_id, p_question_id, p_selected, v_text)
  on conflict (session_id, question_id)
  do update set selected_option = excluded.selected_option, answer_text = excluded.answer_text, updated_at = now();
end $$;

-- Interview submit only.
create or replace function public.submit_assessment(p_session_id uuid)
returns public.assessment_status language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  t public.assessment_templates;
  v_total int;
  v_answered int;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select * into s from public.assessment_sessions where id = p_session_id and student_id = auth.uid() for update;
  if not found then raise exception 'session not found' using errcode = 'GZ001'; end if;
  if s.status <> 'in_progress' then raise exception 'This attempt has already been submitted.' using errcode = 'GZ001'; end if;

  select * into t from public.assessment_templates where id = s.template_id;
  if t.kind = 'oa' then raise exception 'session not found' using errcode = 'GZ001'; end if;

  select count(*) into v_total from public.assessment_questions where template_id = s.template_id;
  select count(*) into v_answered from public.assessment_answers where session_id = s.id;
  if v_answered < v_total then
    raise exception 'Answer every question before submitting (% of % answered).', v_answered, v_total using errcode = 'GZ001';
  end if;

  update public.assessment_sessions set status = 'submitted', submitted_at = now() where id = s.id;
  return 'submitted';
end $$;

-- Everything the browser needs for an online-assessment attempt. Never includes answer keys or difficulty.
create or replace function public.get_oa_attempt(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  r public.assessment_results;
  v_questions jsonb;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  perform public.finalize_expired_oa(auth.uid());

  select s0.* into s from public.assessment_sessions s0
    join public.assessment_templates t on t.id = s0.template_id
   where s0.id = p_session_id and s0.student_id = auth.uid() and t.kind = 'oa';
  if not found then raise exception 'session not found' using errcode = 'GZ001'; end if;

  if s.status = 'in_progress' then
    select coalesce(jsonb_agg(jsonb_build_object(
             'position', sq.position,
             'prompt', b.prompt,
             'topic', b.topic,
             'options', (select jsonb_agg(b.options ->> o order by ord) from unnest(sq.option_order) with ordinality as u(o, ord)),
             'selected', case when sq.selected_original is null then null
                              else array_position(sq.option_order, sq.selected_original) - 1 end
           ) order by sq.position), '[]'::jsonb)
      into v_questions
      from public.oa_session_questions sq join public.question_bank b on b.id = sq.question_id
     where sq.session_id = s.id;

    return jsonb_build_object('status', s.status, 'expires_at', s.expires_at, 'started_at', s.started_at,
                              'server_now', now(), 'questions', v_questions);
  end if;

  select * into r from public.assessment_results where session_id = s.id;
  return jsonb_build_object('status', s.status, 'server_now', now(),
    'result', case when r.id is null then null else jsonb_build_object(
      'score', r.score, 'feedback', r.feedback, 'analysis', r.analysis, 'created_at', r.created_at) end);
end $$;

create or replace function public.save_oa_answer(p_session_id uuid, p_position int, p_displayed int)
returns void language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  v_order int[];
  n int;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select s0.* into s from public.assessment_sessions s0
    join public.assessment_templates t on t.id = s0.template_id
   where s0.id = p_session_id and s0.student_id = auth.uid() and t.kind = 'oa';
  if not found then raise exception 'session not found' using errcode = 'GZ001'; end if;
  if s.status <> 'in_progress' then raise exception 'This attempt has already been submitted.' using errcode = 'GZ001'; end if;
  if s.expires_at is null or now() > s.expires_at then raise exception 'Time is up.' using errcode = 'GZ001'; end if;
  if p_displayed is not null and (p_displayed < 0 or p_displayed > 3) then
    raise exception 'Choose one of the options.' using errcode = 'GZ001';
  end if;

  select option_order into v_order from public.oa_session_questions where session_id = s.id and position = p_position;
  if not found then raise exception 'question not found' using errcode = 'GZ001'; end if;

  update public.oa_session_questions
     set selected_original = case when p_displayed is null then null else v_order[p_displayed + 1] end,
         answered_at = now()
   where session_id = s.id and position = p_position;
  get diagnostics n = row_count;
end $$;

-- Submit (or, once time has run out, finalize) an online assessment. Safe to call twice.
create or replace function public.submit_oa(p_session_id uuid)
returns void language plpgsql security definer set search_path = public as $$
declare s public.assessment_sessions;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select s0.* into s from public.assessment_sessions s0
    join public.assessment_templates t on t.id = s0.template_id
   where s0.id = p_session_id and s0.student_id = auth.uid() and t.kind = 'oa';
  if not found then raise exception 'session not found' using errcode = 'GZ001'; end if;
  if s.status = 'in_progress' then
    perform public.grade_oa_session(s.id, s.expires_at is not null and now() > s.expires_at);
  end if;
end $$;

-- The assessments list now also reports the time limit and marking rule for the online assessment.
drop function if exists public.list_my_assessments();
create function public.list_my_assessments()
returns table (
  template_id uuid, kind public.assessment_kind, title text, instructions text,
  question_count int, open_session_id uuid, blocked_reason text,
  duration_minutes int, negative_mark numeric
)
language plpgsql security definer set search_path = public as $$
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  perform public.finalize_expired_oa(auth.uid());
  return query
    select t.id, t.kind, t.title, t.instructions,
           case when t.kind = 'oa' then public.get_setting_number('oa_question_count', 20)::int
                else (select count(*)::int from public.assessment_questions q where q.template_id = t.id) end,
           (select s.id from public.assessment_sessions s
             where s.student_id = auth.uid() and s.template_id = t.id and s.status = 'in_progress'),
           public.assessment_block_reason(auth.uid(), t.id),
           case when t.kind = 'oa' then public.get_setting_number('oa_duration_minutes', 20)::int else null end,
           case when t.kind = 'oa' then public.get_setting_number('oa_negative_mark', 0.25) else null end
      from public.assessment_templates t
      join public.student_profiles sp on sp.career_track_id = t.career_track_id
     where sp.user_id = auth.uid() and t.is_active
     order by t.kind;
end $$;

-- ---------------------------------------------------------------------------
-- Administrator question-bank tools (every change is audited)
-- ---------------------------------------------------------------------------
create or replace function public.admin_bank_readiness()
returns table (
  track_name text, easy_approved int, medium_approved int, hard_approved int, draft_total int,
  need_easy int, need_medium int, need_hard int
)
language plpgsql stable security definer set search_path = public as $$
declare plan record;
begin
  if not public.is_admin() then raise exception 'not authorized' using errcode = '42501'; end if;
  select * into plan from public.oa_plan();
  return query
    select ct.name,
           (count(*) filter (where b.status = 'approved' and b.difficulty = 'easy'))::int,
           (count(*) filter (where b.status = 'approved' and b.difficulty = 'medium'))::int,
           (count(*) filter (where b.status = 'approved' and b.difficulty = 'hard'))::int,
           (count(*) filter (where b.status = 'draft'))::int,
           plan.n_easy, plan.n_medium, plan.n_hard
      from public.career_tracks ct
      left join public.question_bank b on b.career_track_id = ct.id
     where ct.is_active
     group by ct.id, ct.name, ct.sort_order
     order by ct.sort_order;
end $$;

create or replace function public.admin_bank_list(
  p_track_slug text default null, p_status public.question_status default 'draft', p_limit int default 50, p_offset int default 0
) returns table (
  id uuid, track_name text, difficulty public.question_difficulty, topic text, prompt text,
  options jsonb, correct_option int, status public.question_status, source text, times_served int, times_correct int
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then raise exception 'not authorized' using errcode = '42501'; end if;
  return query
    select b.id, ct.name, b.difficulty, b.topic, b.prompt, b.options, b.correct_option, b.status, b.source, b.times_served, b.times_correct
      from public.question_bank b join public.career_tracks ct on ct.id = b.career_track_id
     where b.status = p_status and (p_track_slug is null or ct.slug = p_track_slug)
     order by ct.sort_order, b.difficulty, b.created_at
     limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0);
end $$;

-- Import rows as DRAFTS. Each row: {track_slug, difficulty, topic, prompt, options:[4 strings], correct:0-3, explanation?}.
create or replace function public.admin_bank_import(p_rows jsonb, p_source text default 'import')
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  r jsonb;
  i int := 0;
  v_track uuid;
  v_inserted int := 0;
  v_duplicates int := 0;
  v_errors jsonb := '[]'::jsonb;
  n int;
  v_opts jsonb;
  v_ok boolean;
begin
  if not public.is_admin() then raise exception 'not authorized' using errcode = '42501'; end if;
  if coalesce(jsonb_typeof(p_rows), '') <> 'array' then raise exception 'rows must be a list' using errcode = '22023'; end if;
  if jsonb_array_length(p_rows) > 500 then raise exception 'import at most 500 rows at a time' using errcode = '22023'; end if;

  for r in select * from jsonb_array_elements(p_rows) loop
    i := i + 1;
    v_opts := r -> 'options';
    select id into v_track from public.career_tracks where slug = r ->> 'track_slug';
    if v_track is null then v_errors := v_errors || jsonb_build_object('row', i, 'error', 'Unknown track.'); continue; end if;
    if coalesce(r ->> 'difficulty', '') not in ('easy', 'medium', 'hard') then v_errors := v_errors || jsonb_build_object('row', i, 'error', 'Difficulty must be easy, medium, or hard.'); continue; end if;
    if char_length(btrim(coalesce(r ->> 'topic', ''))) not between 1 and 80 then v_errors := v_errors || jsonb_build_object('row', i, 'error', 'Topic must be 1 to 80 characters.'); continue; end if;
    if char_length(btrim(coalesce(r ->> 'prompt', ''))) not between 5 and 1000 then v_errors := v_errors || jsonb_build_object('row', i, 'error', 'Question must be 5 to 1000 characters.'); continue; end if;

    -- CASE guarantees the length and element checks only run on a real list.
    v_ok := case when jsonb_typeof(v_opts) = 'array' then
              (jsonb_array_length(v_opts) = 4
               and not exists (select 1 from jsonb_array_elements(v_opts) o
                                where jsonb_typeof(o) <> 'string' or char_length(btrim(o #>> '{}')) not between 1 and 300))
            else false end;
    if not coalesce(v_ok, false) then
      v_errors := v_errors || jsonb_build_object('row', i, 'error', 'Provide exactly 4 options of 1 to 300 characters.'); continue;
    end if;
    if (select count(distinct btrim(o #>> '{}')) from jsonb_array_elements(v_opts) o) <> 4 then
      v_errors := v_errors || jsonb_build_object('row', i, 'error', 'The 4 options must be different.'); continue;
    end if;
    if coalesce(jsonb_typeof(r -> 'correct'), '') <> 'number' or (r ->> 'correct')::numeric not in (0, 1, 2, 3) then
      v_errors := v_errors || jsonb_build_object('row', i, 'error', 'Correct must be 0, 1, 2, or 3.'); continue;
    end if;

    insert into public.question_bank (career_track_id, difficulty, topic, prompt, options, correct_option, explanation, status, source, created_by)
    values (v_track, (r ->> 'difficulty')::public.question_difficulty, btrim(r ->> 'topic'), btrim(r ->> 'prompt'),
            (select jsonb_agg(to_jsonb(btrim(o #>> '{}'))) from jsonb_array_elements(v_opts) o),
            (r ->> 'correct')::int, nullif(btrim(coalesce(r ->> 'explanation', '')), ''), 'draft', left(coalesce(p_source, 'import'), 40), auth.uid())
    on conflict do nothing;
    get diagnostics n = row_count;
    if n = 1 then v_inserted := v_inserted + 1; else v_duplicates := v_duplicates + 1; end if;
  end loop;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'question_bank.imported', 'question_bank', null,
          jsonb_build_object('rows', i, 'inserted', v_inserted, 'duplicates', v_duplicates, 'errors', jsonb_array_length(v_errors)));
  return jsonb_build_object('inserted', v_inserted, 'duplicates', v_duplicates, 'errors', v_errors);
end $$;

create or replace function public.admin_bank_set_status(p_ids uuid[], p_status public.question_status)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.is_admin() then raise exception 'not authorized' using errcode = '42501'; end if;
  if coalesce(array_length(p_ids, 1), 0) = 0 or array_length(p_ids, 1) > 500 then
    raise exception 'choose between 1 and 500 questions' using errcode = '22023';
  end if;
  update public.question_bank set status = p_status where id = any (p_ids);
  get diagnostics n = row_count;
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'question_bank.status_changed', 'question_bank', null, jsonb_build_object('status', p_status, 'count', n));
  return n;
end $$;

create or replace function public.admin_bank_delete_drafts(p_ids uuid[])
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not public.is_admin() then raise exception 'not authorized' using errcode = '42501'; end if;
  if coalesce(array_length(p_ids, 1), 0) = 0 or array_length(p_ids, 1) > 500 then
    raise exception 'choose between 1 and 500 questions' using errcode = '22023';
  end if;
  delete from public.question_bank where id = any (p_ids) and status = 'draft';
  get diagnostics n = row_count;
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'question_bank.drafts_deleted', 'question_bank', null, jsonb_build_object('count', n));
  return n;
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.oa_plan(), public.random_perm4(), public.assessment_block_reason(uuid, uuid),
  public.grade_oa_session(uuid, boolean), public.finalize_expired_oa(uuid), public.create_oa_session(uuid, uuid),
  public.start_assessment(uuid), public.save_answer(uuid, uuid, int, text), public.submit_assessment(uuid),
  public.get_oa_attempt(uuid), public.save_oa_answer(uuid, int, int), public.submit_oa(uuid), public.list_my_assessments(),
  public.admin_bank_readiness(), public.admin_bank_list(text, public.question_status, int, int),
  public.admin_bank_import(jsonb, text), public.admin_bank_set_status(uuid[], public.question_status), public.admin_bank_delete_drafts(uuid[]),
  public.admin_set_setting(text, jsonb)
  from public, anon, authenticated;
grant execute on function
  public.start_assessment(uuid), public.save_answer(uuid, uuid, int, text), public.submit_assessment(uuid),
  public.get_oa_attempt(uuid), public.save_oa_answer(uuid, int, int), public.submit_oa(uuid), public.list_my_assessments(),
  public.admin_bank_readiness(), public.admin_bank_list(text, public.question_status, int, int),
  public.admin_bank_import(jsonb, text), public.admin_bank_set_status(uuid[], public.question_status), public.admin_bank_delete_drafts(uuid[]),
  public.admin_set_setting(text, jsonb)
  to authenticated;

-- ---------------------------------------------------------------------------
-- STARTER QUESTIONS (24 per track). AI-drafted and stored as DRAFTS: none can be served until an
-- administrator reviews and approves them on the Question bank page. A real pilot needs far more
-- (see the README), checked by someone who knows each subject.
-- Row format: [difficulty (e/m/h), topic, question, [4 options, correct one first], 0]
-- The options are rotated at insert time so the correct option isn't always in the same slot.
-- ---------------------------------------------------------------------------
create or replace function pg_temp.seed_bank(p_slug text, p_rows jsonb) returns void language plpgsql as $$
declare v_track uuid; r jsonb; sft int; a jsonb; ans int; i int; newopts jsonb;
begin
  select id into v_track from public.career_tracks where slug = p_slug;
  for r in select * from jsonb_array_elements(p_rows) loop
    a := r -> 3; ans := (r ->> 4)::int; sft := floor(random() * 4)::int; newopts := '[]'::jsonb;
    for i in 0..3 loop newopts := newopts || jsonb_build_array(a -> (((i - sft) % 4 + 4) % 4)); end loop;
    insert into public.question_bank (career_track_id, difficulty, topic, prompt, options, correct_option, status, source)
    values (v_track, case r ->> 0 when 'e' then 'easy' when 'm' then 'medium' else 'hard' end::public.question_difficulty,
            r ->> 1, r ->> 2, newopts, (ans + sft) % 4, 'draft', 'ai-drafted')
    on conflict do nothing;
  end loop;
end $$;

select pg_temp.seed_bank('ai-ml-engineer', $j$[
 ["e","Python","Which Python library is mainly used for numerical arrays?",["NumPy","Flask","Requests","Pytest"],0],
 ["e","ML basics","Predicting house prices from features is an example of which task?",["Regression","Classification","Clustering","Dimensionality reduction"],0],
 ["e","ML basics","In supervised learning, the training data contains:",["Inputs and known labels","Only inputs","Only labels","No data"],0],
 ["e","Model evaluation","Why is data split into training and test sets?",["To measure performance on unseen data","To make training faster","To remove outliers","To increase the dataset size"],0],
 ["e","Model evaluation","Which metric is commonly used for regression?",["Mean squared error","Accuracy","Confusion matrix","Recall"],0],
 ["e","Neural networks","A weight in a neural network is:",["A learned parameter that scales an input","The number of layers","The dataset size","The learning rate"],0],
 ["m","Model evaluation","Training accuracy is 99% but test accuracy is 70%. This suggests:",["Overfitting","Underfitting","Perfect generalization","Too little training time"],0],
 ["m","Data preprocessing","Feature scaling matters most for which algorithm?",["k-nearest neighbors","Decision trees","Random forests","Naive Bayes on binary features"],0],
 ["m","Model evaluation","Only 1% of cases are positive. Which metric alone is most misleading?",["Accuracy","Precision","Recall","F1 score"],0],
 ["m","Neural networks","What is the purpose of a ReLU activation function?",["Introduce non-linearity","Normalize labels","Split data into batches","Reduce the number of layers"],0],
 ["m","ML basics","Which technique helps reduce overfitting?",["L2 regularization","Training longer with no validation","Removing the test set","Using fewer training examples"],0],
 ["m","Model evaluation","Precision is defined as:",["TP / (TP + FP)","TP / (TP + FN)","TN / (TN + FP)","(TP + TN) / total"],0],
 ["m","Data preprocessing","One-hot encoding is used to:",["Turn categorical values into binary columns","Scale numeric features","Fill missing values","Reduce image dimensions"],0],
 ["m","ML basics","k-means clustering is an example of:",["Unsupervised learning","Supervised learning","Reinforcement learning","Transfer learning"],0],
 ["m","Neural networks","Backpropagation is used to:",["Compute gradients of the loss with respect to weights","Choose the number of layers","Split the data","Encode labels"],0],
 ["m","Model evaluation","K-fold cross-validation helps to:",["Estimate performance more reliably","Increase the data size","Remove features","Speed up training"],0],
 ["h","Model evaluation","Which is an example of data leakage?",["Scaling with statistics computed on the whole dataset before splitting","Using a validation set","Shuffling the training data","Using dropout"],0],
 ["h","Neural networks","Vanishing gradients are most associated with:",["Deep networks using sigmoid or tanh activations","Very small datasets","Using ReLU","Large batch sizes"],0],
 ["h","ML basics","A high-variance model usually:",["Fits training data closely but generalizes poorly","Underfits both training and test data","Has high training error","Ignores the features"],0],
 ["h","Model evaluation","An AUC-ROC of 0.5 indicates:",["Ranking no better than random","A perfect classifier","Always predicting positive","An inverted classifier"],0],
 ["h","ML basics","Which loss is standard for multi-class classification with softmax outputs?",["Cross-entropy","Mean absolute error","Huber loss","Hinge loss only"],0],
 ["h","Neural networks","Batch normalization mainly helps by:",["Stabilizing and speeding up training","Increasing model depth","Removing the need for labels","Reducing dataset size"],0],
 ["h","Data preprocessing","Which is a reasonable response to a heavily imbalanced dataset?",["Class weighting or resampling","Dropping the minority class","Relying on accuracy alone","Training only on the majority class"],0],
 ["h","ML basics","Gradient descent with a learning rate that is far too large typically:",["Overshoots or diverges","Always converges faster","Never updates the weights","Guarantees the global minimum"],0]
]$j$::jsonb);

select pg_temp.seed_bank('software-development-engineer', $j$[
 ["e","Data structures","Which data structure follows last-in, first-out ordering?",["Stack","Queue","Heap","Graph"],0],
 ["e","Data structures","What is the time to read an array element by its index?",["O(1)","O(n)","O(log n)","O(n squared)"],0],
 ["e","APIs","Which HTTP method is intended to retrieve data without changing it?",["GET","POST","DELETE","PUT"],0],
 ["e","Programming","Which of these is a loop construct in most languages?",["for","if","return","import"],0],
 ["e","Version control","Which Git command records staged changes in history?",["git commit","git fetch","git clone","git status"],0],
 ["e","Debugging","A stack trace is most useful for:",["Seeing where an error occurred in the call chain","Speeding up the program","Formatting code","Encrypting data"],0],
 ["m","Algorithms","Binary search on a sorted array of n elements takes:",["O(log n)","O(n)","O(n log n)","O(1)"],0],
 ["m","Data structures","Which structure is the natural choice for a first-in, first-out task queue?",["Queue","Stack","Binary tree","Hash set"],0],
 ["m","Data structures","Average-case lookup time in a hash map is:",["O(1)","O(n)","O(log n)","O(n log n)"],0],
 ["m","Software design","The single responsibility principle says a class should:",["Have only one reason to change","Have only one method","Never use inheritance","Be final"],0],
 ["m","APIs","HTTP status 404 means:",["Resource not found","Server error","Unauthorized","Created"],0],
 ["m","Algorithms","Which traversal of a graph or tree uses a queue?",["Breadth-first search","Recursive depth-first search","In-order traversal","Post-order traversal"],0],
 ["m","Programming","A recursive function must have:",["A base case","A global variable","A loop","A class"],0],
 ["m","Databases","An index on a database column mainly:",["Speeds up lookups","Reduces disk usage","Prevents all duplicates","Encrypts the column"],0],
 ["m","Debugging","A function crashes only on an empty list. The best first step is to:",["Reproduce it with an empty list and read the error","Rewrite the whole function","Ignore it","Add comments"],0],
 ["m","Algorithms","The worst-case time complexity of quicksort is:",["O(n squared)","O(n log n)","O(n)","O(log n)"],0],
 ["h","Algorithms","Which sort is stable and O(n log n) in the worst case?",["Merge sort","Quicksort","Heap sort","Selection sort"],0],
 ["h","Algorithms","Dijkstra's algorithm requires edge weights to be:",["Non-negative","Negative only","Integers only","All equal"],0],
 ["h","Software design","Dependency injection mainly helps with:",["Loose coupling and easier testing","Faster compilation","Smaller binaries","Avoiding interfaces"],0],
 ["h","Concurrency","A race condition occurs when:",["The outcome depends on unsynchronized timing of threads","A thread finishes early","Memory runs out","A loop never ends"],0],
 ["h","Algorithms","The call-stack space used by recursive depth-first search on a tree of height h is:",["O(h)","O(1)","O(n squared)","Always O(2 to the power h)"],0],
 ["h","Databases","Reading data that another transaction has not yet committed is called a:",["Dirty read","Deadlock","Phantom index","Lost update only"],0],
 ["h","APIs","Which HTTP method is idempotent and replaces a resource?",["PUT","POST","CONNECT","TRACE"],0],
 ["h","Data structures","The amortized cost of appending to a doubling dynamic array is:",["O(1)","O(n)","O(log n)","O(n log n)"],0]
]$j$::jsonb);

select pg_temp.seed_bank('data-science', $j$[
 ["e","Statistics","The average of a set of numbers is called the:",["Mean","Mode","Range","Variance"],0],
 ["e","SQL","Which SQL statement retrieves rows from a table?",["SELECT","INSERT","DROP","ALTER"],0],
 ["e","Data visualization","A histogram shows:",["The distribution of a numeric variable","Only relationships between categories","Only a time trend","A map"],0],
 ["e","Python","Which Python library is widely used for data frames?",["pandas","Django","Tkinter","Flask"],0],
 ["e","Statistics","The median is:",["The middle value of sorted data","The most frequent value","The sum divided by n","The largest value"],0],
 ["e","Data analysis","Missing values in a dataset are often shown as:",["NaN or null","Zero always","Infinity","Negative one always"],0],
 ["m","Statistics","Which measure of center is least affected by outliers?",["Median","Mean","Range","Standard deviation"],0],
 ["m","SQL","Which clause filters groups after aggregation?",["HAVING","WHERE","ORDER BY","LIMIT"],0],
 ["m","Statistics","A p-value of 0.03 most directly means:",["If the null were true, results this extreme would occur about 3% of the time","There is a 3% chance the null is true","The effect size is 3%","The test is 97% accurate"],0],
 ["m","Data visualization","Which chart best shows the relationship between two continuous variables?",["Scatter plot","Pie chart","Stacked bar of counts","Donut chart"],0],
 ["m","Experimentation","Why assign users randomly to groups in an A/B test?",["To balance other factors so differences can be attributed to the change","To make the test faster","To guarantee significance","To avoid needing a sample size"],0],
 ["m","Statistics","A correlation of +1 between two variables means:",["A perfect positive linear relationship","Causation","No relationship","They are identical in scale"],0],
 ["m","SQL","Which join returns all rows from the left table plus matching rows from the right?",["LEFT JOIN","INNER JOIN","CROSS JOIN","SELF JOIN only"],0],
 ["m","Predictive modelling","Which metric suits a regression model?",["RMSE","Accuracy","F1 score","AUC"],0],
 ["m","Statistics","Standard deviation measures:",["The spread of data around the mean","The center of the data","The number of samples","Skewness only"],0],
 ["m","Data analysis","A sensible first step with a new dataset is to:",["Explore distributions, missing values, and types","Train a deep network immediately","Delete all outliers","Normalize without looking"],0],
 ["h","Statistics","Increasing the sample size generally:",["Reduces the standard error of the mean","Always increases bias","Makes the data normal","Removes confounding"],0],
 ["h","Experimentation","Running many hypothesis tests without correction mainly risks:",["Inflated false positives","Lower power only","Biased sampling only","Data leakage"],0],
 ["h","Predictive modelling","Overfitting in a regression model looks like:",["Low training error but high error on new data","High error on both training and new data","Zero residuals on test data","All coefficients equal to zero"],0],
 ["h","SQL","A window function such as ROW_NUMBER() OVER (...) is used to:",["Compute values across related rows without collapsing them","Delete duplicates automatically","Create indexes","Lock rows"],0],
 ["h","Statistics","Simpson's paradox is when:",["A trend in subgroups reverses when the groups are combined","Variance equals the mean","Two tests agree","The sample is too small"],0],
 ["h","Statistics","A Type I error is:",["Rejecting a true null hypothesis","Failing to reject a false null hypothesis","Choosing the wrong test","Using too few samples"],0],
 ["h","Predictive modelling","L1 regularization (lasso) can:",["Shrink some coefficients exactly to zero","Always increase model variance","Remove the need for validation","Turn regression into classification"],0],
 ["h","Data analysis","Survivorship bias arises when:",["Analysis includes only cases that passed a selection process","The data is too large","Variables are correlated","The sample is random"],0]
]$j$::jsonb);

select pg_temp.seed_bank('vlsi-engineer', $j$[
 ["e","Digital electronics","A NAND gate outputs 0 when:",["All inputs are 1","Any input is 1","All inputs are 0","Any input is 0"],0],
 ["e","Digital electronics","The binary number 1010 equals which decimal number?",["10","12","8","5"],0],
 ["e","CMOS fundamentals","In CMOS logic, the pull-up network typically uses:",["PMOS transistors","NMOS transistors","BJTs","Diodes"],0],
 ["e","Digital electronics","A flip-flop stores:",["One bit","One byte","One word","Nothing"],0],
 ["e","Verilog","Which keyword starts a module definition in Verilog?",["module","class","def","func"],0],
 ["e","Digital electronics","An inverter with input 0 outputs:",["1","0","High impedance","Undefined"],0],
 ["m","Digital electronics","Which gate is a universal gate?",["NAND","AND","OR","XOR"],0],
 ["m","Verilog","Edge-triggered sequential logic is typically described with:",["always @(posedge clk)","assign","initial only","parameter"],0],
 ["m","Digital design","Setup time of a flip-flop is the time data must be stable:",["Before the clock edge","After the clock edge","Only during reset","Between clocks"],0],
 ["m","Digital design","How many select lines does a 2-to-1 multiplexer have?",["1","2","3","0"],0],
 ["m","Verification","The main goal of functional verification is to:",["Confirm the design behaves as specified","Reduce chip area","Raise the clock frequency","Choose a process node"],0],
 ["m","Digital design","Hold time is the time data must remain stable:",["After the clock edge","Before the clock edge","Only at reset","Never"],0],
 ["m","CMOS fundamentals","Static power in CMOS mainly comes from:",["Leakage current","Switching only","The clock only","Wire resistance only"],0],
 ["m","Digital electronics","How many flip-flops does a 4-bit counter need?",["4","2","8","16"],0],
 ["m","Verilog","Which assignment style is normally used for combinational logic inside always @(*)?",["Blocking (=)","Non-blocking (<=) only","force","deassign"],0],
 ["m","Digital design","A state machine whose outputs depend only on the current state is a:",["Moore machine","Mealy machine","Johnson counter","Latch"],0],
 ["h","Digital design","Metastability is most associated with:",["Violating setup or hold times, such as in clock domain crossing","Using too many gates","Low supply voltage only","Large fanout only"],0],
 ["h","Digital design","A common way to pass a single-bit signal between clock domains is:",["A two-flip-flop synchronizer","A direct wire","A combinational loop","Raising the clock frequency"],0],
 ["h","CMOS fundamentals","Dynamic power is proportional to the supply voltage:",["Squared","Linearly only","Inversely","Not at all"],0],
 ["h","Digital design","The critical path determines:",["The maximum clock frequency","The minimum area","Static power only","The number of pins"],0],
 ["h","Verilog","A latch is unintentionally inferred in a combinational always block when:",["Not all branches assign the output","All branches assign the output","Non-blocking assignments are used","A default case exists"],0],
 ["h","CMOS fundamentals","Channel-length modulation causes:",["Drain current to rise slightly with Vds in saturation","Zero current","Threshold voltage to become zero","Gate leakage only"],0],
 ["h","Digital design","Pipelining a datapath generally:",["Increases throughput at the cost of latency and registers","Always lowers the clock frequency","Removes hold violations","Halves the area"],0],
 ["h","Verification","100% code coverage means:",["All lines or branches ran, not that the design is fully verified","The design has no bugs","All specifications are met","Timing is closed"],0]
]$j$::jsonb);

select pg_temp.seed_bank('cybersecurity-engineer', $j$[
 ["e","Security concepts","The CIA triad stands for:",["Confidentiality, Integrity, Availability","Control, Identity, Access","Cryptography, Isolation, Authentication","Capture, Inspect, Act"],0],
 ["e","Networking","Which protocol is used for secure web browsing?",["HTTPS","FTP","Telnet","SMTP"],0],
 ["e","Security concepts","A strong password should be:",["Long and unique","Short and memorable","The same on every site","A dictionary word"],0],
 ["e","Networking","An IP address identifies:",["A device on a network","A website's owner","A file","A password"],0],
 ["e","Security concepts","Phishing is:",["Tricking people into revealing information with fake messages","A network speed test","A type of encryption","A backup method"],0],
 ["e","Operating systems","Which Linux command lists files?",["ls","cd","rm","chmod"],0],
 ["m","Networking","Which transport protocol is reliable and connection-oriented?",["TCP","UDP","ICMP","ARP"],0],
 ["m","Secure coding","The best defence against SQL injection is:",["Parameterized queries","Hiding error messages only","Longer passwords","Blocking the word SELECT"],0],
 ["m","Operating systems","The Linux permissions rwx------ mean:",["The owner has full access and others have none","Everyone has full access","The owner can only read","Only the group has full access"],0],
 ["m","Security concepts","Two-factor authentication adds:",["A second, different proof of identity","A second password of the same kind","Disk encryption","A firewall"],0],
 ["m","Incident response","The first priority in an active incident is to:",["Contain it while preserving evidence","Assign blame","Delete the logs","Announce it publicly at once"],0],
 ["m","Networking","A firewall primarily:",["Filters network traffic by rules","Encrypts files","Fixes typos","Stores passwords"],0],
 ["m","Secure coding","Cross-site scripting (XSS) involves:",["Injecting scripts into pages that other users view","Overloading a server","Guessing passwords","Stealing hardware"],0],
 ["m","Vulnerability assessment","A vulnerability scan typically:",["Identifies known weaknesses in systems","Fixes all bugs automatically","Encrypts traffic","Blocks all attacks"],0],
 ["m","Security concepts","Hashing differs from encryption because hashing is:",["One-way","Reversible with a key","Always symmetric","Only used for images"],0],
 ["m","Networking","DNS translates:",["Domain names into IP addresses","IP addresses into MAC addresses","Passwords into hashes","Ports into protocols"],0],
 ["h","Security concepts","Why are passwords salted before hashing?",["To defeat precomputed rainbow-table attacks","To make hashing reversible","To shorten hashes","To speed up login"],0],
 ["h","Networking","A man-in-the-middle attack on HTTPS is mainly mitigated by:",["Certificate validation","Using HTTP instead","Larger packets","Open Wi-Fi"],0],
 ["h","Secure coding","Cross-site request forgery (CSRF) is commonly prevented with:",["Anti-forgery tokens","Longer URLs","Image compression","Port knocking"],0],
 ["h","Operating systems","Which pair makes stack buffer-overflow exploits harder?",["ASLR and stack canaries","Disabling the firewall","Longer variable names","More RAM"],0],
 ["h","Security concepts","The principle of least privilege means:",["Giving users only the access their tasks need","Making everyone an administrator","Removing all passwords","Sharing one account"],0],
 ["h","Vulnerability assessment","CVSS is used to:",["Rate the severity of vulnerabilities","Encrypt traffic","Scan ports","Generate keys"],0],
 ["h","Incident response","Which source best helps trace lateral movement in a Windows network?",["Authentication and event logs","Printer logs only","Screensaver settings","Browser bookmarks"],0],
 ["h","Networking","Which attack floods a server with traffic from many sources?",["DDoS","Phishing","SQL injection","Shoulder surfing"],0]
]$j$::jsonb);
