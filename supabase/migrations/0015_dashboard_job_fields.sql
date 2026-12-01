-- Hiriza Company Side, Phases 4 and 5: dashboard figures and the job form.
--
-- PHASE 4
--  * company_dashboard() is now scoped by capability. Before this migration it
--    returned candidate names (recent applications, upcoming interviews) to
--    every member, including analysts and interviewers whose roles exclude
--    candidate details. The interface hid them; the data still reached the
--    browser. Sections are now included only for roles allowed to see them.
--  * New figures: interested candidates, interview takers, and job counts by
--    every status (so the statuses Phase 6 adds appear without another change).
--
-- PHASE 5
--  * New job fields: category, education requirement, working conditions.
--  * Fraud screening on every write to a job's content, by trigger, so no code
--    path can skip it. Clear scam patterns (asking candidates for money or for
--    banking secrets) are refused outright; softer signals are stored as
--    risk_flags for the moderator in Phase 6.
--  * company_upsert_job() rewritten around an allow-list, which also fixes an
--    unchecked field: hiring_manager_id used to accept any profile id at all,
--    including people outside the organization.

-- ---------------------------------------------------------------------------
-- Phase 5: job fields
-- ---------------------------------------------------------------------------
alter table public.jobs
  add column category text check (category is null or category in (
    'engineering', 'product', 'design', 'data', 'marketing', 'sales', 'operations',
    'finance', 'human_resources', 'customer_support', 'legal', 'healthcare',
    'education', 'manufacturing', 'logistics', 'hospitality', 'research', 'other')),
  add column education_level text check (education_level is null or education_level in (
    'none', 'secondary', 'higher_secondary', 'diploma', 'bachelors', 'masters', 'doctorate')),
  add column education_details text check (education_details is null or char_length(education_details) <= 1000),
  add column working_hours text check (working_hours is null or char_length(working_hours) <= 200),
  add column shift_type text check (shift_type is null or shift_type in ('day', 'night', 'rotational', 'flexible')),
  add column travel_required boolean not null default false,
  add column working_conditions text check (working_conditions is null or char_length(working_conditions) <= 2000),
  -- Written only by the fraud screen below.
  add column risk_flags jsonb not null default '[]'::jsonb;

create index jobs_category on public.jobs (category) where status = 'published';

-- ---------------------------------------------------------------------------
-- Phase 5: fraud screening
-- ---------------------------------------------------------------------------

-- Returns {"blocking": [...], "warnings": [...]}. Pure function of the job's
-- content, so it can be tested directly and re-run by the moderator.
create or replace function public.job_fraud_screen(j public.jobs)
returns jsonb language plpgsql immutable set search_path = public as $$
declare
  v_text text := lower(concat_ws(' ', j.title, j.description, j.responsibilities, j.requirements,
                                 j.benefits, j.working_conditions, j.education_details));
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

  -- Flagged for the moderator.
  if v_text ~ '(whats ?app|telegram|signal)[[:space:]:]' then
    v_warnings := array_append(v_warnings, 'Directs candidates to a messaging app instead of applying through Hiriza.');
  end if;
  if v_text ~ '[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}' then
    v_warnings := array_append(v_warnings, 'Contains an email address. Candidates should apply through Hiriza.');
  end if;
  if v_text ~ '(\+?[0-9][0-9 -]{8,}[0-9])' then
    v_warnings := array_append(v_warnings, 'Contains a phone number.');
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

create or replace function public.jobs_fraud_guard()
returns trigger language plpgsql security definer set search_path = public as $$
declare v jsonb;
begin
  v := public.job_fraud_screen(new);
  if jsonb_array_length(v -> 'blocking') > 0 then
    raise exception '%', (v -> 'blocking' ->> 0) using errcode = 'GZ001';
  end if;
  new.risk_flags := v -> 'warnings';
  return new;
end $$;

create trigger jobs_fraud_guard
  before insert or update of title, description, responsibilities, requirements, benefits,
    working_conditions, education_details, salary_min, salary_max, salary_period,
    salary_currency, experience_level
  on public.jobs
  for each row execute function public.jobs_fraud_guard();

-- Existing rows get their flags computed once.
update public.jobs j set risk_flags = public.job_fraud_screen(j) -> 'warnings';

-- Lets the editor show the same screen before saving.
create or replace function public.company_check_job_text(p_payload jsonb)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare r public.jobs;
begin
  if not public.is_work_account() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  r := jsonb_populate_record(null::public.jobs, coalesce(p_payload, '{}'::jsonb) - 'id' - 'org_id');
  r.description := coalesce(r.description, '');
  return public.job_fraud_screen(r);
end $$;

-- ---------------------------------------------------------------------------
-- Phase 5: the job writer
-- ---------------------------------------------------------------------------

-- Called after every successful edit. A no-op here; Phase 6 replaces it with
-- the rule that a material edit to a live vacancy sends it back to review.
create or replace function public.job_after_edit(p_old public.jobs, p_new public.jobs)
returns void language plpgsql security definer set search_path = public as $$
begin
  null;
end $$;

create or replace function public.company_upsert_job(p_org uuid, p_job uuid, p_payload jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_allowed text[] := array[
    'title','description','responsibilities','requirements','benefits','career_track_id',
    'employment_type','work_arrangement','experience_level','location_city','location_country',
    'min_experience_years','salary_min','salary_max','salary_currency','salary_period',
    'salary_is_public','openings','skills','application_deadline','hiring_manager_id',
    'category','education_level','education_details','working_hours','shift_type',
    'travel_required','working_conditions'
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
      working_conditions = v_new.working_conditions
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

-- ---------------------------------------------------------------------------
-- Phase 4: the dashboard, scoped by capability
-- ---------------------------------------------------------------------------
create or replace function public.company_dashboard(p_org uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_role public.org_role;
  v_people boolean;     -- may see candidate names and the pipeline
  v_numbers boolean;    -- may see aggregate hiring figures
  v_result jsonb;
begin
  v_role := public.org_role_of(p_org);
  if v_role is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  v_people := public.org_role_can(v_role, 'applicant.view');
  v_numbers := public.org_role_can(v_role, 'analytics.view');

  v_result := jsonb_build_object(
    'organization', (
      select jsonb_build_object('id', o.id, 'name', o.name, 'logo_path', o.logo_path,
                                'verification_status', o.verification_status,
                                'verification_note', o.verification_note,
                                'industry', o.industry, 'slug', o.slug)
        from public.organizations o where o.id = p_org),
    'my_role', v_role,
    'can_see_candidates', v_people,
    'can_see_figures', v_numbers,
    -- Every status, including those added later, with zero for statuses not in use.
    'jobs', (select jsonb_object_agg(s.status, coalesce(c.n, 0)) || jsonb_build_object(
                      'total', (select count(*) from public.jobs where org_id = p_org))
               from unnest(enum_range(null::public.job_status)) s(status)
               left join (select status, count(*) n from public.jobs where org_id = p_org group by status) c
                      on c.status = s.status),
    'interviews', jsonb_build_object(
      'upcoming', (select count(*) from public.company_interviews i
                    where i.org_id = p_org and i.status in ('scheduled','rescheduled') and i.scheduled_at >= now()
                      and (v_role <> 'interviewer' or public.is_interview_assignee(i.id))),
      'today', (select count(*) from public.company_interviews i
                 where i.org_id = p_org and i.status in ('scheduled','rescheduled')
                   and i.scheduled_at::date = current_date
                   and (v_role <> 'interviewer' or public.is_interview_assignee(i.id))))
  );

  if v_numbers then
    v_result := v_result || jsonb_build_object(
      'applications', jsonb_build_object(
        'total',        (select count(*) from public.applications where org_id = p_org),
        'new',          (select count(*) from public.applications where org_id = p_org and status = 'submitted'),
        'in_review',    (select count(*) from public.applications where org_id = p_org and status = 'in_review'),
        'shortlisted',  (select count(*) from public.applications where org_id = p_org and status = 'shortlisted'),
        'interview',    (select count(*) from public.applications where org_id = p_org and status = 'interview'),
        'offer',        (select count(*) from public.applications where org_id = p_org and status = 'offer'),
        'hired',        (select count(*) from public.applications where org_id = p_org and status = 'hired'),
        'rejected',     (select count(*) from public.applications where org_id = p_org and status = 'rejected'),
        'withdrawn',    (select count(*) from public.applications where org_id = p_org and status = 'withdrawn'),
        'last_7_days',  (select count(*) from public.applications where org_id = p_org and applied_at >= now() - interval '7 days'),
        'last_30_days', (select count(*) from public.applications where org_id = p_org and applied_at >= now() - interval '30 days')),
      -- Distinct people, not applications: one candidate applying twice is one interested candidate.
      'candidates', jsonb_build_object(
        'interested', (select count(distinct a.candidate_id) from public.applications a
                        where a.org_id = p_org and a.status <> 'withdrawn'),
        'shortlisted', (select count(distinct a.candidate_id) from public.applications a
                         where a.org_id = p_org and a.status in ('shortlisted','interview','offer','hired')),
        'interview_takers', (select count(distinct a.candidate_id)
                               from public.company_interviews i join public.applications a on a.id = i.application_id
                              where i.org_id = p_org and i.status in ('scheduled','rescheduled','completed')),
        'interviewed', (select count(distinct a.candidate_id)
                          from public.company_interviews i join public.applications a on a.id = i.application_id
                         where i.org_id = p_org and i.status = 'completed'),
        'saved', (select count(distinct candidate_id) from public.talent_pool_members where org_id = p_org)),
      'views', jsonb_build_object(
        'total', (select count(*) from public.job_views v join public.jobs j on j.id = v.job_id where j.org_id = p_org),
        'last_30_days', (select count(*) from public.job_views v join public.jobs j on j.id = v.job_id
                          where j.org_id = p_org and v.created_at >= now() - interval '30 days')),
      'team', jsonb_build_object(
        'members', (select count(*) from public.organization_members where org_id = p_org and status = 'active'),
        'pending_invitations', (select count(*) from public.organization_invitations
                                 where org_id = p_org and accepted_at is null and revoked_at is null and expires_at > now())),
      'talent_pool', jsonb_build_object(
        'pools', (select count(*) from public.talent_pools where org_id = p_org),
        'candidates', (select count(distinct candidate_id) from public.talent_pool_members where org_id = p_org))
    );
  end if;

  -- Names of people only for roles that may see them. An interviewer gets their
  -- own interviews (they need the name to run them); an analyst gets none.
  if v_people or v_role = 'interviewer' then
    v_result := v_result || jsonb_build_object(
      'upcoming_interviews', coalesce((
        select jsonb_agg(x) from (
          select jsonb_build_object(
                   'interview_id', i.id, 'scheduled_at', i.scheduled_at, 'round_name', i.round_name,
                   'mode', i.mode, 'job_title', j.title, 'candidate_name', pr.full_name) as x
            from public.company_interviews i
            join public.applications a on a.id = i.application_id
            join public.jobs j on j.id = a.job_id
            join public.profiles pr on pr.id = a.candidate_id
           where i.org_id = p_org and i.status in ('scheduled','rescheduled') and i.scheduled_at >= now()
             and (v_role <> 'interviewer' or public.is_interview_assignee(i.id))
           order by i.scheduled_at limit 6) s), '[]'::jsonb));
  else
    v_result := v_result || jsonb_build_object('upcoming_interviews', '[]'::jsonb);
  end if;

  if v_people then
    v_result := v_result || jsonb_build_object(
      'unread_messages', (select count(*) from public.messages m join public.conversations c on c.id = m.conversation_id
                           where c.org_id = p_org and m.sender_side = 'candidate' and m.read_at is null),
      'recent_applications', coalesce((
        select jsonb_agg(x) from (
          select jsonb_build_object(
                   'application_id', a.id, 'candidate_name', pr.full_name, 'job_title', j.title,
                   'status', a.status, 'applied_at', a.applied_at) as x
            from public.applications a
            join public.jobs j on j.id = a.job_id
            join public.profiles pr on pr.id = a.candidate_id
           where a.org_id = p_org
           order by a.applied_at desc limit 8) s), '[]'::jsonb));
  else
    v_result := v_result || jsonb_build_object('unread_messages', 0, 'recent_applications', '[]'::jsonb);
  end if;

  if public.org_role_can(v_role, 'audit.view') then
    v_result := v_result || jsonb_build_object(
      'recent_activity', coalesce((
        select jsonb_agg(x) from (
          select jsonb_build_object(
                   'action', l.action, 'entity_type', l.entity_type, 'created_at', l.created_at,
                   'actor_name', (select full_name from public.profiles where id = l.actor_id)) as x
            from public.audit_logs l
           where l.details ->> 'org_id' = p_org::text
           order by l.created_at desc limit 10) s), '[]'::jsonb));
  else
    v_result := v_result || jsonb_build_object('recent_activity', '[]'::jsonb);
  end if;

  return v_result;
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function public.job_fraud_screen(public.jobs), public.jobs_fraud_guard(),
  public.job_after_edit(public.jobs, public.jobs), public.company_check_job_text(jsonb)
  from public, anon, authenticated;
grant execute on function public.company_check_job_text(jsonb) to authenticated;
