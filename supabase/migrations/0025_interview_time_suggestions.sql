-- =============================================================================
-- 0025  Candidates suggest interview times
--
-- When a candidate asks for another time they can now offer up to three times
-- (at least an hour ahead, within 60 days) as well as, or instead of, a note.
-- The team sees them on the interview and the application and can pick one,
-- which reschedules the interview through company_reschedule_interview() as
-- before. Moving the interview clears the suggestions with the answer.
--
-- candidate_respond_interview() gains an optional 4th argument (p_slots), so the
-- 3-argument version is replaced (keeping both would make named calls ambiguous).
-- my_interviews() and company_list_interviews() gain a column.
-- =============================================================================

alter table public.company_interviews
  add column if not exists candidate_suggested_slots timestamptz[] not null default '{}'
    check (cardinality(candidate_suggested_slots) <= 3);
grant select (candidate_suggested_slots) on public.company_interviews to authenticated;

create or replace function public.reset_interview_response()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.scheduled_at is distinct from old.scheduled_at then
    new.candidate_response := 'pending';
    new.candidate_response_note := null;
    new.candidate_responded_at := null;
    new.candidate_suggested_slots := '{}';
  end if;
  return new;
end $$;

drop function if exists public.candidate_respond_interview(uuid, text, text);
create function public.candidate_respond_interview(
  p_interview uuid, p_response text, p_note text default null, p_slots timestamptz[] default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  i public.company_interviews;
  a public.applications;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 1000);
  v_job text;
  v_name text;
  v_body text;
  v_uid uuid;
  v_slots timestamptz[] := '{}';
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select * into i from public.company_interviews where id = p_interview for update;
  if found then
    select * into a from public.applications where id = i.application_id;
  end if;
  if not found or a.candidate_id is distinct from auth.uid() then
    raise exception 'That interview does not exist.' using errcode = 'GZ001';
  end if;
  if p_response is null or p_response not in ('accepted', 'declined', 'reschedule_requested') then
    raise exception 'Choose accept, decline or ask for another time.' using errcode = 'GZ001';
  end if;
  if i.status not in ('scheduled', 'rescheduled') then
    raise exception 'This interview is no longer open for a response.' using errcode = 'GZ001';
  end if;
  if i.scheduled_at <= now() then
    raise exception 'This interview time has already passed.' using errcode = 'GZ001';
  end if;
  if a.status in ('withdrawn', 'rejected', 'hired') then
    raise exception 'This application is closed.' using errcode = 'GZ001';
  end if;
  -- Suggested times only go with a request for another time: up to three, distinct,
  -- at least an hour ahead and within 60 days.
  if p_response = 'reschedule_requested' and coalesce(cardinality(p_slots), 0) > 0 then
    select coalesce(array_agg(s order by s), '{}') into v_slots
      from (select distinct date_trunc('minute', s) as s from unnest(p_slots) s where s is not null) x;
    if cardinality(v_slots) > 3 then
      raise exception 'Suggest at most three times.' using errcode = 'GZ001';
    end if;
    if exists (select 1 from unnest(v_slots) s where s < now() + interval '1 hour') then
      raise exception 'Suggested times must be at least an hour from now.' using errcode = 'GZ001';
    end if;
    if exists (select 1 from unnest(v_slots) s where s > now() + interval '60 days') then
      raise exception 'Suggested times must be within the next 60 days.' using errcode = 'GZ001';
    end if;
  end if;
  if p_response = 'declined' and coalesce(char_length(v_note), 0) < 3 then
    raise exception 'Add a short note so the employer knows why.' using errcode = 'GZ001';
  end if;
  if p_response = 'reschedule_requested' and coalesce(char_length(v_note), 0) < 3 and cardinality(v_slots) = 0 then
    raise exception 'Suggest at least one time, or add a note saying which times suit you.' using errcode = 'GZ001';
  end if;
  if i.candidate_response = p_response and i.candidate_response_note is not distinct from v_note
     and i.candidate_suggested_slots = v_slots then
    return;
  end if;

  update public.company_interviews
     set candidate_response = p_response, candidate_response_note = v_note, candidate_responded_at = now(),
         candidate_suggested_slots = v_slots
   where id = p_interview;

  select j.title into v_job from public.jobs j where j.id = a.job_id;
  select coalesce(full_name, 'The candidate') into v_name from public.profiles where id = a.candidate_id;
  v_body := v_name || case p_response
      when 'accepted' then ' accepted '
      when 'declined' then ' declined '
      else ' asked for another time for ' end
    || i.round_name || ' on ' || to_char(i.scheduled_at, 'DD Mon YYYY at HH24:MI') || ' UTC.'
    || coalesce(' "' || v_note || '"', '')
    || case when cardinality(v_slots) > 0 then ' Suggested times: '
         || (select string_agg(to_char(s at time zone 'UTC', 'DD Mon YYYY at HH24:MI'), '; ' order by s) from unnest(v_slots) s)
         || ' UTC.' else '' end;
  for v_uid in
    select user_id from public.interview_assignments where interview_id = i.id
    union
    select r from public.org_recipients(i.org_id, 'interview.manage') r
  loop
    perform public.push_notification(v_uid, 'interview_response',
      'Interview response: ' || coalesce(v_job, 'a vacancy'), v_body,
      '/company/interviews', 'company_interviews', i.id::text, i.org_id);
  end loop;

  perform public.org_audit(i.org_id, 'interview.candidate_response', 'company_interviews', i.id::text,
                           jsonb_build_object('old', i.candidate_response, 'new', p_response));
end $$;

drop function if exists public.my_interviews();
create function public.my_interviews()
returns table (
  interview_id uuid,
  job_title    text,
  org_name     text,
  round_name   text,
  mode         public.interview_mode,
  status       public.interview_status,
  scheduled_at timestamptz,
  duration_minutes int,
  timezone     text,
  meeting_url  text,
  location     text,
  instructions text,
  cancel_reason text,
  candidate_response text,
  candidate_response_note text,
  candidate_responded_at timestamptz,
  can_respond  boolean,
  candidate_suggested_slots timestamptz[]
)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select i.id, j.title, o.name, i.round_name, i.mode, i.status, i.scheduled_at,
           i.duration_minutes, i.timezone, i.meeting_url, i.location, i.instructions, i.cancel_reason,
           i.candidate_response, i.candidate_response_note, i.candidate_responded_at,
           (i.status in ('scheduled', 'rescheduled') and i.scheduled_at > now()
            and a.status not in ('withdrawn', 'rejected', 'hired')),
           i.candidate_suggested_slots
      from public.company_interviews i
      join public.applications a on a.id = i.application_id
      join public.jobs j on j.id = a.job_id
      join public.organizations o on o.id = i.org_id
     where a.candidate_id = auth.uid()
     order by i.scheduled_at desc;
end $$;

drop function if exists public.company_list_interviews(uuid, timestamptz, timestamptz, public.interview_status);
create function public.company_list_interviews(
  p_org uuid,
  p_from timestamptz default null,
  p_to   timestamptz default null,
  p_status public.interview_status default null
) returns table (
  interview_id   uuid,
  application_id uuid,
  job_id         uuid,
  job_title      text,
  candidate_id   uuid,
  candidate_name text,
  round_name     text,
  round_number   int,
  mode           public.interview_mode,
  status         public.interview_status,
  scheduled_at   timestamptz,
  duration_minutes int,
  meeting_url    text,
  location       text,
  interviewers   jsonb,
  my_evaluation_submitted boolean,
  evaluation_count int,
  average_score  numeric,
  candidate_response text,
  candidate_response_note text,
  candidate_responded_at timestamptz,
  candidate_suggested_slots timestamptz[]
)
language plpgsql stable security definer set search_path = public as $$
declare v_role public.org_role;
begin
  v_role := public.org_role_of(p_org);
  if v_role is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select i.id, a.id, j.id, j.title, a.candidate_id, pr.full_name,
           i.round_name, i.round_number, i.mode, i.status, i.scheduled_at, i.duration_minutes,
           i.meeting_url, i.location,
           coalesce((select jsonb_agg(jsonb_build_object(
                       'user_id', ia.user_id, 'is_lead', ia.is_lead,
                       'name', p2.full_name,
                       'submitted', exists (select 1 from public.interview_evaluations e2
                                             where e2.interview_id = i.id and e2.evaluator_id = ia.user_id
                                               and e2.submitted_at is not null)))
                      from public.interview_assignments ia
                      join public.profiles p2 on p2.id = ia.user_id
                     where ia.interview_id = i.id), '[]'::jsonb),
           exists (select 1 from public.interview_evaluations e
                    where e.interview_id = i.id and e.evaluator_id = auth.uid() and e.submitted_at is not null),
           (select count(*)::int from public.interview_evaluations e
             where e.interview_id = i.id and e.submitted_at is not null),
           (select round(avg(e.overall_score), 1) from public.interview_evaluations e
             where e.interview_id = i.id and e.submitted_at is not null),
           i.candidate_response, i.candidate_response_note, i.candidate_responded_at,
           i.candidate_suggested_slots
      from public.company_interviews i
      join public.applications a on a.id = i.application_id
      join public.jobs j on j.id = a.job_id
      join public.profiles pr on pr.id = a.candidate_id
     where i.org_id = p_org
       and (p_status is null or i.status = p_status)
       and (p_from is null or i.scheduled_at >= p_from)
       and (p_to   is null or i.scheduled_at <= p_to)
       -- An interviewer only ever sees their own rounds.
       and (v_role <> 'interviewer'
            or exists (select 1 from public.interview_assignments ia
                        where ia.interview_id = i.id and ia.user_id = auth.uid()))
     order by i.scheduled_at;
end $$;

create or replace function public.company_get_application(p_app uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  a public.applications;
  v_track text;
  v_contact boolean;
begin
  select * into a from public.applications where id = p_app;
  if not found then
    raise exception 'That application does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(a.org_id, 'applicant.view');
  v_contact := public.candidate_contact_released(a.org_id, a.candidate_id);

  select ct.name into v_track
    from public.student_profiles sp
    left join public.career_tracks ct on ct.id = sp.career_track_id
   where sp.user_id = a.candidate_id;

  return jsonb_build_object(
    'eligibility', public.application_eligibility(p_app),
    'interviews', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', i.id, 'round_name', i.round_name, 'status', i.status, 'scheduled_at', i.scheduled_at,
               'candidate_response', i.candidate_response, 'candidate_response_note', i.candidate_response_note,
               'candidate_responded_at', i.candidate_responded_at,
               'candidate_suggested_slots', i.candidate_suggested_slots)
             order by i.scheduled_at)
        from public.company_interviews i where i.application_id = p_app), '[]'::jsonb)
  ) || jsonb_build_object(
    'application', jsonb_build_object(
      'id', a.id, 'status', a.status, 'applied_at', a.applied_at,
      'status_changed_at', a.status_changed_at, 'cover_note', a.cover_note,
      'internal_rating', a.internal_rating, 'rejection_reason', a.rejection_reason,
      'candidate_message', a.candidate_message, 'source', a.source,
      'has_resume', a.resume_path is not null
    ),
    'job', (select jsonb_build_object('id', j.id, 'title', j.title, 'status', j.status)
              from public.jobs j where j.id = a.job_id),
    'candidate', (select jsonb_build_object(
        'id', pr.id, 'full_name', pr.full_name, -- Released at the shortlist stage of a verified organization only.
        'email', case when v_contact then pr.email end,
        'phone', case when v_contact then pr.phone end,
        'contact_released', v_contact,
        'college', sp.college, 'degree', sp.degree, 'branch', sp.branch,
        'graduation_year', sp.graduation_year, 'location', sp.location, 'bio', sp.bio,
        'github_url', sp.github_url, 'linkedin_url', sp.linkedin_url, 'portfolio_url', sp.portfolio_url,
        'career_track', v_track,
        'skills', coalesce((select jsonb_agg(s.skill order by s.skill)
                              from public.student_skills s where s.student_id = pr.id), '[]'::jsonb),
        'projects', coalesce((select jsonb_agg(jsonb_build_object('title', p.title, 'description', p.description, 'url', p.url))
                              from public.student_projects p where p.student_id = pr.id), '[]'::jsonb),
        'experiences', coalesce((select jsonb_agg(jsonb_build_object(
                                  'organization', e.organization, 'role_title', e.role_title,
                                  'start_date', e.start_date, 'end_date', e.end_date, 'description', e.description))
                              from public.student_experiences e where e.student_id = pr.id), '[]'::jsonb)
      )
      from public.profiles pr
      left join public.student_profiles sp on sp.user_id = pr.id
      where pr.id = a.candidate_id),
    'assessments', coalesce((
      select jsonb_agg(jsonb_build_object(
               'kind', t.kind, 'track', ct.name, 'score', r.score,
               'dimension_scores', r.dimension_scores, 'is_demo', r.is_demo, 'created_at', r.created_at)
             order by r.created_at desc)
        from public.assessment_results r
        join public.assessment_sessions s on s.id = r.session_id
        join public.assessment_templates t on t.id = s.template_id
        left join public.career_tracks ct on ct.id = t.career_track_id
       where r.student_id = a.candidate_id and not r.is_demo), '[]'::jsonb),
    'screening_answers', coalesce((
      select jsonb_agg(jsonb_build_object(
               'prompt', q.prompt, 'kind', q.kind, 'answer_text', sa.answer_text,
               'answer_bool', sa.answer_bool, 'answer_number', sa.answer_number)
             order by q.position)
        from public.application_screening_answers sa
        join public.job_screening_questions q on q.id = sa.question_id
       where sa.application_id = p_app), '[]'::jsonb),
    'history', coalesce((
      select jsonb_agg(jsonb_build_object(
               'from_status', h.from_status, 'to_status', h.to_status, 'actor_side', h.actor_side,
               'note', h.note, 'created_at', h.created_at,
               'actor_name', (select full_name from public.profiles where id = h.changed_by))
             order by h.created_at)
        from public.application_status_history h where h.application_id = p_app), '[]'::jsonb),
    'notes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', n.id, 'body', n.body, 'created_at', n.created_at,
               'author_name', (select full_name from public.profiles where id = n.author_id))
             order by n.created_at desc)
        from public.application_notes n where n.application_id = p_app), '[]'::jsonb)
  );
end $$;

revoke execute on function
  public.candidate_respond_interview(uuid, text, text, timestamptz[]), public.my_interviews(),
  public.company_list_interviews(uuid, timestamptz, timestamptz, public.interview_status)
  from public, anon, authenticated;
grant execute on function
  public.candidate_respond_interview(uuid, text, text, timestamptz[]), public.my_interviews(),
  public.company_list_interviews(uuid, timestamptz, timestamptz, public.interview_status)
  to authenticated;
