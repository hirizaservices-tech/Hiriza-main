-- Hiriza Phase 2f: voice and camera support for the AI interview.
--  * Camera use is a separate, recorded consent. An administrator can make it required for starting an interview.
--  * Integrity events (leaving the tab, camera lost, face missing, several faces, pasting into the answer box)
--    are logged for human review. THEY NEVER CHANGE A SCORE OR ELIGIBILITY.
--  * Events are reported by the student's own browser, so they are advisory signals, not proof.
--  * No audio or video is ever stored or uploaded by Hiriza. The browser's speech service handles speech;
--    the camera preview and any face checks stay inside the student's browser.
--  * Administrators see only a count of flags per anonymous attempt, never a name or any profile detail.

-- ---------------------------------------------------------------------------
-- Camera consent
-- ---------------------------------------------------------------------------
alter table public.assessment_consents drop constraint if exists assessment_consents_kind_check;
alter table public.assessment_consents
  add constraint assessment_consents_kind_check check (kind in ('ai_interview_data', 'ai_interview_camera'));

insert into public.platform_settings (key, value, description) values
  ('ai_interview_camera_required', '0'::jsonb, '1 = students must allow camera use to start an AI interview, 0 = camera is optional. Development default.')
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
  elsif p_key = 'ai_interview_camera_required' then
    if n not in (0, 1) then raise exception 'ai_interview_camera_required must be 0 or 1' using errcode = '22023'; end if;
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
-- Integrity events (advisory, for human review only)
-- ---------------------------------------------------------------------------
create table public.ai_interview_integrity_events (
  id          bigint generated always as identity primary key,
  session_id  uuid not null references public.assessment_sessions (id) on delete cascade,
  kind        text not null check (kind in ('tab_hidden', 'window_blur', 'camera_lost', 'face_missing', 'multiple_faces', 'paste')),
  duration_ms int check (duration_ms is null or duration_ms between 0 and 3600000),
  detail      int check (detail is null or detail between 0 and 100000),   -- for example the number of pasted characters
  created_at  timestamptz not null default now()
);
create index integrity_events_session on public.ai_interview_integrity_events (session_id);

alter table public.ai_interview_integrity_events enable row level security;
revoke all on public.ai_interview_integrity_events from anon, authenticated;
grant select on public.ai_interview_integrity_events to authenticated;
-- Students can read their own notes (transparency). Nobody writes except through record_integrity_event().
create policy integrity_select_own on public.ai_interview_integrity_events for select
  using (exists (select 1 from public.assessment_sessions s where s.id = session_id and s.student_id = auth.uid()));

create or replace function public.record_integrity_event(
  p_session uuid, p_kind text, p_duration_ms int default null, p_detail int default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  n int;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select s0.* into s from public.assessment_sessions s0
    join public.assessment_templates t on t.id = s0.template_id
   where s0.id = p_session and s0.student_id = auth.uid() and t.kind = 'ai_interview';
  if not found then raise exception 'session not found' using errcode = 'GZ001'; end if;
  -- Only while the interview is open: events after it ended mean nothing.
  if s.status <> 'in_progress' or (s.expires_at is not null and now() > s.expires_at) then return; end if;

  if p_kind not in ('tab_hidden', 'window_blur', 'camera_lost', 'face_missing', 'multiple_faces', 'paste') then
    raise exception 'unknown event' using errcode = 'GZ001';
  end if;
  if (p_duration_ms is not null and (p_duration_ms < 0 or p_duration_ms > 3600000))
     or (p_detail is not null and (p_detail < 0 or p_detail > 100000)) then
    raise exception 'value out of range' using errcode = 'GZ001';
  end if;

  select count(*) into n from public.ai_interview_integrity_events where session_id = p_session;
  if n >= 300 then return; end if;   -- a runaway browser cannot flood the log

  insert into public.ai_interview_integrity_events (session_id, kind, duration_ms, detail)
  values (p_session, p_kind, p_duration_ms, p_detail);
end $$;

-- ---------------------------------------------------------------------------
-- Starting an interview: optional camera consent, required when the administrator says so
-- ---------------------------------------------------------------------------
drop function if exists public.start_assessment(uuid, boolean);
create function public.start_assessment(p_template_id uuid, p_consent boolean default false, p_camera_consent boolean default false)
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
  if public.get_setting_number('ai_interview_camera_required', 0) = 1 and not coalesce(p_camera_consent, false) then
    raise exception 'This interview needs your camera to be on. Please allow camera use to continue.' using errcode = 'GZ001';
  end if;

  insert into public.assessment_sessions (student_id, template_id, expires_at)
  values (auth.uid(), p_template_id, now() + make_interval(mins => public.get_setting_number('ai_interview_minutes', 30)::int))
  returning id into v_sid;

  insert into public.assessment_consents (student_id, session_id, kind) values (auth.uid(), v_sid, 'ai_interview_data');
  if coalesce(p_camera_consent, false) then
    insert into public.assessment_consents (student_id, session_id, kind) values (auth.uid(), v_sid, 'ai_interview_camera');
  end if;
  return v_sid;
end $$;

-- The interview payload also reports whether the camera was agreed to, and the student's own integrity notes.
create or replace function public.get_ai_interview(p_session_id uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  s public.assessment_sessions;
  r public.assessment_results;
  v_turns jsonb;
  v_integrity jsonb;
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

  select coalesce(jsonb_object_agg(x.kind, x.n), '{}'::jsonb) into v_integrity
    from (select e.kind, count(*) as n from public.ai_interview_integrity_events e where e.session_id = s.id group by e.kind) x;

  select * into r from public.assessment_results where session_id = s.id;
  return jsonb_build_object(
    'status', s.status, 'expires_at', s.expires_at, 'started_at', s.started_at, 'server_now', now(), 'turns', v_turns,
    'camera_consent', exists (select 1 from public.assessment_consents c where c.session_id = s.id and c.kind = 'ai_interview_camera'),
    'integrity', v_integrity,
    'result', case when r.id is null then null else jsonb_build_object(
      'score', r.score, 'dimension_scores', r.dimension_scores, 'feedback', r.feedback, 'analysis', r.analysis,
      'provider', r.provider, 'is_demo', r.is_demo, 'created_at', r.created_at) end);
end $$;

-- Admins see only how many flags an anonymous attempt has, to know which ones deserve a human look.
drop function if exists public.admin_list_attempts(public.assessment_kind, int);
create function public.admin_list_attempts(p_kind public.assessment_kind default null, p_limit int default 200)
returns table (
  candidate_code   text,
  track_name       text,
  kind             public.assessment_kind,
  status           public.assessment_status,
  started_at       timestamptz,
  submitted_at     timestamptz,
  score            numeric,
  provider         text,
  is_demo          boolean,
  dimension_scores jsonb,
  integrity_flags  int
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select public.candidate_code(s.student_id), ct.name, t.kind, s.status, s.started_at, s.submitted_at,
           r.score, r.provider, r.is_demo, r.dimension_scores,
           (select count(*)::int from public.ai_interview_integrity_events e where e.session_id = s.id)
      from public.assessment_sessions s
      join public.assessment_templates t on t.id = s.template_id
      join public.career_tracks ct on ct.id = t.career_track_id
      left join public.assessment_results r on r.session_id = s.id
     where p_kind is null or t.kind = p_kind
     order by s.started_at desc
     limit least(greatest(p_limit, 1), 500);
end $$;

-- The assessments list now also says whether the camera is required for the AI interview.
drop function if exists public.list_my_assessments();
create function public.list_my_assessments()
returns table (
  template_id uuid, kind public.assessment_kind, title text, instructions text,
  question_count int, open_session_id uuid, blocked_reason text,
  duration_minutes int, negative_mark numeric, camera_required boolean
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
           case when t.kind = 'oa' then public.get_setting_number('oa_negative_mark', 0.25) else null end,
           case when t.kind = 'ai_interview' then public.get_setting_number('ai_interview_camera_required', 0) = 1 else null end
      from public.assessment_templates t
      join public.student_profiles sp on sp.career_track_id = t.career_track_id
     where sp.user_id = auth.uid() and t.is_active
     order by t.kind;
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.record_integrity_event(uuid, text, int, int), public.start_assessment(uuid, boolean, boolean),
  public.get_ai_interview(uuid), public.admin_list_attempts(public.assessment_kind, int), public.admin_set_setting(text, jsonb),
  public.list_my_assessments()
  from public, anon, authenticated;
grant execute on function
  public.record_integrity_event(uuid, text, int, int), public.start_assessment(uuid, boolean, boolean),
  public.get_ai_interview(uuid), public.admin_list_attempts(public.assessment_kind, int), public.admin_set_setting(text, jsonb),
  public.list_my_assessments()
  to authenticated;
