-- =============================================================================
-- 0026  Automatic rejection of clearly ineligible applicants (opt-in per vacancy)
--
-- jobs.auto_reject_ineligible (default off). When it is on, an application whose
-- profile definitely falls short of the vacancy's minimum experience or minimum
-- education is rejected the moment it is submitted, with a polite explanation to
-- the candidate and a clear reason for the team. The eligibility rules are the
-- ones the team already sees (application_eligibility, 0018):
--   * only "not met" rejects; "not stated" never does;
--   * skills, location and career track remain advisory;
--   * knockout screening answers already reject on their own (unchanged).
-- Turning the switch on or off does not send a live vacancy back to review.
-- =============================================================================

alter table public.jobs add column if not exists auto_reject_ineligible boolean not null default false;

create or replace function public.company_upsert_job(p_org uuid, p_job uuid, p_payload jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_allowed text[] := array[
    'title','description','responsibilities','requirements','benefits','career_track_id',
    'employment_type','work_arrangement','experience_level','location_city','location_country',
    'min_experience_years','salary_min','salary_max','salary_currency','salary_period',
    'salary_is_public','openings','skills','application_deadline','hiring_manager_id',
    'category','education_level','education_details','working_hours','shift_type',
    'travel_required','working_conditions','auto_reject_ineligible'
  ];
  v_patch jsonb := '{}'::jsonb;
  v_key text;
  v_val jsonb;
  v_skills text[];
  v_old public.jobs;
  v_new public.jobs;
  v_id uuid := p_job;
begin
  perform public.require_org_capability(p_org, 'job.write');
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Nothing to save.' using errcode = 'GZ001';
  end if;

  -- Normalise: known keys only, strings trimmed, empty strings become null.
  for v_key, v_val in select * from jsonb_each(p_payload) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'The field % cannot be set here.', v_key using errcode = 'GZ001';
    end if;
    if jsonb_typeof(v_val) = 'string' then
      v_val := case when btrim(v_val #>> '{}') = '' then 'null'::jsonb
                    else to_jsonb(btrim(v_val #>> '{}')) end;
    end if;
    v_patch := v_patch || jsonb_build_object(v_key, v_val);
  end loop;

  if v_patch ? 'skills' then
    v_skills := coalesce((
      -- De-duplicated ignoring case; the first spelling given wins, original order kept.
      select array_agg(s order by first_pos)
        from (select (array_agg(left(btrim(e), 60) order by ord))[1] as s, min(ord) as first_pos
                from jsonb_array_elements_text(
                       case when jsonb_typeof(v_patch -> 'skills') = 'array' then v_patch -> 'skills' else '[]'::jsonb end
                     ) with ordinality as t(e, ord)
               where btrim(e) <> ''
               group by lower(left(btrim(e), 60))) d), '{}');
    if array_length(v_skills, 1) > 30 then
      raise exception 'List up to 30 skills.' using errcode = 'GZ001';
    end if;
    v_patch := v_patch || jsonb_build_object('skills', to_jsonb(v_skills));
  end if;
  if v_patch ? 'salary_currency' and v_patch ->> 'salary_currency' is not null then
    v_patch := v_patch || jsonb_build_object('salary_currency', upper(v_patch ->> 'salary_currency'));
  end if;

  -- The hiring manager has to be an active member of this organization.
  if v_patch ->> 'hiring_manager_id' is not null and not exists (
    select 1 from public.organization_members m
     where m.org_id = p_org and m.user_id = (v_patch ->> 'hiring_manager_id')::uuid and m.status = 'active'
  ) then
    raise exception 'Choose a hiring manager from your own team.' using errcode = 'GZ001';
  end if;
  if v_patch ->> 'career_track_id' is not null and not exists (
    select 1 from public.career_tracks t where t.id = (v_patch ->> 'career_track_id')::uuid and t.is_active
  ) then
    raise exception 'Choose an active career track.' using errcode = 'GZ001';
  end if;

  begin
    if v_id is null then
      if coalesce(v_patch ->> 'title', '') = '' or coalesce(v_patch ->> 'description', '') = '' then
        raise exception 'A vacancy needs a title and a description.' using errcode = 'GZ001';
      end if;
      insert into public.jobs (org_id, title, description, created_by, status)
      values (p_org, v_patch ->> 'title', v_patch ->> 'description', auth.uid(), 'draft')
      returning * into v_old;
      v_id := v_old.id;
    else
      select * into v_old from public.jobs where id = v_id and org_id = p_org for update;
      if not found then
        raise exception 'That vacancy does not belong to your organization.' using errcode = 'GZ001';
      end if;
      if v_old.status = 'closed' then
        raise exception 'A closed vacancy cannot be edited. Duplicate it instead.' using errcode = 'GZ001';
      end if;
    end if;

    -- Overlay the patch on the current row; keys that were not sent keep their value.
    v_new := jsonb_populate_record(v_old, v_patch);

    update public.jobs t set
      title = v_new.title, description = v_new.description,
      responsibilities = v_new.responsibilities, requirements = v_new.requirements,
      benefits = v_new.benefits, career_track_id = v_new.career_track_id,
      employment_type = coalesce(v_new.employment_type, 'full_time'),
      work_arrangement = coalesce(v_new.work_arrangement, 'on_site'),
      experience_level = coalesce(v_new.experience_level, 'entry'),
      location_city = v_new.location_city, location_country = v_new.location_country,
      min_experience_years = v_new.min_experience_years,
      salary_min = v_new.salary_min, salary_max = v_new.salary_max,
      salary_currency = v_new.salary_currency, salary_period = v_new.salary_period,
      salary_is_public = coalesce(v_new.salary_is_public, true),
      openings = coalesce(v_new.openings, 1), skills = coalesce(v_new.skills, '{}'),
      application_deadline = v_new.application_deadline,
      hiring_manager_id = v_new.hiring_manager_id,
      category = v_new.category, education_level = v_new.education_level,
      education_details = v_new.education_details, working_hours = v_new.working_hours,
      shift_type = v_new.shift_type, travel_required = coalesce(v_new.travel_required, false),
      working_conditions = v_new.working_conditions,
      auto_reject_ineligible = coalesce(v_new.auto_reject_ineligible, false)
    where t.id = v_id
    returning * into v_new;
  exception
    when check_violation then
      raise exception 'One of the values is not valid (%). Check the form and try again.',
        coalesce(nullif(regexp_replace(sqlerrm, '.*constraint "jobs_([a-z_]+)_check".*', '\1'), sqlerrm), 'a field')
        using errcode = 'GZ001';
    when invalid_text_representation or invalid_parameter_value or datetime_field_overflow
         or invalid_datetime_format or numeric_value_out_of_range then
      raise exception 'One of the values has the wrong format. Check numbers and dates.' using errcode = 'GZ001';
  end;

  if p_job is null then
    perform public.org_audit(p_org, 'job.created', 'jobs', v_id::text, jsonb_build_object('title', v_new.title));
  else
    perform public.job_after_edit(v_old, v_new);
    perform public.org_audit(p_org, 'job.updated', 'jobs', v_id::text,
      jsonb_build_object('fields', (select array_agg(k) from jsonb_object_keys(v_patch) k)));
  end if;
  return v_id;
end $$;

create or replace function public.company_duplicate_job(p_job uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_new uuid;
begin
  select * into j from public.jobs where id = p_job;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(j.org_id, 'job.write');

  insert into public.jobs (
    org_id, title, description, responsibilities, requirements, benefits, career_track_id,
    employment_type, work_arrangement, experience_level, location_city, location_country,
    min_experience_years, salary_min, salary_max, salary_currency, salary_period, salary_is_public,
    openings, skills, application_deadline, hiring_manager_id, created_by, status,
    category, education_level, education_details, working_hours, shift_type, travel_required,
    working_conditions, auto_reject_ineligible
  ) values (
    j.org_id, left(j.title || ' (copy)', 160), j.description, j.responsibilities, j.requirements,
    j.benefits, j.career_track_id, j.employment_type, j.work_arrangement, j.experience_level,
    j.location_city, j.location_country, j.min_experience_years, j.salary_min, j.salary_max,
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

create or replace function public.get_job(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  j public.jobs;
  o public.organizations;
  v_is_member boolean;
  st public.organization_settings;
  v_app jsonb;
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
      'location_country', j.location_country, 'min_experience_years', j.min_experience_years,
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
      'id', o.id, 'name', o.name, 'slug', o.slug, 'tagline', o.tagline,
      'description', o.description, 'industry', o.industry, 'company_size', case when coalesce(st.show_company_size, true) or v_is_member then o.company_size end,
      'website_url', case when coalesce(st.show_website, true) or v_is_member then o.website_url end, 'logo_path', o.logo_path,
      'verification_status', o.verification_status,
      'locations', case when not coalesce(st.show_office_locations, true) and not v_is_member then '[]'::jsonb else coalesce((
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

  select * into j from public.jobs where id = p_job;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  if not public.job_is_live(j) then
    raise exception 'This vacancy is not accepting applications.' using errcode = 'GZ001';
  end if;
  if not public.is_org_verified(j.org_id) then
    raise exception 'This employer is not verified, so applications are closed.' using errcode = 'GZ001';
  end if;
  if j.application_deadline is not null and j.application_deadline < current_date then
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
