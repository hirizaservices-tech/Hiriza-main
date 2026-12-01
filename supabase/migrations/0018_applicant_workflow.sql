-- =============================================================================
-- 0018  Applicants: eligibility, restricted contact, interview responses (Phase 7)
--
-- Additive and backward compatible. Existing function signatures are kept, except
-- company_list_interviews and my_interviews, which gain columns and are therefore
-- dropped and recreated with the same arguments and grants.
--
--   1. Restricted contact. A candidate's email and phone are released to an
--      organization only when (a) the organization is verified and (b) one of the
--      candidate's applications to that organization has reached the shortlist or a
--      later live stage (shortlisted, interview, offer, hired). Until then, and again
--      after a rejection or withdrawal, the team talks to the candidate through
--      HIRIZA messages and interview requests. Applying is still consent for the
--      employer to read the profile, resume and screening answers.
--   2. Eligibility. Each application carries an advisory check of the candidate's
--      profile against the vacancy: experience, education, skills, location, career
--      track, screening answers and the deadline. It never blocks an application on
--      its own; the team decides.
--   3. Interview responses. The candidate accepts, declines or asks to reschedule an
--      interview request inside HIRIZA. Moving the interview resets the response.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1. Restricted contact
-- ---------------------------------------------------------------------------
create or replace function public.candidate_contact_released(p_org uuid, p_candidate uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.is_org_verified(p_org)
     and exists (
       select 1 from public.applications a
        where a.org_id = p_org
          and a.candidate_id = p_candidate
          and a.status in ('shortlisted', 'interview', 'offer', 'hired'))
$$;

-- ---------------------------------------------------------------------------
-- 2. Eligibility
-- ---------------------------------------------------------------------------
create or replace function public.education_rank(p_level text)
returns int language sql immutable set search_path = public as $$
  select case p_level
    when 'none' then 0 when 'secondary' then 1 when 'higher_secondary' then 2
    when 'diploma' then 3 when 'bachelors' then 4 when 'masters' then 5 when 'doctorate' then 6
  end
$$;

-- Candidates type their degree freely ("B.Tech CSE", "MSc Physics"). This maps the common
-- spellings to a level; anything it does not recognise is reported as unknown, never as a miss.
create or replace function public.degree_level(p_degree text)
returns text language sql immutable set search_path = public as $$
  select case
    when p_degree is null or btrim(p_degree) = '' then null
    when lower(p_degree) ~ '(\mph\.?\s?d\M|doctor|\md\.?\s?phil\M)' then 'doctorate'
    when lower(p_degree) ~ '(master|\mm\.?\s?tech\M|\mm\.?\s?sc\M|\mm\.?\s?e\.?\M|\mmba\M|\mmca\M|\mm\.?\s?com\M|\mm\.?\s?a\.?\M|\mm\.?\s?s\.?\M|\mpgdm\M|\mllm\M|\mm\.?\s?arch\M|\mm\.?\s?pharm\M)' then 'masters'
    when lower(p_degree) ~ '(bachelor|\mb\.?\s?tech\M|\mb\.?\s?sc\M|\mb\.?\s?e\.?\M|\mbca\M|\mbba\M|\mb\.?\s?com\M|\mb\.?\s?a\.?\M|\mb\.?\s?s\.?\M|\mllb\M|\mb\.?\s?arch\M|\mb\.?\s?pharm\M|\mmbbs\M|undergrad)' then 'bachelors'
    when lower(p_degree) ~ '(diploma|polytechnic)' then 'diploma'
    when lower(p_degree) ~ '(12th|\mhsc\M|higher secondary|intermediate|class xii|\mpuc\M)' then 'higher_secondary'
    when lower(p_degree) ~ '(10th|\mssc\M|secondary|matric|class x\M)' then 'secondary'
  end
$$;

create or replace function public.eligibility_check(p_key text, p_label text, p_status text, p_detail text)
returns jsonb language sql immutable set search_path = public as $$
  select jsonb_build_object('key', p_key, 'label', p_label, 'status', p_status, 'detail', p_detail)
$$;

-- Advisory. Statuses: met, partial, not_met, unknown, not_required.
create or replace function public.application_eligibility(p_app uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  a  public.applications;
  j  public.jobs;
  sp public.student_profiles;
  v_checks jsonb := '[]'::jsonb;
  v_years numeric;
  v_undated int;
  v_level text;
  v_cand_skills text[];
  v_matched text[];
  v_missing text[];
  v_required int;
  v_answered int;
  v_knockouts int;
  v_job_track text;
  v_overall text;
  c jsonb;
begin
  select * into a from public.applications where id = p_app;
  if not found then return null; end if;
  select * into j from public.jobs where id = a.job_id;
  select * into sp from public.student_profiles where user_id = a.candidate_id;

  -- Experience
  select coalesce(sum(greatest(coalesce(e.end_date, current_date) - e.start_date, 0)) filter (where e.start_date is not null), 0) / 365.25,
         count(*) filter (where e.start_date is null)
    into v_years, v_undated
    from public.student_experiences e where e.student_id = a.candidate_id;
  v_years := round(v_years, 1);
  v_checks := v_checks || public.eligibility_check('experience', 'Experience',
    case when coalesce(j.min_experience_years, 0) = 0 then 'not_required'
         when v_years >= j.min_experience_years then 'met'
         when v_undated > 0 then 'unknown'
         else 'not_met' end,
    case when coalesce(j.min_experience_years, 0) = 0 then 'No minimum set.'
         else v_years || ' years on the profile against ' || j.min_experience_years || ' required'
              || case when v_undated > 0 then ', plus ' || v_undated || ' role(s) without dates' else '' end || '.' end);

  -- Education
  v_level := public.degree_level(sp.degree);
  v_checks := v_checks || public.eligibility_check('education', 'Education',
    case when j.education_level is null or j.education_level = 'none' then 'not_required'
         when v_level is null then 'unknown'
         when public.education_rank(v_level) >= public.education_rank(j.education_level)
              and sp.graduation_year is not null and sp.graduation_year > extract(year from now())::int then 'partial'
         when public.education_rank(v_level) >= public.education_rank(j.education_level) then 'met'
         else 'not_met' end,
    case when j.education_level is null or j.education_level = 'none' then 'No minimum set.'
         when v_level is null then 'The profile does not state a degree we can read'
              || coalesce(' ("' || sp.degree || '")', '') || '.'
         else coalesce(sp.degree, '') || coalesce(', graduating ' || sp.graduation_year, '')
              || ' — the vacancy asks for ' || replace(j.education_level, '_', ' ') || '.' end);

  -- Skills
  select coalesce(array_agg(lower(s.skill)), '{}') into v_cand_skills
    from public.student_skills s where s.student_id = a.candidate_id;
  select coalesce(array_agg(k order by k) filter (where lower(k) = any (v_cand_skills)), '{}'),
         coalesce(array_agg(k order by k) filter (where not (lower(k) = any (v_cand_skills))), '{}')
    into v_matched, v_missing
    from unnest(coalesce(j.skills, '{}')) as k;
  v_checks := v_checks || public.eligibility_check('skills', 'Skills',
    case when coalesce(array_length(j.skills, 1), 0) = 0 then 'not_required'
         when coalesce(array_length(v_missing, 1), 0) = 0 then 'met'
         when coalesce(array_length(v_matched, 1), 0) > 0 then 'partial'
         else 'not_met' end,
    case when coalesce(array_length(j.skills, 1), 0) = 0 then 'No skills listed on the vacancy.'
         else coalesce(array_length(v_matched, 1), 0) || ' of ' || array_length(j.skills, 1) || ' listed skills'
              || case when coalesce(array_length(v_missing, 1), 0) > 0
                      then '. Missing: ' || array_to_string(v_missing, ', ') else '' end || '.' end);

  -- Location
  v_checks := v_checks || public.eligibility_check('location', 'Location',
    case when j.work_arrangement = 'remote' or j.location_city is null then 'not_required'
         when sp.location is null or btrim(sp.location) = '' then 'unknown'
         when position(lower(btrim(j.location_city)) in lower(sp.location)) > 0 then 'met'
         else 'partial' end,
    case when j.work_arrangement = 'remote' then 'Remote role.'
         when j.location_city is null then 'No city set.'
         when sp.location is null or btrim(sp.location) = '' then 'The profile has no location.'
         else 'Lives in ' || sp.location || '; the role is in ' || j.location_city || '.' end);

  -- Career track
  select name into v_job_track from public.career_tracks where id = j.career_track_id;
  v_checks := v_checks || public.eligibility_check('track', 'Career track',
    case when j.career_track_id is null then 'not_required'
         when sp.career_track_id = j.career_track_id then 'met'
         when sp.career_track_id is null then 'unknown'
         else 'partial' end,
    case when j.career_track_id is null then 'No track set.'
         when sp.career_track_id = j.career_track_id then 'Same track: ' || v_job_track || '.'
         else 'The vacancy is on the ' || coalesce(v_job_track, '—') || ' track.' end);

  -- Screening
  select count(*) filter (where q.is_required),
         count(*) filter (where q.is_required and sa.id is not null
                            and (sa.answer_text is not null or sa.answer_bool is not null or sa.answer_number is not null)),
         count(*) filter (where q.kind = 'yes_no' and q.knockout_expected is not null
                            and sa.answer_bool is distinct from q.knockout_expected)
    into v_required, v_answered, v_knockouts
    from public.job_screening_questions q
    left join public.application_screening_answers sa on sa.question_id = q.id and sa.application_id = p_app
   where q.job_id = j.id;
  v_checks := v_checks || public.eligibility_check('screening', 'Screening questions',
    case when v_required = 0 and v_knockouts = 0 then 'not_required'
         when v_knockouts > 0 or v_answered < v_required then 'not_met'
         else 'met' end,
    case when v_required = 0 and v_knockouts = 0 then 'No required questions.'
         when v_knockouts > 0 then v_knockouts || ' answer(s) did not match a required yes/no.'
         else v_answered || ' of ' || v_required || ' required questions answered.' end);

  -- Deadline
  v_checks := v_checks || public.eligibility_check('deadline', 'Applied before the deadline',
    case when j.application_deadline is null then 'not_required'
         when a.applied_at::date <= j.application_deadline::date then 'met'
         else 'not_met' end,
    case when j.application_deadline is null then 'No deadline.'
         else 'Applied ' || to_char(a.applied_at, 'DD Mon YYYY') || ', deadline '
              || to_char(j.application_deadline::date, 'DD Mon YYYY') || '.' end);

  v_overall := case
    when exists (select 1 from jsonb_array_elements(v_checks) x where x ->> 'status' = 'not_met') then 'gaps'
    when exists (select 1 from jsonb_array_elements(v_checks) x where x ->> 'status' in ('partial', 'unknown')) then 'review'
    else 'meets_all' end;

  return jsonb_build_object(
    'overall', v_overall,
    'met', (select count(*) from jsonb_array_elements(v_checks) x where x ->> 'status' = 'met'),
    'considered', (select count(*) from jsonb_array_elements(v_checks) x where x ->> 'status' <> 'not_required'),
    'checks', v_checks);
end $$;

-- Applicant table, contact-restricted.
create or replace function public.company_list_applications(
  p_org uuid,
  p_job uuid default null,
  p_status public.application_status default null,
  p_query text default null,
  p_limit int default 50,
  p_offset int default 0
) returns table (
  application_id  uuid,
  job_id          uuid,
  job_title       text,
  candidate_id    uuid,
  candidate_name  text,
  candidate_email text,
  candidate_location text,
  college         text,
  degree          text,
  graduation_year int,
  track_name      text,
  skills          text[],
  status          public.application_status,
  internal_rating int,
  applied_at      timestamptz,
  status_changed_at timestamptz,
  has_resume      boolean,
  best_ai_score   numeric,
  interview_count int,
  total_count     bigint
)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'applicant.view');
  return query
    with base as (
      select a.*, j.title as j_title
        from public.applications a
        join public.jobs j on j.id = a.job_id
       where a.org_id = p_org
         and (p_job is null or a.job_id = p_job)
         and (p_status is null or a.status = p_status)
         and (nullif(btrim(coalesce(p_query, '')), '') is null
              or exists (
                select 1 from public.profiles pr
                 where pr.id = a.candidate_id
                   and (pr.full_name ilike '%' || btrim(p_query) || '%'
                        or (pr.email ilike '%' || btrim(p_query) || '%'
                            and public.candidate_contact_released(p_org, a.candidate_id))))
              or j.title ilike '%' || btrim(p_query) || '%')
    )
    select b.id, b.job_id, b.j_title, b.candidate_id, pr.full_name,
           case when public.candidate_contact_released(p_org, b.candidate_id) then pr.email end,
           sp.location, sp.college, sp.degree, sp.graduation_year, ct.name,
           coalesce((select array_agg(s.skill order by s.skill)
                       from public.student_skills s where s.student_id = b.candidate_id), '{}'::text[]),
           b.status, b.internal_rating, b.applied_at, b.status_changed_at,
           b.resume_path is not null,
           (select max(r.score) from public.assessment_results r
             where r.student_id = b.candidate_id and not r.is_demo),
           (select count(*)::int from public.company_interviews i
             where i.application_id = b.id and i.status <> 'cancelled'),
           (select count(*) from base)
      from base b
      join public.profiles pr on pr.id = b.candidate_id
      left join public.student_profiles sp on sp.user_id = b.candidate_id
      left join public.career_tracks ct on ct.id = sp.career_track_id
     order by b.applied_at desc
     limit least(greatest(coalesce(p_limit, 50), 1), 200)
    offset greatest(coalesce(p_offset, 0), 0);
end $$;

-- Applicant detail, contact-restricted, with eligibility and interview responses.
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
               'candidate_responded_at', i.candidate_responded_at)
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

-- Candidate profile, contact-restricted.
create or replace function public.company_get_candidate(p_org uuid, p_candidate uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_applied boolean;
  v_discoverable boolean;
  v_contact boolean;
begin
  perform public.require_org_capability(p_org, 'applicant.view');

  select exists (
    select 1 from public.applications a where a.org_id = p_org and a.candidate_id = p_candidate
  ) into v_applied;
  v_discoverable := public.candidate_is_discoverable(p_candidate);
  v_contact := public.candidate_contact_released(p_org, p_candidate);

  if not v_applied and not v_discoverable then
    raise exception 'That candidate has not shared their profile with employers.' using errcode = 'GZ001';
  end if;
  -- Access through DISCOVERY carries the same two conditions as search itself: the role must allow
  -- candidate search, and the organization must be verified. Without this, an unapproved business
  -- could read discoverable profiles one id at a time even though search is closed to it.
  if not v_applied then
    if not public.org_can(p_org, 'candidate.search') then
      raise exception 'Your role does not allow candidate search.' using errcode = 'GZ001';
    end if;
    if not public.is_org_verified(p_org) then
      raise exception 'Your organization has to be verified before you can view candidate profiles.'
        using errcode = 'GZ001';
    end if;
  end if;

  return (
    select jsonb_build_object(
      'candidate_id', pr.id,
      'full_name', pr.full_name,
      -- Released at the shortlist stage of a verified organization only.
      'email', case when v_contact then pr.email end,
      'phone', case when v_contact then pr.phone end,
      'contact_released', v_contact,
      'college', sp.college, 'degree', sp.degree, 'branch', sp.branch,
      'graduation_year', sp.graduation_year, 'location', sp.location, 'bio', sp.bio,
      'github_url', sp.github_url, 'linkedin_url', sp.linkedin_url, 'portfolio_url', sp.portfolio_url,
      'career_track', (select name from public.career_tracks where id = sp.career_track_id),
      'has_resume', sp.resume_path is not null,
      'skills', coalesce((select jsonb_agg(s.skill order by s.skill)
                            from public.student_skills s where s.student_id = pr.id), '[]'::jsonb),
      'projects', coalesce((select jsonb_agg(jsonb_build_object(
                              'title', p.title, 'description', p.description, 'url', p.url))
                            from public.student_projects p where p.student_id = pr.id), '[]'::jsonb),
      'experiences', coalesce((select jsonb_agg(jsonb_build_object(
                              'organization', e.organization, 'role_title', e.role_title,
                              'start_date', e.start_date, 'end_date', e.end_date,
                              'description', e.description))
                            from public.student_experiences e where e.student_id = pr.id), '[]'::jsonb),
      'assessments', coalesce((select jsonb_agg(jsonb_build_object(
                              'kind', t.kind, 'track', ct.name, 'score', r.score,
                              'dimension_scores', r.dimension_scores, 'created_at', r.created_at)
                            order by r.created_at desc)
                            from public.assessment_results r
                            join public.assessment_sessions ss on ss.id = r.session_id
                            join public.assessment_templates t on t.id = ss.template_id
                            left join public.career_tracks ct on ct.id = t.career_track_id
                           where r.student_id = pr.id and not r.is_demo), '[]'::jsonb),
      'applications', coalesce((select jsonb_agg(jsonb_build_object(
                              'application_id', a.id, 'job_title', j.title,
                              'status', a.status, 'applied_at', a.applied_at)
                            order by a.applied_at desc)
                            from public.applications a
                            join public.jobs j on j.id = a.job_id
                           where a.org_id = p_org and a.candidate_id = pr.id), '[]'::jsonb)
    )
    from public.profiles pr
    left join public.student_profiles sp on sp.user_id = pr.id
    where pr.id = p_candidate
  );
end $$;

-- ---------------------------------------------------------------------------
-- 3. Interview responses
-- ---------------------------------------------------------------------------
alter table public.company_interviews
  add column if not exists candidate_response text not null default 'pending'
    check (candidate_response in ('pending', 'accepted', 'declined', 'reschedule_requested')),
  add column if not exists candidate_response_note text
    check (candidate_response_note is null or char_length(candidate_response_note) <= 1000),
  add column if not exists candidate_responded_at timestamptz;

-- A new time is a new request: the earlier answer no longer applies.
create or replace function public.reset_interview_response()
returns trigger language plpgsql set search_path = public as $$
begin
  if new.scheduled_at is distinct from old.scheduled_at then
    new.candidate_response := 'pending';
    new.candidate_response_note := null;
    new.candidate_responded_at := null;
  end if;
  return new;
end $$;
drop trigger if exists company_interviews_reset_response on public.company_interviews;
create trigger company_interviews_reset_response before update on public.company_interviews
  for each row execute function public.reset_interview_response();

create or replace function public.candidate_respond_interview(
  p_interview uuid, p_response text, p_note text default null
) returns void language plpgsql security definer set search_path = public as $$
declare
  i public.company_interviews;
  a public.applications;
  v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 1000);
  v_job text;
  v_name text;
  v_body text;
  v_uid uuid;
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
  if p_response in ('declined', 'reschedule_requested') and coalesce(char_length(v_note), 0) < 3 then
    raise exception 'Add a short note so the employer knows why or which times suit you.' using errcode = 'GZ001';
  end if;
  if i.candidate_response = p_response and i.candidate_response_note is not distinct from v_note then
    return;
  end if;

  update public.company_interviews
     set candidate_response = p_response, candidate_response_note = v_note, candidate_responded_at = now()
   where id = p_interview;

  select j.title into v_job from public.jobs j where j.id = a.job_id;
  select coalesce(full_name, 'The candidate') into v_name from public.profiles where id = a.candidate_id;
  v_body := v_name || case p_response
      when 'accepted' then ' accepted '
      when 'declined' then ' declined '
      else ' asked for another time for ' end
    || i.round_name || ' on ' || to_char(i.scheduled_at, 'DD Mon YYYY at HH24:MI') || ' UTC.'
    || coalesce(' "' || v_note || '"', '');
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
  can_respond  boolean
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
            and a.status not in ('withdrawn', 'rejected', 'hired'))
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
  candidate_responded_at timestamptz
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
           i.candidate_response, i.candidate_response_note, i.candidate_responded_at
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

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.candidate_contact_released(uuid, uuid), public.application_eligibility(uuid),
  public.reset_interview_response(),
  public.candidate_respond_interview(uuid, text, text), public.my_interviews(),
  public.company_list_interviews(uuid, timestamptz, timestamptz, public.interview_status)
  from public, anon, authenticated;
grant execute on function
  public.candidate_respond_interview(uuid, text, text), public.my_interviews(),
  public.company_list_interviews(uuid, timestamptz, timestamptz, public.interview_status)
  to authenticated;
grant execute on function public.education_rank(text), public.degree_level(text),
  public.eligibility_check(text, text, text, text) to authenticated;
