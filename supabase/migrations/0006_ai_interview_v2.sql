-- Hiriza Phase 2d: AI interview v2 (adaptive, turn-by-turn).
--  * The interview is a transcript of turns: the AI interviewer asks one question, the candidate answers, repeat.
--  * The server (not the AI, and not the browser) decides the stage and when the interview is over.
--  * Every turn is written by trusted server code. Students can read their own transcript and nothing else.
--  * Starting an AI interview records the student's consent to the data notice.
--  * A time limit is enforced by the server; expired interviews are closed automatically.
--  * The official result and the analysis report are written only by the service role.
-- The old fixed-question interview functions are removed.

-- ---------------------------------------------------------------------------
-- Transcript
-- ---------------------------------------------------------------------------
create table public.ai_interview_turns (
  id         uuid primary key default gen_random_uuid(),
  session_id uuid not null references public.assessment_sessions (id) on delete cascade,
  turn_no    int  not null check (turn_no > 0),
  role       text not null check (role in ('interviewer', 'candidate')),
  stage      text check (stage is null or char_length(stage) <= 30),
  skill      text check (skill is null or char_length(skill) <= 60),
  content    text not null check (char_length(content) between 1 and 3000),
  source     text not null check (source in ('ai', 'fallback', 'demo', 'student')),
  created_at timestamptz not null default now(),
  unique (session_id, turn_no),
  -- Interviewer turns are odd (1, 3, 5, ...) and candidate turns are even, so the conversation always alternates.
  check ((role = 'interviewer') = (turn_no % 2 = 1))
);

-- The privacy-reduced student summary shown to the interviewer AI. Unreadable by any client.
create table public.ai_interview_context (
  session_id uuid primary key references public.assessment_sessions (id) on delete cascade,
  context    text not null,
  provider   text,
  created_at timestamptz not null default now()
);

-- Proof that the student saw the data notice before the interview started.
create table public.assessment_consents (
  id                uuid primary key default gen_random_uuid(),
  student_id        uuid not null references public.profiles (id) on delete cascade,
  session_id        uuid references public.assessment_sessions (id) on delete set null,
  kind              text not null check (kind in ('ai_interview_data')),
  statement_version text not null default 'v1',
  created_at        timestamptz not null default now()
);

alter table public.ai_interview_turns   enable row level security;
alter table public.ai_interview_context enable row level security;   -- no policies: no client access
alter table public.assessment_consents  enable row level security;

revoke all on public.ai_interview_turns, public.ai_interview_context, public.assessment_consents from anon, authenticated;
grant select on public.ai_interview_turns, public.assessment_consents to authenticated;

create policy turns_select_own on public.ai_interview_turns for select
  using (exists (select 1 from public.assessment_sessions s where s.id = session_id and s.student_id = auth.uid()));
create policy consents_select_own on public.assessment_consents for select using (student_id = auth.uid());

-- ---------------------------------------------------------------------------
-- Old fixed-question interviews cannot continue (development data only)
-- ---------------------------------------------------------------------------
delete from public.assessment_sessions s
 using public.assessment_templates t
 where t.id = s.template_id and t.kind = 'ai_interview' and s.status <> 'scored' and s.expires_at is null;

update public.assessment_templates
   set instructions = 'A spoken-style interview run and evaluated by AI, not by a person. The AI asks one question at a time, follows up on your answers, and covers your background, skills, projects, and communication. You will get a report when it ends. The result is an assessment of this interview only, not proof of everything you can do.'
 where kind = 'ai_interview';

drop function if exists public.save_answer(uuid, uuid, int, text);
drop function if exists public.submit_assessment(uuid);

-- ---------------------------------------------------------------------------
-- Settings
-- ---------------------------------------------------------------------------
insert into public.platform_settings (key, value, description) values
  ('ai_interview_minutes', '30'::jsonb, 'Minutes allowed for one AI interview. Development default.')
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
  elsif p_key = 'ai_interview_minutes' then
    if n < 10 or n > 90 or n <> floor(n) then raise exception 'ai_interview_minutes must be a whole number from 10 to 90' using errcode = '22023'; end if;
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
-- Closing expired attempts of both kinds
-- ---------------------------------------------------------------------------
-- An AI interview whose time has run out is closed with the turns saved so far, ready to be scored.
create or replace function public.finalize_expired_sessions(p_student uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.finalize_expired_oa(p_student);
  update public.assessment_sessions s
     set status = 'submitted', submitted_at = least(now(), s.expires_at)
   where s.student_id = p_student and s.status = 'in_progress' and s.expires_at is not null and s.expires_at < now()
     and exists (select 1 from public.assessment_templates t where t.id = s.template_id and t.kind = 'ai_interview');
end $$;

-- ---------------------------------------------------------------------------
-- Student-facing functions
-- ---------------------------------------------------------------------------
drop function if exists public.start_assessment(uuid);
create function public.start_assessment(p_template_id uuid, p_consent boolean default false)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_reason text;
  v_sid uuid;
  v_kind public.assessment_kind;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  perform public.finalize_expired_sessions(auth.uid());

  v_reason := public.assessment_block_reason(auth.uid(), p_template_id);
  if v_reason is not null then
    raise exception '%', v_reason using errcode = 'GZ001';
  end if;

  -- Resuming an open attempt never needs a second consent.
  select id into v_sid from public.assessment_sessions
   where student_id = auth.uid() and template_id = p_template_id and status = 'in_progress';
  if found then return v_sid; end if;

  select kind into v_kind from public.assessment_templates where id = p_template_id;
  if v_kind = 'oa' then
    return public.create_oa_session(auth.uid(), p_template_id);
  end if;

  if not coalesce(p_consent, false) then
    raise exception 'Please confirm that you have read the notice before starting.' using errcode = 'GZ001';
  end if;

  insert into public.assessment_sessions (student_id, template_id, expires_at)
  values (auth.uid(), p_template_id, now() + make_interval(mins => public.get_setting_number('ai_interview_minutes', 30)::int))
  returning id into v_sid;

  insert into public.assessment_consents (student_id, session_id, kind) values (auth.uid(), v_sid, 'ai_interview_data');
  return v_sid;
end $$;

-- Everything the browser needs for an AI interview: the transcript so far, the clock, and the result when ready.
create or replace function public.get_ai_interview(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  r public.assessment_results;
  v_turns jsonb;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  perform public.finalize_expired_sessions(auth.uid());

  select s0.* into s from public.assessment_sessions s0
    join public.assessment_templates t on t.id = s0.template_id
   where s0.id = p_session_id and s0.student_id = auth.uid() and t.kind = 'ai_interview';
  if not found then raise exception 'session not found' using errcode = 'GZ001'; end if;

  select coalesce(jsonb_agg(jsonb_build_object('turn_no', k.turn_no, 'role', k.role, 'stage', k.stage, 'content', k.content) order by k.turn_no), '[]'::jsonb)
    into v_turns from public.ai_interview_turns k where k.session_id = s.id;

  select * into r from public.assessment_results where session_id = s.id;
  return jsonb_build_object(
    'status', s.status, 'expires_at', s.expires_at, 'started_at', s.started_at, 'server_now', now(), 'turns', v_turns,
    'result', case when r.id is null then null else jsonb_build_object(
      'score', r.score, 'dimension_scores', r.dimension_scores, 'feedback', r.feedback, 'analysis', r.analysis,
      'provider', r.provider, 'is_demo', r.is_demo, 'created_at', r.created_at) end);
end $$;

-- The assessments list: interviews now report their time limit, not a fixed question count.
create or replace function public.list_my_assessments()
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
  perform public.finalize_expired_sessions(auth.uid());
  return query
    select t.id, t.kind, t.title, t.instructions,
           case when t.kind = 'oa' then public.get_setting_number('oa_question_count', 20)::int else 0 end,
           (select s.id from public.assessment_sessions s
             where s.student_id = auth.uid() and s.template_id = t.id and s.status = 'in_progress'),
           public.assessment_block_reason(auth.uid(), t.id),
           case when t.kind = 'oa' then public.get_setting_number('oa_duration_minutes', 20)::int
                else public.get_setting_number('ai_interview_minutes', 30)::int end,
           case when t.kind = 'oa' then public.get_setting_number('oa_negative_mark', 0.25) else null end
      from public.assessment_templates t
      join public.student_profiles sp on sp.career_track_id = t.career_track_id
     where sp.user_id = auth.uid() and t.is_active
     order by t.kind;
end $$;

-- ---------------------------------------------------------------------------
-- Service-role-only functions used by the interview Edge Functions
-- ---------------------------------------------------------------------------
-- Add the next turn. Turns must arrive in order, only while the interview is open. Returns false for a duplicate.
create or replace function public.append_turn(
  p_session uuid, p_turn_no int, p_role text, p_stage text, p_skill text, p_content text, p_source text
) returns boolean language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  v_last int;
begin
  select s0.* into s from public.assessment_sessions s0
    join public.assessment_templates t on t.id = s0.template_id
   where s0.id = p_session and t.kind = 'ai_interview' for update of s0;
  if not found then raise exception 'interview not found' using errcode = '22023'; end if;
  if s.status <> 'in_progress' or (s.expires_at is not null and now() > s.expires_at) then
    raise exception 'interview is not open' using errcode = '22023';
  end if;

  if exists (select 1 from public.ai_interview_turns where session_id = p_session and turn_no = p_turn_no) then
    return false;
  end if;

  select coalesce(max(turn_no), 0) into v_last from public.ai_interview_turns where session_id = p_session;
  if p_turn_no <> v_last + 1 then raise exception 'turn out of order' using errcode = '22023'; end if;

  insert into public.ai_interview_turns (session_id, turn_no, role, stage, skill, content, source)
  values (p_session, p_turn_no, p_role, left(p_stage, 30), left(p_skill, 60), p_content, p_source);
  return true;
end $$;

-- Close an interview so it can be scored. Returns true when this call closed it.
create or replace function public.finish_interview(p_session uuid)
returns boolean language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.assessment_sessions s set status = 'submitted', submitted_at = now()
   where s.id = p_session and s.status = 'in_progress'
     and exists (select 1 from public.assessment_templates t where t.id = s.template_id and t.kind = 'ai_interview');
  get diagnostics n = row_count;
  return n = 1;
end $$;

-- Record the official result and analysis. The demo provider is always stored as simulated.
drop function if exists public.record_ai_result(uuid, numeric, jsonb, text, text, text, boolean);
create function public.record_ai_result(
  p_session_id uuid, p_score numeric, p_dims jsonb, p_feedback text,
  p_rubric text, p_provider text, p_is_demo boolean, p_analysis jsonb default null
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
  if p_provider not in ('anthropic', 'gemini', 'demo') then
    raise exception 'unknown provider' using errcode = '22023';
  end if;
  if p_analysis is not null and jsonb_typeof(p_analysis) <> 'object' then
    raise exception 'analysis must be an object' using errcode = '22023';
  end if;
  insert into public.assessment_results (session_id, student_id, score, dimension_scores, feedback, rubric_version, provider, is_demo, analysis)
  values (s.id, s.student_id, p_score, coalesce(p_dims, '{}'::jsonb), p_feedback, p_rubric, p_provider, p_provider = 'demo', p_analysis);
  update public.assessment_sessions set status = 'scored' where id = s.id;
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.finalize_expired_sessions(uuid), public.start_assessment(uuid, boolean), public.get_ai_interview(uuid),
  public.list_my_assessments(), public.append_turn(uuid, int, text, text, text, text, text), public.finish_interview(uuid),
  public.record_ai_result(uuid, numeric, jsonb, text, text, text, boolean, jsonb), public.admin_set_setting(text, jsonb)
  from public, anon, authenticated;
grant execute on function
  public.start_assessment(uuid, boolean), public.get_ai_interview(uuid), public.list_my_assessments(), public.admin_set_setting(text, jsonb)
  to authenticated;
grant execute on function
  public.append_turn(uuid, int, text, text, text, text, text), public.finish_interview(uuid),
  public.record_ai_result(uuid, numeric, jsonb, text, text, text, boolean, jsonb)
  to service_role;
