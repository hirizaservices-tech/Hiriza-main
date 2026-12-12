-- HIRIZA Company Side privacy and concurrency hardening (2026-11-29).
-- Scope: Company Side V1 and the public job endpoints that directly serve its vacancies.
-- Existing candidate-owned Storage access is retained. Company resume reads must use the
-- company-resume-url Edge Function so authorization, access logging and five-minute expiry
-- cannot be bypassed with a direct Storage API request.

-- HZ-02: remove the employer direct-read path. Candidate self-read policy remains intact.
drop policy if exists resumes_select_employer on storage.objects;

-- HZ-01: close direct PostgREST identity lookup paths left open by older grants.
-- The earlier migrations granted table-level SELECT on jobs to anon/authenticated. A
-- column-level REVOKE of org_id does NOT override that table-level grant in PostgreSQL,
-- so it would still expose org_id through REST. All client job reads use the SECURITY
-- DEFINER search_jobs/get_job RPCs; revoke direct table SELECT for every client role.
revoke select on table public.jobs from public, anon, authenticated;
revoke select (org_id) on table public.jobs from public, anon, authenticated;

-- Organization identity is delivered through authenticated Company RPCs and, after applying,
-- the candidate's own application/interview RPCs. It is not a public organization directory.
revoke select on table public.organizations from anon;
revoke select (id, slug, name, tagline, description, industry, founded_year, linkedin_url,
               careers_url, logo_path, verification_status, verified_at, created_at, updated_at)
  on table public.organizations from anon;
drop policy if exists orgs_select_verified on public.organizations;

-- Office locations remain readable by active company members only, never by public job visitors.
drop policy if exists org_locations_select_public on public.organization_locations;
revoke select on table public.organization_locations from anon;

-- HZ-01/HZ-05: public job endpoints stay anonymous; date-only deadlines use India business time.
-- Date-only application deadlines are interpreted in the HIRIZA India MVP business timezone.
create or replace function public.search_jobs(
  p_query     text default null,
  p_track     uuid default null,
  p_employment public.employment_type default null,
  p_arrangement public.work_arrangement default null,
  p_level     public.experience_level default null,
  p_location  text default null,
  p_limit     int default 20,
  p_offset    int default 0
) returns table (
  job_id           uuid,
  title            text,
  org_id           uuid,
  org_name         text,
  org_logo_path    text,
  org_industry     text,
  track_name       text,
  employment_type  public.employment_type,
  work_arrangement public.work_arrangement,
  experience_level public.experience_level,
  location_city    text,
  location_country text,
  salary_min       numeric,
  salary_max       numeric,
  salary_currency  text,
  salary_period    text,
  skills           text[],
  published_at     timestamptz,
  application_deadline date,
  applicant_count  int,
  total_count      bigint
)
language sql stable security definer set search_path = public as $$
  with base as (
    select j.*, o.name as o_name, o.logo_path as o_logo, o.industry as o_industry, ct.name as ct_name
      from public.jobs j
      join public.organizations o on o.id = j.org_id
      left join public.career_tracks ct on ct.id = j.career_track_id
     where j.status = 'published'
       -- Not past its 45-day expiry, even if the hourly sweep has not run yet.
       and (j.expires_at is null or j.expires_at > now())
       and o.verification_status = 'verified'
       and (j.application_deadline is null or j.application_deadline >= (now() at time zone 'Asia/Kolkata')::date)
       and (p_track is null or j.career_track_id = p_track)
       and (p_employment is null or j.employment_type = p_employment)
       and (p_arrangement is null or j.work_arrangement = p_arrangement)
       and (p_level is null or j.experience_level = p_level)
       and (nullif(btrim(coalesce(p_location, '')), '') is null
            or j.location_city    ilike '%' || btrim(p_location) || '%'
            or j.location_country ilike '%' || btrim(p_location) || '%')
       and (nullif(btrim(coalesce(p_query, '')), '') is null
            or j.title ilike '%' || btrim(p_query) || '%'
            or (public.is_org_member(o.id) and o.name ilike '%' || btrim(p_query) || '%')
            or exists (select 1 from unnest(j.skills) s where s ilike '%' || btrim(p_query) || '%'))
  )
  select b.id, b.title,
         case when public.is_org_member(b.org_id) then b.org_id else null::uuid end,
         case when public.is_org_member(b.org_id) then b.o_name else 'Confidential employer' end,
         case when public.is_org_member(b.org_id) then b.o_logo else null::text end,
         case when public.is_org_member(b.org_id) then b.o_industry else null::text end,
         b.ct_name,
         b.employment_type, b.work_arrangement, b.experience_level,
         b.location_city, b.location_country,
         case when b.salary_is_public then b.salary_min end,
         case when b.salary_is_public then b.salary_max end,
         case when b.salary_is_public then b.salary_currency end,
         case when b.salary_is_public then b.salary_period end,
         b.skills, b.published_at, b.application_deadline,
         (select count(*)::int from public.applications a where a.job_id = b.id),
         (select count(*) from base)
    from base b
   order by b.published_at desc nulls last
   limit least(greatest(coalesce(p_limit, 20), 1), 50)
  offset greatest(coalesce(p_offset, 0), 0)
$$;

create or replace function public.get_job(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  j public.jobs;
  o public.organizations;
  v_is_member boolean;
  st public.organization_settings;
  v_app jsonb;
  v_can_view_org boolean := false;
begin
  select * into j from public.jobs where id = p_job;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  select * into o from public.organizations where id = j.org_id;
  v_is_member := public.is_org_member(j.org_id);
  select * into st from public.organization_settings where org_id = j.org_id;

  select jsonb_build_object('id', a.id, 'status', a.status, 'applied_at', a.applied_at)
    into v_app
    from public.applications a
   where a.job_id = p_job and a.candidate_id = auth.uid();

  -- Employer identity is never disclosed through candidate-facing job endpoints.
  -- Only authenticated members of this organization may see its identifying details.
  v_can_view_org := v_is_member;

  -- A draft, paused or closed vacancy is visible to its own team, and to a candidate who already
  -- applied to it: pausing a vacancy must not hide the advert from the people in its pipeline.
  if not v_is_member and v_app is null
     and (not public.job_is_live(j) or o.verification_status <> 'verified') then
    raise exception 'That vacancy is not open.' using errcode = 'GZ001';
  end if;

  return jsonb_build_object(
    'job', jsonb_build_object(
      'id', j.id, 'title', j.title, 'description', j.description,
      'responsibilities', j.responsibilities, 'requirements', j.requirements, 'benefits', j.benefits,
      'employment_type', j.employment_type, 'work_arrangement', j.work_arrangement,
      'experience_level', j.experience_level, 'location_city', j.location_city,
      'location_state', j.location_state, 'location_area', j.location_area,
      'additional_locations', j.additional_locations, 'location_country', j.location_country,
      'min_experience_years', j.min_experience_years, 'max_experience_years', j.max_experience_years,
      'hiring_rounds', j.hiring_rounds, 'working_days', j.working_days, 'joining_urgency', j.joining_urgency,
      'salary_min', case when j.salary_is_public or v_is_member then j.salary_min end,
      'salary_max', case when j.salary_is_public or v_is_member then j.salary_max end,
      'salary_currency', case when j.salary_is_public or v_is_member then j.salary_currency end,
      'salary_period', case when j.salary_is_public or v_is_member then j.salary_period end,
      'skills', j.skills, 'openings', j.openings, 'status', j.status,
      'published_at', j.published_at, 'application_deadline', j.application_deadline,
      'career_track', (select name from public.career_tracks where id = j.career_track_id),
      'category', j.category, 'education_level', j.education_level, 'education_details', j.education_details,
      'working_hours', j.working_hours, 'shift_type', j.shift_type, 'travel_required', j.travel_required,
      'working_conditions', j.working_conditions, 'expires_at', j.expires_at
    ),
    'organization', jsonb_build_object(
      'id', case when v_can_view_org then o.id end,
      'name', case when v_can_view_org then o.name else 'Confidential employer' end,
      'slug', case when v_can_view_org then o.slug end,
      'tagline', case when v_can_view_org then o.tagline end,
      'description', case when v_can_view_org then o.description end,
      'industry', case when v_can_view_org then o.industry end,
      'company_size', case when v_can_view_org and (coalesce(st.show_company_size, true) or v_is_member) then o.company_size end,
      'website_url', case when v_can_view_org and (coalesce(st.show_website, true) or v_is_member) then o.website_url end,
      'logo_path', case when v_can_view_org then o.logo_path end,
      'verification_status', o.verification_status,
      'locations', case when not v_can_view_org or (not coalesce(st.show_office_locations, true) and not v_is_member)
        then '[]'::jsonb else coalesce((
          select jsonb_agg(jsonb_build_object('city', l.city, 'region', l.region, 'country', l.country)
                            order by l.is_headquarters desc)
            from public.organization_locations l where l.org_id = o.id), '[]'::jsonb) end
    ),
    'screening_questions', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', q.id, 'position', q.position, 'prompt', q.prompt,
               'kind', q.kind, 'options', q.options, 'is_required', q.is_required,
               'knockout_expected', case when v_is_member then q.knockout_expected end)
             order by q.position)
        from public.job_screening_questions q where q.job_id = p_job), '[]'::jsonb),
    'my_application', v_app,
    'is_team_member', v_is_member,
    -- Team-only fields for the editor (column privileges keep them off the table API).
    'team', case when v_is_member then jsonb_build_object(
      'hiring_manager_id', j.hiring_manager_id, 'risk_flags', j.risk_flags, 'review_note', j.review_note,
      'submitted_for_review_at', j.submitted_for_review_at, 'approved_at', j.approved_at,
      'renewal_count', j.renewal_count, 'auto_reject_ineligible', j.auto_reject_ineligible) end
  );
end $$;

-- HZ-03: reject legacy over-limit jobs on duplication rather than silently dropping questions.
create or replace function public.company_duplicate_job(p_job uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_new uuid;
  v_question_count integer := 0;
begin
  select * into j from public.jobs where id = p_job for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(j.org_id, 'job.write');

  select count(*) into v_question_count
    from public.job_screening_questions where job_id = p_job;
  if v_question_count > 5 then
    raise exception 'This older vacancy has more than five screening questions. It cannot be duplicated until its screening questions are reviewed.' using errcode = 'GZ001';
  end if;

  insert into public.jobs (
    org_id, title, description, responsibilities, requirements, benefits, career_track_id,
    employment_type, work_arrangement, experience_level, location_city, location_state, location_area,
    location_country, additional_locations, min_experience_years, max_experience_years, hiring_rounds,
    working_days, joining_urgency, salary_min, salary_max, salary_currency, salary_period, salary_is_public,
    openings, skills, application_deadline, hiring_manager_id, created_by, status,
    category, education_level, education_details, working_hours, shift_type, travel_required,
    working_conditions, auto_reject_ineligible
  ) values (
    j.org_id, left(j.title || ' (copy)', 160), j.description, j.responsibilities, j.requirements,
    j.benefits, j.career_track_id, j.employment_type, j.work_arrangement, j.experience_level,
    j.location_city, j.location_state, j.location_area, j.location_country, j.additional_locations,
    j.min_experience_years, j.max_experience_years, j.hiring_rounds, j.working_days, j.joining_urgency,
    j.salary_min, j.salary_max,
    j.salary_currency, j.salary_period, j.salary_is_public, j.openings, j.skills,
    null,
    (select m.user_id from public.organization_members m
      where m.org_id = j.org_id and m.user_id = j.hiring_manager_id and m.status = 'active'),
    auth.uid(), 'draft',
    j.category, j.education_level, j.education_details, j.working_hours, j.shift_type,
    j.travel_required, j.working_conditions, j.auto_reject_ineligible
  ) returning id into v_new;

  insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required, knockout_expected)
  select v_new, q.position, q.prompt, q.kind, q.options, q.is_required, q.knockout_expected
    from public.job_screening_questions q where q.job_id = p_job;

  perform public.org_audit(j.org_id, 'job.duplicated', 'jobs', v_new::text, jsonb_build_object('from', p_job));
  return v_new;
end $$;

-- HZ-03: enforce the five-question ceiling for new question rows at the data boundary.
create or replace function public.enforce_job_screening_question_limit()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_existing integer;
  v_job_id uuid := new.job_id;
begin
  if new.position < 1 or new.position > 5 then
    raise exception 'A vacancy can have up to five screening questions.' using errcode = 'GZ001';
  end if;

  -- Serialize direct inserts as well as RPC-based edits. The parent job row is
  -- the common lock used by apply_to_job() and company_set_screening_questions().
  perform 1 from public.jobs where id = v_job_id for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;

  if tg_op = 'UPDATE' then
    select count(*) into v_existing
      from public.job_screening_questions q
     where q.job_id = new.job_id and q.id <> new.id;
  else
    select count(*) into v_existing
      from public.job_screening_questions q
     where q.job_id = new.job_id;
  end if;

  if v_existing >= 5 then
    raise exception 'A vacancy can have up to five screening questions.' using errcode = 'GZ001';
  end if;
  return new;
end $$;
revoke all on function public.enforce_job_screening_question_limit() from public, anon, authenticated;
drop trigger if exists job_screening_question_limit on public.job_screening_questions;
create trigger job_screening_question_limit
  before insert or update of job_id, position on public.job_screening_questions
  for each row execute function public.enforce_job_screening_question_limit();

-- HZ-04: serialize the company edit operation on the job row.
create or replace function public.company_set_screening_questions(p_job uuid, p_questions jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_org uuid;
  v_status public.job_status;
  v_job public.jobs;
  q jsonb;
  v_pos int := 0;
  v_kind public.screening_answer_kind;
  v_options text[];
begin
  select * into v_job from public.jobs where id = p_job for update;
  v_org := v_job.org_id;
  v_status := v_job.status;
  if v_org is null then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'job.write');
  if jsonb_typeof(coalesce(p_questions, '[]'::jsonb)) <> 'array' then
    raise exception 'Send the questions as a list.' using errcode = 'GZ001';
  end if;
  if jsonb_array_length(p_questions) > 5 then
    raise exception 'Add up to 5 screening questions.' using errcode = 'GZ001';
  end if;
  -- Changing the questions after people have applied would strand their answers.
  if exists (select 1 from public.applications where job_id = p_job) then
    raise exception 'Candidates have already answered these questions, so they can no longer change.' using errcode = 'GZ001';
  end if;

  delete from public.job_screening_questions where job_id = p_job;

  for q in select * from jsonb_array_elements(p_questions) loop
    v_pos := v_pos + 1;
    v_kind := coalesce(nullif(q ->> 'kind', ''), 'short_text')::public.screening_answer_kind;
    v_options := coalesce(
      (select array_agg(left(btrim(o), 120)) from jsonb_array_elements_text(
          case when jsonb_typeof(q -> 'options') = 'array' then q -> 'options' else '[]'::jsonb end
        ) o where btrim(o) <> ''),
      '{}'::text[]
    );
    if v_kind = 'single_choice' and coalesce(array_length(v_options, 1), 0) < 2 then
      raise exception 'A multiple-choice question needs at least two options.' using errcode = 'GZ001';
    end if;
    if coalesce(btrim(q ->> 'prompt'), '') = '' then
      raise exception 'Every screening question needs a prompt.' using errcode = 'GZ001';
    end if;

    insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required, knockout_expected)
    values (p_job, v_pos, left(btrim(q ->> 'prompt'), 500), v_kind, v_options,
            coalesce((q ->> 'is_required')::boolean, true),
            case when v_kind = 'yes_no' then (q ->> 'knockout_expected')::boolean else null end);
  end loop;

  perform public.org_audit(v_org, 'job.screening_updated', 'jobs', p_job::text,
                           jsonb_build_object('count', v_pos));
end $$;

-- HZ-04/HZ-05: application takes the same row lock and evaluates the date in Asia/Kolkata.
create or replace function public.apply_to_job(
  p_job uuid,
  p_cover_note text default null,
  p_answers jsonb default '[]'::jsonb
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_app uuid;
  v_resume text;
  a jsonb;
  v_q public.job_screening_questions;
  v_missing int;
  v_knockout boolean := false;
  v_elig jsonb;
  v_gaps text[];
begin
  -- The whole body runs in one block so the two errors a double click or a malformed
  -- answer can raise are turned into the same plain messages as the checks below.
  begin
  if not public.is_active_student() then
    raise exception 'Sign in with your job seeker account to apply.' using errcode = 'GZ001';
  end if;

  -- Serialize applications with screening-question edits on the same job row.
  select * into j from public.jobs where id = p_job for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  if not public.job_is_live(j) then
    raise exception 'This vacancy is not accepting applications.' using errcode = 'GZ001';
  end if;
  if not public.is_org_verified(j.org_id) then
    raise exception 'This employer is not verified, so applications are closed.' using errcode = 'GZ001';
  end if;
  if j.application_deadline is not null and j.application_deadline < (now() at time zone 'Asia/Kolkata')::date then
    raise exception 'The deadline for this vacancy has passed.' using errcode = 'GZ001';
  end if;
  if exists (select 1 from public.applications where job_id = p_job and candidate_id = auth.uid()) then
    raise exception 'You have already applied to this vacancy.' using errcode = 'GZ001';
  end if;

  select resume_path into v_resume from public.student_profiles where user_id = auth.uid();
  if v_resume is null then
    raise exception 'Upload your resume on your profile before applying.' using errcode = 'GZ001';
  end if;

  if jsonb_typeof(coalesce(p_answers, '[]'::jsonb)) <> 'array' then
    raise exception 'Send your answers as a list.' using errcode = 'GZ001';
  end if;

  insert into public.applications (job_id, org_id, candidate_id, resume_path, cover_note, status)
  values (p_job, j.org_id, auth.uid(), v_resume,
          nullif(btrim(p_cover_note), ''), 'submitted')
  returning id into v_app;

  for a in select * from jsonb_array_elements(coalesce(p_answers, '[]'::jsonb)) loop
    select * into v_q from public.job_screening_questions
     where id = nullif(a ->> 'question_id', '')::uuid and job_id = p_job;
    if v_q.id is null then
      raise exception 'One of the answers does not match this vacancy.' using errcode = 'GZ001';
    end if;
    insert into public.application_screening_answers (application_id, question_id, answer_text, answer_bool, answer_number)
    values (v_app, v_q.id,
            case when v_q.kind in ('short_text','long_text','single_choice') then left(btrim(a ->> 'answer_text'), 4000) end,
            case when v_q.kind = 'yes_no'  then (a ->> 'answer_bool')::boolean end,
            case when v_q.kind = 'number'  then nullif(a ->> 'answer_number', '')::numeric end)
    on conflict (application_id, question_id) do update
      set answer_text = excluded.answer_text, answer_bool = excluded.answer_bool, answer_number = excluded.answer_number;

    if v_q.kind = 'single_choice' and coalesce(array_length(v_q.options, 1), 0) > 0
       and not (btrim(coalesce(a ->> 'answer_text', '')) = any (v_q.options)) then
      raise exception 'Choose one of the given options.' using errcode = 'GZ001';
    end if;
    if v_q.kind = 'yes_no' and v_q.knockout_expected is not null
       and (a ->> 'answer_bool')::boolean is distinct from v_q.knockout_expected then
      v_knockout := true;
    end if;
  end loop;

  select count(*) into v_missing
    from public.job_screening_questions q
   where q.job_id = p_job and q.is_required
     and not exists (
       select 1 from public.application_screening_answers s
        where s.application_id = v_app and s.question_id = q.id
          and (s.answer_text is not null or s.answer_bool is not null or s.answer_number is not null));
  if v_missing > 0 then
    raise exception 'Answer every required screening question.' using errcode = 'GZ001';
  end if;

  insert into public.application_status_history (application_id, from_status, to_status, changed_by, actor_side)
  values (v_app, null, 'submitted', auth.uid(), 'candidate');

  -- A knockout answer rejects the application immediately and says so plainly.
  if v_knockout then
    update public.applications
       set status = 'rejected', status_changed_at = now(),
           rejection_reason = 'Did not meet a required screening condition.'
     where id = v_app;
    insert into public.application_status_history (application_id, from_status, to_status, changed_by, actor_side, note)
    values (v_app, 'submitted', 'rejected', null, 'system', 'Automatic: required screening condition not met.');
  end if;

  -- The employer asked for automatic rejection when a stated minimum is clearly not met.
  -- Only a definite "not met" on experience or education counts. A profile that simply
  -- does not say (status "unknown") is never rejected, and skills, location and career
  -- track stay advisory, because partial matches there are normal.
  if j.auto_reject_ineligible and not v_knockout then
    v_elig := public.application_eligibility(v_app);
    select coalesce(array_agg(c ->> 'label' order by c ->> 'label'), '{}') into v_gaps
      from jsonb_array_elements(v_elig -> 'checks') c
     where c ->> 'key' in ('experience', 'education') and c ->> 'status' = 'not_met';
    if cardinality(v_gaps) > 0 then
      update public.applications
         set status = 'rejected', status_changed_at = now(),
             rejection_reason = 'Automatic: did not meet the minimum ' || lower(array_to_string(v_gaps, ' and ')) || '.',
             candidate_message = 'Thank you for applying. This vacancy has a minimum '
               || lower(array_to_string(v_gaps, ' and '))
               || ' requirement that your Hiriza profile does not show yet, so the application was not taken forward. '
               || 'If your profile is out of date, update it and apply to other vacancies.'
       where id = v_app;
      insert into public.application_status_history (application_id, from_status, to_status, changed_by, actor_side, note)
      values (v_app, 'submitted', 'rejected', null, 'system',
              'Automatic: minimum ' || lower(array_to_string(v_gaps, ' and ')) || ' not met.');
    end if;
  end if;

  return v_app;
  exception
    when unique_violation then
      -- Two "Apply" clicks at the same moment: both passed the check above, the
      -- table's UNIQUE (job_id, candidate_id) stopped the second one.
      raise exception 'You have already applied to this vacancy.' using errcode = 'GZ001';
    when invalid_text_representation or numeric_value_out_of_range then
      raise exception 'One of your answers is not in the right format. Check it and try again.' using errcode = 'GZ001';
  end;
end $$;

-- HZ-05: scheduler uses the same business-date boundary as discovery and application.
create or replace function public.process_job_lifecycle()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_reminded int := 0;
  v_expired int := 0;
  v_deadline_closed int := 0;
begin
  perform public.set_job_actor('system', 'Job lifecycle scheduler.');

  for j in select * from public.jobs
            where status in ('published', 'paused')
              and application_deadline is not null
              and application_deadline < (now() at time zone 'Asia/Kolkata')::date
            for update skip locked loop
    update public.jobs
       set status = 'closed', closed_at = coalesce(closed_at, now())
     where id = j.id;
    perform public.notify_job_team(j, 'job_closed', 'Vacancy closed: ' || j.title,
      'The application deadline has passed. New applications are closed; applications already received remain in your pipeline.');
    perform public.org_audit(j.org_id, 'job.deadline_closed', 'jobs', j.id::text,
      jsonb_build_object('application_deadline', j.application_deadline, 'reason', 'application_deadline_passed'));
    v_deadline_closed := v_deadline_closed + 1;
  end loop;

  for j in select * from public.jobs
            where status in ('published', 'paused') and expires_at <= now()
            for update skip locked loop
    update public.jobs set status = 'expired' where id = j.id;
    perform public.notify_job_team(j, 'job_expired', 'Vacancy expired: ' || j.title,
      'It reached 45 days and is no longer visible. Renew it to run it for another 45 days.');
    perform public.org_audit(j.org_id, 'job.expired', 'jobs', j.id::text, '{}'::jsonb);
    v_expired := v_expired + 1;
  end loop;

  for j in select * from public.jobs
            where status in ('published', 'paused')
              and expires_at <= now() + interval '10 days'
              and expiry_reminder_sent_at is null
            for update skip locked loop
    update public.jobs set expiry_reminder_sent_at = now() where id = j.id;
    perform public.notify_job_team(j, 'job_expiring', 'Vacancy expires soon: ' || j.title,
      'It expires on ' || to_char(j.expires_at, 'DD Mon YYYY') || '. Renew it to keep it live.');
    v_reminded := v_reminded + 1;
  end loop;

  return jsonb_build_object(
    'deadline_closed', v_deadline_closed,
    'expired', v_expired,
    'reminded', v_reminded,
    'ran_at', now()
  );
end $$;

-- HZ-08: normalize phone punctuation and URL encoding before fraud heuristics.
create or replace function public.job_fraud_screen(j public.jobs)
returns jsonb language plpgsql immutable set search_path = public as $$
declare
  v_text text := lower(concat_ws(' ', j.title, j.description, j.responsibilities, j.requirements,
                                 j.benefits, j.working_conditions, j.education_details));
  v_phone_scan text := v_text;
  v_next text;
  v_url_scan text := v_text;
  v_blocking text[] := '{}';
  v_warnings text[] := '{}';
  v_caps numeric;
begin
  -- Refused: legitimate employers never charge candidates or ask for banking secrets.
  if v_text ~ '(registration|processing|training|joining|security|application|onboarding|interview|kit|uniform|verification)[[:space:]]+(fee|fees|charge|charges|deposit|amount)'
     or v_text ~ '(refundable|security|caution)[[:space:]]+deposit'
     or v_text ~ 'pay[[:space:]]+(a[[:space:]]+|the[[:space:]]+|an[[:space:]]+)?(small[[:space:]]+|nominal[[:space:]]+|one[- ]time[[:space:]]+)?(fee|amount|deposit|charge)'
     or v_text ~ '(fee|deposit|payment)[[:space:]]+(is[[:space:]]+)?(required|mandatory|payable)[[:space:]]+(to|before|for)[[:space:]]+(apply|join|interview|selection)' then
    v_blocking := array_append(v_blocking, 'Asks candidates to pay a fee or deposit. Hiriza does not allow charging applicants.');
  end if;
  if v_text ~ '(share|send|provide|give)[[:space:]]+(us[[:space:]]+)?(your[[:space:]]+)?(otp|one[- ]time password|cvv|atm pin|upi pin|net ?banking password|bank password)' then
    v_blocking := array_append(v_blocking, 'Asks candidates for an OTP, PIN or banking password.');
  end if;

  -- Block personal phone numbers and WhatsApp links in job adverts, as required by the MVP guide.
  -- Collapse punctuation/spacing only when it occurs between digits. This catches
  -- common variants such as +91 (98765) 43210 without joining unrelated prose numbers.
  loop
    v_next := regexp_replace(v_phone_scan, '([0-9])[[:space:][:punct:]]+([0-9])', '\1\2', 'g');
    exit when v_next = v_phone_scan;
    v_phone_scan := v_next;
  end loop;
  if v_phone_scan ~ '(^|[^0-9])((\+?91|0091)?[6-9][0-9]{9})([^0-9]|$)' then
    v_blocking := array_append(v_blocking, 'Contains a personal mobile number. Keep candidate contact inside Hiriza.');
  end if;

  -- Normalize common URL-encoded separators and whitespace before detecting WhatsApp links.
  v_url_scan := replace(replace(replace(replace(v_url_scan, '%2e', '.'), '%2f', '/'), '%3a', ':'), '%3f', '?');
  v_url_scan := regexp_replace(v_url_scan, '[[:space:][:cntrl:]]+', '', 'g');
  if v_url_scan ~ '(wa\.me/|api\.whatsapp\.com/send|chat\.whatsapp\.com/|whatsapp\.com/)' then
    v_blocking := array_append(v_blocking, 'Contains a WhatsApp contact link. Candidates must apply through Hiriza.');
  end if;

  -- Flagged for moderator review (not an automatic block).
  if v_text ~ '(telegram|signal)[[:space:]:]' or v_text ~ '(whats ?app)[[:space:]:]' then
    v_warnings := array_append(v_warnings, 'Directs candidates to a messaging app instead of applying through Hiriza.');
  end if;
  if v_text ~ '[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}' then
    v_warnings := array_append(v_warnings, 'Contains an email address. Candidates should apply through Hiriza.');
  end if;
  if v_text ~ '(bit\.ly|tinyurl|t\.co/|goo\.gl|cutt\.ly|rb\.gy|is\.gd)' then
    v_warnings := array_append(v_warnings, 'Contains a shortened link, which hides where it leads.');
  end if;
  if v_text ~ '(guaranteed|assured)[[:space:]]+(income|earnings|salary|job|placement)'
     or v_text ~ 'earn[[:space:]]+(up[[:space:]]+to[[:space:]]+)?(rs\.?|inr|₹|\$)?[[:space:]]*[0-9,]+[[:space:]]*(per|a|/)[[:space:]]*(day|week)' then
    v_warnings := array_append(v_warnings, 'Promises guaranteed or per-day earnings, a common scam pattern.');
  end if;
  if v_text ~ '(aadhaar|aadhar|pan card|passport)[[:space:]]+(number|copy|details)' then
    v_warnings := array_append(v_warnings, 'Asks for identity documents in the advert itself.');
  end if;

  if j.salary_min is not null and j.salary_max is not null and j.salary_min > 0
     and j.salary_max > j.salary_min * 4 then
    v_warnings := array_append(v_warnings, 'The pay range is unusually wide (top more than four times the bottom).');
  end if;
  if coalesce(j.salary_currency, 'INR') = 'INR' and j.experience_level in ('intern', 'entry') and (
        (j.salary_period = 'year'  and coalesce(j.salary_max, j.salary_min) > 5000000) or
        (j.salary_period = 'month' and coalesce(j.salary_max, j.salary_min) > 400000) or
        (j.salary_period = 'hour'  and coalesce(j.salary_max, j.salary_min) > 5000)) then
    v_warnings := array_append(v_warnings, 'The pay is far above the usual range for an entry-level role.');
  end if;

  -- Shouting. Only judged on adverts long enough for it to mean something.
  if char_length(j.description) >= 80 then
    v_caps := char_length(regexp_replace(j.description, '[^A-Z]', '', 'g'))::numeric
            / greatest(char_length(regexp_replace(j.description, '[^A-Za-z]', '', 'g')), 1);
    if v_caps > 0.6 then
      v_warnings := array_append(v_warnings, 'Most of the description is in capital letters.');
    end if;
  end if;

  return jsonb_build_object('blocking', to_jsonb(v_blocking), 'warnings', to_jsonb(v_warnings));
end $$;

-- HZ-01: preserve the approved disclosure boundary. Public job views remain anonymous;
-- an applicant may identify the employer on their own application/interview views after applying.
create or replace function public.my_applications()
returns table (
  application_id uuid,
  job_id uuid,
  job_title text,
  org_name text,
  org_logo_path text,
  location_city text,
  location_country text,
  employment_type public.employment_type,
  work_arrangement public.work_arrangement,
  status public.application_status,
  applied_at timestamptz,
  status_changed_at timestamptz,
  candidate_message text,
  interview_count int,
  next_interview_at timestamptz
)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select a.id, j.id, j.title, o.name, o.logo_path,
           j.location_city, j.location_country, j.employment_type, j.work_arrangement,
           a.status, a.applied_at, a.status_changed_at, a.candidate_message,
           (select count(*)::int from public.company_interviews i
             where i.application_id = a.id and i.status <> 'cancelled'),
           (select min(i.scheduled_at) from public.company_interviews i
             where i.application_id = a.id and i.status in ('scheduled','rescheduled')
               and i.scheduled_at >= now())
      from public.applications a
      join public.jobs j on j.id = a.job_id
      join public.organizations o on o.id = a.org_id
     where a.candidate_id = auth.uid()
     order by a.status_changed_at desc;
end $$;

-- Keep the expanded candidate response contract introduced in migration 0025. This function
-- only returns interviews tied to an application, so employer disclosure follows the Build Guide's
-- post-application rule. Its return shape is unchanged, so CREATE OR REPLACE preserves the existing ACL.

-- Preserve the complete 18-column contract introduced by migration 0025.
-- CREATE OR REPLACE retains existing function privileges and dependencies.
create or replace function public.my_interviews()
returns table (
  interview_id uuid,
  job_title text,
  org_name text,
  round_name text,
  mode public.interview_mode,
  status public.interview_status,
  scheduled_at timestamptz,
  duration_minutes int,
  timezone text,
  meeting_url text,
  location text,
  instructions text,
  cancel_reason text,
  candidate_response text,
  candidate_response_note text,
  candidate_responded_at timestamptz,
  can_respond boolean,
  candidate_suggested_slots timestamptz[]
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  return query
    select
      i.id,
      j.title,
      o.name,
      i.round_name,
      i.mode,
      i.status,
      i.scheduled_at,
      i.duration_minutes,
      i.timezone,
      i.meeting_url,
      i.location,
      i.instructions,
      i.cancel_reason,
      i.candidate_response,
      i.candidate_response_note,
      i.candidate_responded_at,
      (
        i.status in ('scheduled', 'rescheduled')
        and i.scheduled_at > now()
        and a.status not in ('withdrawn', 'rejected', 'hired')
      ),
      i.candidate_suggested_slots
    from public.company_interviews i
    join public.applications a on a.id = i.application_id
    join public.jobs j on j.id = a.job_id
    join public.organizations o on o.id = i.org_id
    where a.candidate_id = auth.uid()
    order by i.scheduled_at desc;
end;
$$;


-- list_conversations serves both sides. Keep real organization identity for Company users,
-- but return a null org_id and a neutral label to the candidate side.
create or replace function public.list_conversations(p_org uuid default null)
returns table (
  conversation_id uuid,
  org_id uuid,
  org_name text,
  candidate_id uuid,
  candidate_name text,
  application_id uuid,
  job_title text,
  subject text,
  last_message_at timestamptz,
  last_message text,
  unread_count int
)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_org is not null and public.org_role_of(p_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select c.id,
           case when p_org is not null then c.org_id else null::uuid end,
           case when p_org is not null then o.name else 'Hiring team'::text end,
           c.candidate_id, pr.full_name, c.application_id, j.title,
           c.subject, c.last_message_at,
           (select left(m.body, 160) from public.messages m
             where m.conversation_id = c.id order by m.created_at desc limit 1),
           (select count(*)::int from public.messages m
             where m.conversation_id = c.id and m.read_at is null
               and m.sender_side <> (case when c.candidate_id = auth.uid() then 'candidate' else 'company' end))
      from public.conversations c
      join public.organizations o on o.id = c.org_id
      join public.profiles pr on pr.id = c.candidate_id
      left join public.applications a on a.id = c.application_id
      left join public.jobs j on j.id = a.job_id
     where (p_org is not null and c.org_id = p_org and public.org_can(c.org_id, 'message.send'))
        or (p_org is null and c.candidate_id = auth.uid())
     order by c.last_message_at desc;
end $$;

-- Route all notification writes through a recipient-aware privacy boundary. Company members
-- retain organization context; student recipients receive neutral employer wording in both
-- in-app rows and queued email copies.
create or replace function public.push_notification(
  p_user uuid, p_kind public.notification_kind, p_title text, p_body text,
  p_link text, p_entity_type text, p_entity_id text, p_org uuid
) returns void language plpgsql security definer set search_path = public as $$
declare
  v_title text := left(p_title, 200);
  v_body text := left(coalesce(p_body, p_title), 1000);
  v_org_name text;
  v_is_student boolean := false;
begin
  if p_user is null then return; end if;

  if p_org is not null then
    select exists (
      select 1 from public.user_roles ur
      join public.profiles pr on pr.id = ur.user_id
      where ur.user_id = p_user and ur.role = 'student' and pr.account_status = 'active'
    ) into v_is_student;
    if v_is_student then
      select o.name into v_org_name from public.organizations o where o.id = p_org;
      if v_org_name is not null then
        v_title := replace(v_title, v_org_name, 'Hiring team');
        v_body := replace(v_body, v_org_name, 'Hiring team');
      end if;
    end if;
  end if;

  if public.email_for_notification(p_kind) is not null and (p_org is not null or p_kind = 'security_alert') then
    perform public.enqueue_email(p_user, null, case when p_kind = 'security_alert' then 'security_alert' else 'notification' end,
      v_title, v_body, p_link, public.email_for_notification(p_kind), p_org, p_kind, null);
  end if;
  if not public.wants_notification(p_user, p_kind, 'in_app') then return; end if;
  insert into public.notifications (user_id, kind, title, body, link, entity_type, entity_id, org_id)
  values (p_user, p_kind, v_title, v_body, left(p_link, 300), p_entity_type, p_entity_id, p_org);
end $$;

create or replace function public.my_notifications(p_unread_only boolean default false, p_limit int default 50)
returns table (
  notification_id bigint,
  kind public.notification_kind,
  title text,
  body text,
  link text,
  org_name text,
  read_at timestamptz,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select n.id, n.kind,
           case when public.is_active_student() and o.name is not null
                then replace(n.title, o.name, 'Hiring team') else n.title end,
           case when public.is_active_student() and o.name is not null
                then replace(n.body, o.name, 'Hiring team') else n.body end,
           n.link,
           case when n.org_id is null then null::text
                when public.is_active_student() then 'Hiring team'::text
                when public.is_org_member(n.org_id) then o.name
                else 'Hiring team'::text end,
           n.read_at, n.created_at
      from public.notifications n
      left join public.organizations o on o.id = n.org_id
     where n.user_id = auth.uid()
       and (not coalesce(p_unread_only, false) or n.read_at is null)
     order by n.created_at desc
     limit least(greatest(coalesce(p_limit, 50), 1), 200);
end $$;

-- Notifications must be consumed through the recipient-aware RPC. A direct REST SELECT
-- would expose legacy, pre-redaction title/body values and bypass that response boundary.
revoke select on table public.notifications from public, anon, authenticated;

-- Preserve the public/candidate RPC boundary after replacing the function definitions.
revoke all on function public.get_job(uuid) from public;
grant execute on function public.get_job(uuid) to anon, authenticated, service_role;
revoke all on function public.search_jobs(text, uuid, public.employment_type, public.work_arrangement, public.experience_level, text, integer, integer) from public;
grant execute on function public.search_jobs(text, uuid, public.employment_type, public.work_arrangement, public.experience_level, text, integer, integer) to anon, authenticated, service_role;
revoke all on function public.company_duplicate_job(uuid) from public, anon;
grant execute on function public.company_duplicate_job(uuid) to authenticated;
revoke all on function public.company_set_screening_questions(uuid, jsonb) from public, anon;
grant execute on function public.company_set_screening_questions(uuid, jsonb) to authenticated;
revoke all on function public.apply_to_job(uuid, text, jsonb) from public, anon;
grant execute on function public.apply_to_job(uuid, text, jsonb) to authenticated;
