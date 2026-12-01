-- Hiriza Phase 2: assessments (online assessment + AI interview).
--
-- Design rules enforced here, in the database:
--  * Students can read their own sessions, answers and results, and nothing else.
--  * Students cannot write sessions, results, or scores directly. They call start/save/submit functions.
--  * Answer keys are not readable by any client role.
--  * The AI interview score is written only by the service role (the Edge Function), never by a student.
--  * Cooldown, "pass the online assessment first", and eligibility are decided here, once.
--  * Simulated (demo) results never count toward eligibility.

create type public.assessment_kind   as enum ('oa', 'ai_interview');
create type public.assessment_status as enum ('in_progress', 'submitted', 'scoring', 'scored', 'failed');

-- ---------------------------------------------------------------------------
-- Content
-- ---------------------------------------------------------------------------
create table public.assessment_templates (
  id              uuid primary key default gen_random_uuid(),
  career_track_id uuid not null references public.career_tracks (id),
  kind            public.assessment_kind not null,
  title           text not null,
  instructions    text not null,
  rubric_version  text not null default 'v1',
  is_active       boolean not null default true,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  unique (career_track_id, kind)
);
create trigger assessment_templates_updated_at before update on public.assessment_templates
  for each row execute function public.set_updated_at();

create table public.assessment_questions (
  id          uuid primary key default gen_random_uuid(),
  template_id uuid not null references public.assessment_templates (id) on delete cascade,
  position    int  not null check (position > 0),
  prompt      text not null,
  category    text not null,
  -- Multiple choice: a JSON array of 2 to 6 strings. Null for open-ended interview questions.
  options     jsonb check (options is null or (jsonb_typeof(options) = 'array' and jsonb_array_length(options) between 2 and 6)),
  unique (template_id, position)
);

-- Correct answers live apart from the questions so they can never be selected by a student.
create table public.assessment_answer_keys (
  question_id    uuid primary key references public.assessment_questions (id) on delete cascade,
  correct_option int  not null check (correct_option >= 0)
);

-- ---------------------------------------------------------------------------
-- Student activity
-- ---------------------------------------------------------------------------
create table public.assessment_sessions (
  id           uuid primary key default gen_random_uuid(),
  student_id   uuid not null references public.profiles (id) on delete cascade,
  template_id  uuid not null references public.assessment_templates (id),
  status       public.assessment_status not null default 'in_progress',
  started_at   timestamptz not null default now(),
  submitted_at timestamptz
);
-- At most one open attempt per student per assessment (also protects against double-clicks).
create unique index assessment_one_open_session on public.assessment_sessions (student_id, template_id)
  where status = 'in_progress';
create index assessment_sessions_student on public.assessment_sessions (student_id, started_at desc);

create table public.assessment_answers (
  id              uuid primary key default gen_random_uuid(),
  session_id      uuid not null references public.assessment_sessions (id) on delete cascade,
  question_id     uuid not null references public.assessment_questions (id),
  selected_option int  check (selected_option is null or selected_option >= 0),
  answer_text     text check (answer_text is null or char_length(answer_text) <= 4000),
  updated_at      timestamptz not null default now(),
  unique (session_id, question_id)
);

create table public.assessment_results (
  id               uuid primary key default gen_random_uuid(),
  session_id       uuid not null unique references public.assessment_sessions (id) on delete cascade,
  student_id       uuid not null references public.profiles (id) on delete cascade,
  score            numeric(5, 2) not null check (score between 0 and 100),
  dimension_scores jsonb not null default '{}'::jsonb,
  feedback         text,
  rubric_version   text not null,
  provider         text not null,                 -- 'auto-graded' | 'anthropic' | 'demo'
  is_demo          boolean not null default false,
  created_at       timestamptz not null default now()
);
create index assessment_results_student on public.assessment_results (student_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Settings (administrator-controlled, audited through admin_set_setting)
-- ---------------------------------------------------------------------------
insert into public.platform_settings (key, value, description) values
  ('assessment_cooldown_days', '7'::jsonb,  'Days a student must wait after a scored attempt before retaking the same assessment. Development default.'),
  ('oa_pass_mark',            '60'::jsonb, 'Minimum online-assessment score (0-100) needed before the AI interview unlocks. Development default.')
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
    if n < 0 or n > 100 then
      raise exception '% must be between 0 and 100', p_key using errcode = '22023';
    end if;
  elsif p_key = 'assessment_cooldown_days' then
    if n < 0 or n > 60 or n <> floor(n) then
      raise exception 'assessment_cooldown_days must be a whole number from 0 to 60' using errcode = '22023';
    end if;
  else
    raise exception 'unknown setting' using errcode = '22023';
  end if;

  select value into old_value from public.platform_settings where key = p_key;

  insert into public.platform_settings (key, value, updated_by, updated_at)
  values (p_key, p_value, auth.uid(), now())
  on conflict (key) do update
    set value = excluded.value, updated_by = excluded.updated_by, updated_at = excluded.updated_at;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'setting.updated', 'platform_settings', p_key,
          jsonb_build_object('old', old_value, 'new', p_value));
end $$;

create or replace function public.get_setting_number(p_key text, p_default numeric)
returns numeric language sql stable security definer set search_path = public as $$
  select coalesce((select (value #>> '{}')::numeric from public.platform_settings where key = p_key), p_default)
$$;

-- ---------------------------------------------------------------------------
-- The one place that decides whether a student may begin an assessment.
-- Returns NULL when allowed, otherwise a message that is safe to show to the student.
-- ---------------------------------------------------------------------------
create or replace function public.assessment_block_reason(p_student uuid, p_template_id uuid)
returns text language plpgsql stable security definer set search_path = public as $$
declare
  t public.assessment_templates;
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

  -- An open attempt can always be resumed.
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

-- ---------------------------------------------------------------------------
-- Student-facing functions
-- ---------------------------------------------------------------------------
create or replace function public.start_assessment(p_template_id uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_reason text;
  v_sid uuid;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  v_reason := public.assessment_block_reason(auth.uid(), p_template_id);
  if v_reason is not null then
    raise exception '%', v_reason using errcode = 'GZ001';
  end if;

  select id into v_sid from public.assessment_sessions
   where student_id = auth.uid() and template_id = p_template_id and status = 'in_progress';
  if found then return v_sid; end if;

  insert into public.assessment_sessions (student_id, template_id) values (auth.uid(), p_template_id)
  returning id into v_sid;
  return v_sid;
end $$;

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

-- Submit an attempt. Online assessments are auto-graded right here from the hidden answer keys.
-- AI interviews move to 'submitted' and are scored by the Edge Function.
create or replace function public.submit_assessment(p_session_id uuid)
returns public.assessment_status language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  t public.assessment_templates;
  v_total int;
  v_answered int;
  v_correct int;
  v_dims jsonb;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select * into s from public.assessment_sessions where id = p_session_id and student_id = auth.uid() for update;
  if not found then raise exception 'session not found' using errcode = 'GZ001'; end if;
  if s.status <> 'in_progress' then raise exception 'This attempt has already been submitted.' using errcode = 'GZ001'; end if;

  select * into t from public.assessment_templates where id = s.template_id;

  select count(*) into v_total from public.assessment_questions where template_id = s.template_id;
  select count(*) into v_answered from public.assessment_answers where session_id = s.id;
  if v_answered < v_total then
    raise exception 'Answer every question before submitting (% of % answered).', v_answered, v_total using errcode = 'GZ001';
  end if;

  if t.kind = 'oa' then
    select count(*) into v_correct
      from public.assessment_answers a
      join public.assessment_answer_keys k on k.question_id = a.question_id
     where a.session_id = s.id and a.selected_option = k.correct_option;

    select coalesce(jsonb_object_agg(category, pct), '{}'::jsonb) into v_dims from (
      select q.category, round(100.0 * count(*) filter (where a.selected_option = k.correct_option) / count(*), 1) as pct
        from public.assessment_answers a
        join public.assessment_questions q on q.id = a.question_id
        join public.assessment_answer_keys k on k.question_id = a.question_id
       where a.session_id = s.id
       group by q.category
    ) d;

    update public.assessment_sessions set status = 'scored', submitted_at = now() where id = s.id;
    insert into public.assessment_results (session_id, student_id, score, dimension_scores, feedback, rubric_version, provider, is_demo)
    values (s.id, s.student_id, round(100.0 * v_correct / v_total, 2), v_dims,
            v_correct || ' of ' || v_total || ' correct.', t.rubric_version, 'auto-graded', false);
    return 'scored';
  end if;

  update public.assessment_sessions set status = 'submitted', submitted_at = now() where id = s.id;
  return 'submitted';
end $$;

-- Eligibility for a human interview, decided only here. Simulated results never count.
create or replace function public.get_my_eligibility()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_threshold numeric := public.get_setting_number('ai_eligibility_threshold', 70);
  v_best numeric;
  v_demo boolean;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select max(r.score) into v_best
    from public.assessment_results r
    join public.assessment_sessions s on s.id = r.session_id
    join public.assessment_templates t on t.id = s.template_id
   where r.student_id = auth.uid() and t.kind = 'ai_interview' and not r.is_demo;

  select exists (
    select 1 from public.assessment_results r
      join public.assessment_sessions s on s.id = r.session_id
      join public.assessment_templates t on t.id = s.template_id
     where r.student_id = auth.uid() and t.kind = 'ai_interview' and r.is_demo
  ) into v_demo;

  return jsonb_build_object(
    'state', case when v_best is null then 'pending' when v_best >= v_threshold then 'eligible' else 'not_yet' end,
    'best_ai_score', v_best,
    'threshold', v_threshold,
    'only_simulated_results', v_best is null and v_demo
  );
end $$;

-- What the student sees on the assessments page: one row per assessment for their track.
create or replace function public.list_my_assessments()
returns table (
  template_id uuid, kind public.assessment_kind, title text, instructions text,
  question_count int, open_session_id uuid, blocked_reason text
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select t.id, t.kind, t.title, t.instructions,
           (select count(*)::int from public.assessment_questions q where q.template_id = t.id),
           (select s.id from public.assessment_sessions s
             where s.student_id = auth.uid() and s.template_id = t.id and s.status = 'in_progress'),
           public.assessment_block_reason(auth.uid(), t.id)
      from public.assessment_templates t
      join public.student_profiles sp on sp.career_track_id = t.career_track_id
     where sp.user_id = auth.uid() and t.is_active
     order by t.kind;   -- 'oa' sorts before 'ai_interview' because of the enum order
end $$;

-- ---------------------------------------------------------------------------
-- Service-role-only functions used by the scoring Edge Function.
-- ---------------------------------------------------------------------------
-- Atomically claim an AI interview for scoring. Returns true for exactly one caller.
create or replace function public.begin_scoring(p_session_id uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.assessment_sessions set status = 'scoring'
   where id = p_session_id and status in ('submitted', 'failed');
  get diagnostics n = row_count;
  return n = 1;
end $$;

create or replace function public.mark_scoring_failed(p_session_id uuid)
returns void language sql security definer set search_path = public as $$
  update public.assessment_sessions set status = 'failed' where id = p_session_id and status = 'scoring';
$$;

create or replace function public.record_ai_result(
  p_session_id uuid, p_score numeric, p_dims jsonb, p_feedback text,
  p_rubric text, p_provider text, p_is_demo boolean
) returns void language plpgsql security definer set search_path = public as $$
declare s public.assessment_sessions;
begin
  select * into s from public.assessment_sessions where id = p_session_id for update;
  if not found or s.status <> 'scoring' then
    raise exception 'session is not awaiting a score' using errcode = '22023';
  end if;
  if p_score is null or p_score < 0 or p_score > 100 then
    raise exception 'score out of range' using errcode = '22023';
  end if;
  if p_provider not in ('anthropic', 'demo') then
    raise exception 'unknown provider' using errcode = '22023';
  end if;
  -- A result from the demo provider is always flagged as simulated, whatever the caller says.
  insert into public.assessment_results (session_id, student_id, score, dimension_scores, feedback, rubric_version, provider, is_demo)
  values (s.id, s.student_id, p_score, coalesce(p_dims, '{}'::jsonb), p_feedback, p_rubric, p_provider, p_provider = 'demo');
  update public.assessment_sessions set status = 'scored' where id = s.id;
end $$;

-- ---------------------------------------------------------------------------
-- Privileges and Row Level Security
-- ---------------------------------------------------------------------------
revoke all on public.assessment_templates, public.assessment_questions, public.assessment_answer_keys,
              public.assessment_sessions, public.assessment_answers, public.assessment_results
  from anon, authenticated;
grant select on public.assessment_templates, public.assessment_questions,
                public.assessment_sessions, public.assessment_answers, public.assessment_results
  to authenticated;

alter table public.assessment_templates   enable row level security;
alter table public.assessment_questions   enable row level security;
alter table public.assessment_answer_keys enable row level security;   -- no policies: unreadable by clients
alter table public.assessment_sessions    enable row level security;
alter table public.assessment_answers     enable row level security;
alter table public.assessment_results     enable row level security;

create policy templates_select on public.assessment_templates for select
  using ((is_active and public.is_active_student()) or public.is_admin());

-- Questions are visible only once the student has an attempt on that assessment.
create policy questions_select_own on public.assessment_questions for select
  using (exists (select 1 from public.assessment_sessions s
                  where s.template_id = assessment_questions.template_id and s.student_id = auth.uid()));
create policy questions_select_admin on public.assessment_questions for select using (public.is_admin());

create policy sessions_select_own   on public.assessment_sessions for select using (student_id = auth.uid());
create policy sessions_select_admin on public.assessment_sessions for select using (public.is_admin());

create policy answers_select_own on public.assessment_answers for select
  using (exists (select 1 from public.assessment_sessions s where s.id = session_id and s.student_id = auth.uid()));

create policy results_select_own   on public.assessment_results for select using (student_id = auth.uid());
create policy results_select_admin on public.assessment_results for select using (public.is_admin());

revoke execute on function
  public.assessment_block_reason(uuid, uuid), public.get_setting_number(text, numeric),
  public.start_assessment(uuid), public.save_answer(uuid, uuid, int, text), public.submit_assessment(uuid),
  public.get_my_eligibility(), public.list_my_assessments(),
  public.begin_scoring(uuid), public.mark_scoring_failed(uuid),
  public.record_ai_result(uuid, numeric, jsonb, text, text, text, boolean)
  from public, anon, authenticated;
grant execute on function
  public.start_assessment(uuid), public.save_answer(uuid, uuid, int, text), public.submit_assessment(uuid),
  public.get_my_eligibility(), public.list_my_assessments()
  to authenticated;
-- The two helpers below are called by other security-definer functions only.
-- Only the trusted service role may claim, fail, or record an AI score.
grant execute on function
  public.begin_scoring(uuid), public.mark_scoring_failed(uuid),
  public.record_ai_result(uuid, numeric, jsonb, text, text, text, boolean)
  to service_role;

-- ---------------------------------------------------------------------------
-- DEVELOPMENT SEED CONTENT. Replace with reviewed question sets before any real pilot.
-- 5 multiple-choice questions and 3 interview questions per track.
-- ---------------------------------------------------------------------------
create or replace function pg_temp.seed_track(p_slug text, p_mcq jsonb, p_open jsonb)
returns void language plpgsql as $$
declare
  v_track uuid;
  v_oa uuid;
  v_ai uuid;
  v_qid uuid;
  m jsonb;
  o jsonb;
  i int := 0;
begin
  select id into v_track from public.career_tracks where slug = p_slug;

  insert into public.assessment_templates (career_track_id, kind, title, instructions)
  values (v_track, 'oa', 'Online assessment',
          'Multiple-choice questions, graded automatically. Answer every question, then submit. Your answers can’t be changed after you submit.')
  returning id into v_oa;

  insert into public.assessment_templates (career_track_id, kind, title, instructions)
  values (v_track, 'ai_interview', 'AI interview',
          'This interview is run and evaluated by AI, not by a person. Answer each question in your own words. An AI model scores your answers against a rubric. The result is an assessment of these answers only, not proof of everything you can do.')
  returning id into v_ai;

  for m in select * from jsonb_array_elements(p_mcq) loop
    i := i + 1;
    insert into public.assessment_questions (template_id, position, prompt, category, options)
    values (v_oa, i, m->>'q', m->>'cat', m->'opts') returning id into v_qid;
    insert into public.assessment_answer_keys (question_id, correct_option) values (v_qid, (m->>'ans')::int);
  end loop;

  i := 0;
  for o in select * from jsonb_array_elements(p_open) loop
    i := i + 1;
    insert into public.assessment_questions (template_id, position, prompt, category)
    values (v_ai, i, o->>'q', o->>'cat');
  end loop;
end $$;

select pg_temp.seed_track('ai-ml-engineer',
  $j$[
   {"q":"A model scores 99% accuracy on training data but 70% on unseen test data. What is the most likely problem?","cat":"Model evaluation","opts":["Underfitting","Overfitting","Too much regularization","A learning rate that is too small"],"ans":1},
   {"q":"Which step is commonly applied before training a distance-based model such as k-NN when features are on very different scales?","cat":"Data preprocessing","opts":["One-hot encoding","Feature scaling (standardization or normalization)","Dropout","Early stopping"],"ans":1},
   {"q":"Only 1% of cases in a binary classification problem are positive. Which metric is most misleading when used alone?","cat":"Model evaluation","opts":["Precision","Recall","Accuracy","F1 score"],"ans":2},
   {"q":"What is the main purpose of an activation function such as ReLU in a neural network?","cat":"Neural networks","opts":["To introduce non-linearity so the network can learn complex patterns","To normalize the labels","To split data into batches","To reduce the number of layers"],"ans":0},
   {"q":"Which Python library is primarily used for numerical arrays and vectorized operations?","cat":"Python","opts":["NumPy","Flask","Requests","Pytest"],"ans":0}
  ]$j$::jsonb,
  $j$[
   {"q":"Explain the difference between overfitting and underfitting, and describe two ways to reduce overfitting.","cat":"Technical knowledge"},
   {"q":"You receive a dataset with many missing values and several categorical columns. Describe how you would prepare it for a model.","cat":"Problem-solving"},
   {"q":"Describe a machine learning project you worked on. What was your role, and what would you improve if you did it again?","cat":"Communication"}
  ]$j$::jsonb);

select pg_temp.seed_track('software-development-engineer',
  $j$[
   {"q":"What is the time complexity of binary search on a sorted array of n elements?","cat":"Data structures and algorithms","opts":["O(n)","O(log n)","O(n log n)","O(1)"],"ans":1},
   {"q":"Which data structure follows last-in, first-out ordering?","cat":"Data structures and algorithms","opts":["Queue","Stack","Heap","Linked list"],"ans":1},
   {"q":"Which HTTP method is intended to retrieve a resource without changing it?","cat":"APIs","opts":["POST","GET","PATCH","PUT"],"ans":1},
   {"q":"A function works for most inputs but crashes on an empty list. What is the best first debugging step?","cat":"Debugging","opts":["Rewrite the whole function","Reproduce the failure with an empty list and read the error and stack trace","Ignore it because empty lists are rare","Add more comments"],"ans":1},
   {"q":"Which principle says a class should have only one reason to change?","cat":"Software design","opts":["Open/closed principle","Single responsibility principle","Liskov substitution principle","Dependency inversion principle"],"ans":1}
  ]$j$::jsonb,
  $j$[
   {"q":"Explain how a hash map works and what the typical time complexity of a lookup is. When can it degrade?","cat":"Technical knowledge"},
   {"q":"A web page loads slowly. Walk through how you would find the cause and fix it.","cat":"Problem-solving"},
   {"q":"Describe a software project you built. What was your role, and what design decision would you change?","cat":"Communication"}
  ]$j$::jsonb);

select pg_temp.seed_track('data-science',
  $j$[
   {"q":"Which measure of center is least affected by extreme outliers?","cat":"Statistics","opts":["Mean","Median","Range","Standard deviation"],"ans":1},
   {"q":"Which SQL clause filters groups after aggregation?","cat":"SQL","opts":["WHERE","HAVING","ORDER BY","LIMIT"],"ans":1},
   {"q":"A hypothesis test returns a p-value of 0.03. What does that most directly mean?","cat":"Statistics","opts":["There is a 3% chance the null hypothesis is true","If the null hypothesis were true, results this extreme would occur about 3% of the time","The effect size is 3%","The test is 97% accurate"],"ans":1},
   {"q":"Which chart is best suited to show the relationship between two continuous variables?","cat":"Data visualization","opts":["Pie chart","Scatter plot","Bar chart of category counts","Stacked area chart"],"ans":1},
   {"q":"In an A/B test, why is random assignment of users to groups important?","cat":"Experimentation","opts":["It makes the test run faster","It balances other factors across groups so differences can be attributed to the change","It guarantees a significant result","It removes the need for a sample size"],"ans":1}
  ]$j$::jsonb,
  $j$[
   {"q":"Explain the difference between correlation and causation, with an example.","cat":"Technical knowledge"},
   {"q":"A manager asks why monthly sales dropped. How would you investigate using data?","cat":"Problem-solving"},
   {"q":"Describe a data project you worked on. What question did you answer, and how did you communicate the result?","cat":"Communication"}
  ]$j$::jsonb);

select pg_temp.seed_track('vlsi-engineer',
  $j$[
   {"q":"In CMOS logic, which transistor type is typically used in the pull-up network?","cat":"CMOS fundamentals","opts":["NMOS","PMOS","BJT","JFET"],"ans":1},
   {"q":"Which gate is a universal gate, meaning any logic function can be built from it alone?","cat":"Digital electronics","opts":["AND","OR","NAND","XOR"],"ans":2},
   {"q":"In Verilog, which construct is typically used to describe edge-triggered sequential logic?","cat":"Verilog/SystemVerilog","opts":["assign statement","always @(posedge clk) block","wire declaration","parameter"],"ans":1},
   {"q":"What does setup time mean for a flip-flop?","cat":"Digital design","opts":["How long data must be stable after the clock edge","How long data must be stable before the clock edge","How long the clock takes to rise","The time between two clock edges"],"ans":1},
   {"q":"What is the main goal of functional verification of a design?","cat":"Verification fundamentals","opts":["To reduce chip area","To confirm the design behaves according to its specification","To raise the clock frequency","To choose a fabrication process"],"ans":1}
  ]$j$::jsonb,
  $j$[
   {"q":"Explain the difference between combinational and sequential logic, with one example of each.","cat":"Technical knowledge"},
   {"q":"A design fails timing because of setup violations. What steps would you take to find and resolve them?","cat":"Problem-solving"},
   {"q":"Describe a digital design or hardware project you worked on. What was your role, and what would you improve?","cat":"Communication"}
  ]$j$::jsonb);

select pg_temp.seed_track('cybersecurity-engineer',
  $j$[
   {"q":"Which transport-layer protocol provides reliable, connection-oriented delivery?","cat":"Networking","opts":["UDP","TCP","ICMP","ARP"],"ans":1},
   {"q":"The CIA triad in information security stands for:","cat":"Security concepts","opts":["Confidentiality, Integrity, Availability","Control, Identity, Access","Cryptography, Isolation, Authentication","Capture, Inspect, Act"],"ans":0},
   {"q":"Which approach most directly prevents SQL injection in application code?","cat":"Secure coding","opts":["Hiding database error messages only","Using parameterized queries (prepared statements)","Requiring longer passwords","Blocking the word SELECT in inputs"],"ans":1},
   {"q":"On Linux, which permission string gives the owner read, write, and execute access and gives no access to anyone else?","cat":"Operating-system fundamentals","opts":["rwxr-xr-x","rwx------","rw-rw-rw-","r--r--r--"],"ans":1},
   {"q":"During an active security incident, what is the first priority?","cat":"Incident-response fundamentals","opts":["Find someone to blame","Contain the incident to limit damage while preserving evidence","Delete all logs","Announce it publicly at once"],"ans":1}
  ]$j$::jsonb,
  $j$[
   {"q":"Explain the difference between symmetric and asymmetric encryption, and where each is typically used.","cat":"Technical knowledge"},
   {"q":"You suspect a web login page is vulnerable to attack. How would you assess it and report it responsibly?","cat":"Problem-solving"},
   {"q":"Describe a security project, lab, or competition you took part in. What was your role, and what did you learn?","cat":"Communication"}
  ]$j$::jsonb);
