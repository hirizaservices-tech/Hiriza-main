-- Hiriza Phase 4b: vacancies and applications.
--
-- THE SHARED CONTRACT
-- This migration is the join between the Company Side and the Candidate Side. There is ONE jobs
-- table, ONE applications table and ONE application status enum. A company publishing a vacancy
-- and a candidate discovering it are reading the same rows through different policies, so the two
-- sides can never drift apart.
--
--   company publishes job  ->  jobs.status = 'published'  ->  candidate sees it in discovery
--   candidate applies      ->  applications row           ->  company sees it in the applicant list
--   company moves stage    ->  applications.status        ->  candidate sees the new status
--
-- Candidate records are never duplicated: an application points at public.profiles(id), the same
-- identity the Candidate Side already uses.

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------
create type public.job_status as enum ('draft', 'published', 'paused', 'closed');

create type public.employment_type as enum (
  'full_time', 'part_time', 'internship', 'contract', 'temporary', 'apprenticeship'
);

create type public.work_arrangement as enum ('on_site', 'hybrid', 'remote');

create type public.experience_level as enum ('intern', 'entry', 'mid', 'senior', 'lead');

-- The single pipeline shared by both sides. Terminal states are 'hired', 'rejected' and
-- 'withdrawn'; everything else is in flight.
create type public.application_status as enum (
  'submitted',
  'in_review',
  'shortlisted',
  'interview',
  'offer',
  'hired',
  'rejected',
  'withdrawn'
);

create type public.screening_answer_kind as enum ('short_text', 'long_text', 'yes_no', 'single_choice', 'number');

-- ---------------------------------------------------------------------------
-- Jobs
-- ---------------------------------------------------------------------------
create table public.jobs (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null references public.organizations (id) on delete cascade,
  title             text not null check (char_length(btrim(title)) between 3 and 160),
  description       text not null check (char_length(btrim(description)) between 30 and 20000),
  responsibilities  text check (responsibilities is null or char_length(responsibilities) <= 8000),
  requirements      text check (requirements is null or char_length(requirements) <= 8000),
  benefits          text check (benefits is null or char_length(benefits) <= 4000),
  career_track_id   uuid references public.career_tracks (id),
  employment_type   public.employment_type  not null default 'full_time',
  work_arrangement  public.work_arrangement not null default 'on_site',
  experience_level  public.experience_level not null default 'entry',
  location_city     text check (location_city is null or char_length(location_city) <= 120),
  location_country  text check (location_country is null or char_length(location_country) <= 120),
  min_experience_years int check (min_experience_years is null or min_experience_years between 0 and 50),
  salary_min        numeric(12,2) check (salary_min is null or salary_min >= 0),
  salary_max        numeric(12,2) check (salary_max is null or salary_max >= 0),
  salary_currency   text check (salary_currency is null or salary_currency ~ '^[A-Z]{3}$'),
  salary_period     text check (salary_period is null or salary_period in ('hour','month','year')),
  salary_is_public  boolean not null default true,
  openings          int not null default 1 check (openings between 1 and 999),
  skills            text[] not null default '{}',
  status            public.job_status not null default 'draft',
  -- Candidates may only apply while the vacancy is published and the deadline has not passed.
  application_deadline date,
  published_at      timestamptz,
  closed_at         timestamptz,
  created_by        uuid references auth.users (id),
  -- Who owns the hiring decision. Shown to the team, never to candidates.
  hiring_manager_id uuid references public.profiles (id) on delete set null,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  check (salary_max is null or salary_min is null or salary_max >= salary_min),
  check (array_length(skills, 1) is null or array_length(skills, 1) <= 30)
);
create trigger jobs_updated_at before update on public.jobs
  for each row execute function public.set_updated_at();
create index jobs_org_status   on public.jobs (org_id, status, created_at desc);
create index jobs_discovery    on public.jobs (status, published_at desc) where status = 'published';
create index jobs_track        on public.jobs (career_track_id) where status = 'published';
create index jobs_skills       on public.jobs using gin (skills);

-- Optional screening questions attached to a vacancy.
create table public.job_screening_questions (
  id         uuid primary key default gen_random_uuid(),
  job_id     uuid not null references public.jobs (id) on delete cascade,
  position   int not null check (position between 1 and 20),
  prompt     text not null check (char_length(btrim(prompt)) between 3 and 500),
  kind       public.screening_answer_kind not null default 'short_text',
  options    text[] not null default '{}',
  is_required boolean not null default true,
  -- When set on a yes_no question, an answer that does not match rejects the application early.
  knockout_expected boolean,
  created_at timestamptz not null default now(),
  unique (job_id, position)
);
create index job_screening_questions_job on public.job_screening_questions (job_id, position);

-- One row per view of a published vacancy, used for the analytics funnel. A viewer is recorded at
-- most once per job per hour so a refresh does not inflate the number.
create table public.job_views (
  id         bigint generated always as identity primary key,
  job_id     uuid not null references public.jobs (id) on delete cascade,
  viewer_id  uuid references public.profiles (id) on delete set null,
  hour_bucket timestamptz not null default date_trunc('hour', now()),
  created_at timestamptz not null default now()
);
create unique index job_views_once_per_hour on public.job_views (job_id, viewer_id, hour_bucket)
  where viewer_id is not null;
create index job_views_job on public.job_views (job_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Applications
-- ---------------------------------------------------------------------------
create table public.applications (
  id            uuid primary key default gen_random_uuid(),
  job_id        uuid not null references public.jobs (id) on delete cascade,
  -- Denormalised for RLS and analytics; kept in step by a trigger so it can never disagree.
  org_id        uuid not null references public.organizations (id) on delete cascade,
  candidate_id  uuid not null references public.profiles (id) on delete cascade,
  status        public.application_status not null default 'submitted',
  -- A copy of the resume path at the moment of applying, so a later profile change does not
  -- silently swap the document the company reviewed.
  resume_path   text,
  cover_note    text check (cover_note is null or char_length(cover_note) <= 4000),
  -- Set by the company. Never visible to the candidate.
  internal_rating int check (internal_rating is null or internal_rating between 1 and 5),
  rejection_reason text check (rejection_reason is null or char_length(rejection_reason) <= 1000),
  -- What the candidate is shown when the company rejects them, if anything.
  candidate_message text check (candidate_message is null or char_length(candidate_message) <= 2000),
  source        text not null default 'direct' check (source in ('direct','invited','sourced')),
  applied_at    timestamptz not null default now(),
  status_changed_at timestamptz not null default now(),
  withdrawn_at  timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  unique (job_id, candidate_id)
);
create trigger applications_updated_at before update on public.applications
  for each row execute function public.set_updated_at();
create index applications_org    on public.applications (org_id, status, applied_at desc);
create index applications_job    on public.applications (job_id, status, applied_at desc);
create index applications_cand   on public.applications (candidate_id, applied_at desc);

-- org_id always follows the job it belongs to.
create or replace function public.applications_sync_org()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  select org_id into new.org_id from public.jobs where id = new.job_id;
  if new.org_id is null then
    raise exception 'That vacancy no longer exists.' using errcode = 'GZ001';
  end if;
  return new;
end $$;
create trigger applications_set_org before insert or update of job_id on public.applications
  for each row execute function public.applications_sync_org();

create table public.application_screening_answers (
  id          uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.applications (id) on delete cascade,
  question_id uuid not null references public.job_screening_questions (id) on delete cascade,
  answer_text text check (answer_text is null or char_length(answer_text) <= 4000),
  answer_bool boolean,
  answer_number numeric,
  created_at  timestamptz not null default now(),
  unique (application_id, question_id)
);
create index application_answers_app on public.application_screening_answers (application_id);

-- Every stage change, kept for the recruitment timeline and for dispute handling. Append only.
create table public.application_status_history (
  id             bigint generated always as identity primary key,
  application_id uuid not null references public.applications (id) on delete cascade,
  from_status    public.application_status,
  to_status      public.application_status not null,
  changed_by     uuid references auth.users (id) on delete set null,
  -- 'company', 'candidate' or 'system'. Records WHO moved the application, not just which user.
  actor_side     text not null default 'company' check (actor_side in ('company','candidate','system')),
  note           text check (note is null or char_length(note) <= 1000),
  created_at     timestamptz not null default now()
);
create index application_history_app on public.application_status_history (application_id, created_at);

-- Internal discussion between team members about one application. Not candidate-visible.
create table public.application_notes (
  id             uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.applications (id) on delete cascade,
  author_id      uuid not null references public.profiles (id) on delete cascade,
  body           text not null check (char_length(btrim(body)) between 1 and 4000),
  created_at     timestamptz not null default now()
);
create index application_notes_app on public.application_notes (application_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Which stage transitions are allowed. One function, used by the write path for both sides, so a
-- company and a candidate can never produce an impossible pipeline.
-- ---------------------------------------------------------------------------
create or replace function public.application_transition_allowed(
  p_from public.application_status,
  p_to   public.application_status,
  p_side text
) returns boolean language sql immutable set search_path = public as $$
  select case
    -- A candidate may only withdraw, and only while the application is still live.
    when p_side = 'candidate' then
      p_to = 'withdrawn' and p_from in ('submitted','in_review','shortlisted','interview','offer')
    when p_side = 'company' then
      case
        -- Terminal states are final.
        when p_from in ('hired','withdrawn') then false
        when p_from = 'rejected' then p_to in ('in_review','shortlisted')   -- reopening is allowed
        when p_to = 'rejected' then true                                    -- rejection is always allowed
        when p_from = 'submitted'   then p_to in ('in_review','shortlisted')
        when p_from = 'in_review'   then p_to in ('shortlisted','interview')
        when p_from = 'shortlisted' then p_to in ('in_review','interview','offer')
        when p_from = 'interview'   then p_to in ('shortlisted','offer')
        when p_from = 'offer'       then p_to in ('interview','hired')
        else false
      end
    else false
  end
$$;

-- ---------------------------------------------------------------------------
-- Company: write vacancies
-- ---------------------------------------------------------------------------
create or replace function public.company_upsert_job(p_org uuid, p_job uuid, p_payload jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id    uuid := p_job;
  v_status public.job_status;
  v_skills text[];
begin
  perform public.require_org_capability(p_org, 'job.write');
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Nothing to save.' using errcode = 'GZ001';
  end if;

  v_skills := coalesce(
    (select array_agg(distinct left(btrim(s), 60)) from jsonb_array_elements_text(
        case when jsonb_typeof(p_payload -> 'skills') = 'array' then p_payload -> 'skills' else '[]'::jsonb end
      ) s where btrim(s) <> ''),
    '{}'::text[]
  );
  if array_length(v_skills, 1) > 30 then
    raise exception 'List up to 30 skills.' using errcode = 'GZ001';
  end if;

  if v_id is null then
    insert into public.jobs (
      org_id, title, description, responsibilities, requirements, benefits, career_track_id,
      employment_type, work_arrangement, experience_level, location_city, location_country,
      min_experience_years, salary_min, salary_max, salary_currency, salary_period, salary_is_public,
      openings, skills, application_deadline, hiring_manager_id, created_by, status
    ) values (
      p_org,
      btrim(p_payload ->> 'title'),
      btrim(p_payload ->> 'description'),
      nullif(btrim(p_payload ->> 'responsibilities'), ''),
      nullif(btrim(p_payload ->> 'requirements'), ''),
      nullif(btrim(p_payload ->> 'benefits'), ''),
      nullif(p_payload ->> 'career_track_id', '')::uuid,
      coalesce(nullif(p_payload ->> 'employment_type', ''), 'full_time')::public.employment_type,
      coalesce(nullif(p_payload ->> 'work_arrangement', ''), 'on_site')::public.work_arrangement,
      coalesce(nullif(p_payload ->> 'experience_level', ''), 'entry')::public.experience_level,
      nullif(btrim(p_payload ->> 'location_city'), ''),
      nullif(btrim(p_payload ->> 'location_country'), ''),
      nullif(p_payload ->> 'min_experience_years', '')::int,
      nullif(p_payload ->> 'salary_min', '')::numeric,
      nullif(p_payload ->> 'salary_max', '')::numeric,
      nullif(upper(btrim(coalesce(p_payload ->> 'salary_currency', ''))), ''),
      nullif(btrim(p_payload ->> 'salary_period'), ''),
      coalesce((p_payload ->> 'salary_is_public')::boolean, true),
      coalesce(nullif(p_payload ->> 'openings', '')::int, 1),
      v_skills,
      nullif(p_payload ->> 'application_deadline', '')::date,
      nullif(p_payload ->> 'hiring_manager_id', '')::uuid,
      auth.uid(),
      'draft'
    ) returning id into v_id;
    perform public.org_audit(p_org, 'job.created', 'jobs', v_id::text,
                             jsonb_build_object('title', btrim(p_payload ->> 'title')));
  else
    select status into v_status from public.jobs where id = v_id and org_id = p_org for update;
    if v_status is null then
      raise exception 'That vacancy does not belong to your organization.' using errcode = 'GZ001';
    end if;

    update public.jobs j set
      title            = coalesce(nullif(btrim(p_payload ->> 'title'), ''), j.title),
      description      = coalesce(nullif(btrim(p_payload ->> 'description'), ''), j.description),
      responsibilities = case when p_payload ? 'responsibilities' then nullif(btrim(p_payload ->> 'responsibilities'), '') else j.responsibilities end,
      requirements     = case when p_payload ? 'requirements'     then nullif(btrim(p_payload ->> 'requirements'), '')     else j.requirements end,
      benefits         = case when p_payload ? 'benefits'         then nullif(btrim(p_payload ->> 'benefits'), '')         else j.benefits end,
      career_track_id  = case when p_payload ? 'career_track_id'  then nullif(p_payload ->> 'career_track_id', '')::uuid   else j.career_track_id end,
      employment_type  = coalesce(nullif(p_payload ->> 'employment_type', '')::public.employment_type, j.employment_type),
      work_arrangement = coalesce(nullif(p_payload ->> 'work_arrangement', '')::public.work_arrangement, j.work_arrangement),
      experience_level = coalesce(nullif(p_payload ->> 'experience_level', '')::public.experience_level, j.experience_level),
      location_city    = case when p_payload ? 'location_city'    then nullif(btrim(p_payload ->> 'location_city'), '')    else j.location_city end,
      location_country = case when p_payload ? 'location_country' then nullif(btrim(p_payload ->> 'location_country'), '') else j.location_country end,
      min_experience_years = case when p_payload ? 'min_experience_years' then nullif(p_payload ->> 'min_experience_years', '')::int else j.min_experience_years end,
      salary_min       = case when p_payload ? 'salary_min'       then nullif(p_payload ->> 'salary_min', '')::numeric      else j.salary_min end,
      salary_max       = case when p_payload ? 'salary_max'       then nullif(p_payload ->> 'salary_max', '')::numeric      else j.salary_max end,
      salary_currency  = case when p_payload ? 'salary_currency'  then nullif(upper(btrim(p_payload ->> 'salary_currency')), '') else j.salary_currency end,
      salary_period    = case when p_payload ? 'salary_period'    then nullif(btrim(p_payload ->> 'salary_period'), '')     else j.salary_period end,
      salary_is_public = coalesce((p_payload ->> 'salary_is_public')::boolean, j.salary_is_public),
      openings         = coalesce(nullif(p_payload ->> 'openings', '')::int, j.openings),
      skills           = case when p_payload ? 'skills' then v_skills else j.skills end,
      application_deadline = case when p_payload ? 'application_deadline' then nullif(p_payload ->> 'application_deadline', '')::date else j.application_deadline end,
      hiring_manager_id = case when p_payload ? 'hiring_manager_id' then nullif(p_payload ->> 'hiring_manager_id', '')::uuid else j.hiring_manager_id end
    where j.id = v_id;
    perform public.org_audit(p_org, 'job.updated', 'jobs', v_id::text, '{}'::jsonb);
  end if;

  return v_id;
end $$;

-- Publishing is the privileged step: it needs a VERIFIED organization, so an unapproved business
-- can draft all it likes and never reach a candidate.
create or replace function public.company_set_job_status(p_job uuid, p_status public.job_status)
returns void language plpgsql security definer set search_path = public as $$
declare j public.jobs;
begin
  select * into j from public.jobs where id = p_job for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(j.org_id, case when p_status = 'published' then 'job.publish' else 'job.write' end);

  if p_status = 'published' then
    if not public.is_org_verified(j.org_id) then
      raise exception 'Your organization has to be verified before you can publish a vacancy.' using errcode = 'GZ001';
    end if;
    if j.application_deadline is not null and j.application_deadline < current_date then
      raise exception 'Set an application deadline in the future before publishing.' using errcode = 'GZ001';
    end if;
  end if;
  if j.status = 'closed' and p_status = 'published' then
    raise exception 'Reopen this vacancy as a draft first, then publish it.' using errcode = 'GZ001';
  end if;

  update public.jobs set
    status       = p_status,
    published_at = case when p_status = 'published' and published_at is null then now() else published_at end,
    closed_at    = case when p_status = 'closed' then now() else null end
  where id = p_job;

  perform public.org_audit(j.org_id, 'job.status_changed', 'jobs', p_job::text,
                           jsonb_build_object('old', j.status, 'new', p_status));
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
    openings, skills, application_deadline, hiring_manager_id, created_by, status
  )
  select j.org_id, left(j.title || ' (copy)', 160), j.description, j.responsibilities, j.requirements,
         j.benefits, j.career_track_id, j.employment_type, j.work_arrangement, j.experience_level,
         j.location_city, j.location_country, j.min_experience_years, j.salary_min, j.salary_max,
         j.salary_currency, j.salary_period, j.salary_is_public, j.openings, j.skills,
         null, j.hiring_manager_id, auth.uid(), 'draft'
  returning id into v_new;

  insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required, knockout_expected)
  select v_new, q.position, q.prompt, q.kind, q.options, q.is_required, q.knockout_expected
    from public.job_screening_questions q where q.job_id = p_job;

  perform public.org_audit(j.org_id, 'job.duplicated', 'jobs', v_new::text, jsonb_build_object('from', p_job));
  return v_new;
end $$;

create or replace function public.company_set_screening_questions(p_job uuid, p_questions jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_org uuid;
  v_status public.job_status;
  q jsonb;
  v_pos int := 0;
  v_kind public.screening_answer_kind;
  v_options text[];
begin
  select org_id, status into v_org, v_status from public.jobs where id = p_job;
  if v_org is null then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'job.write');
  if jsonb_typeof(coalesce(p_questions, '[]'::jsonb)) <> 'array' then
    raise exception 'Send the questions as a list.' using errcode = 'GZ001';
  end if;
  if jsonb_array_length(p_questions) > 20 then
    raise exception 'Add up to 20 screening questions.' using errcode = 'GZ001';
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

-- ---------------------------------------------------------------------------
-- Candidate: discover vacancies and apply
-- ---------------------------------------------------------------------------

-- Open job search. Readable by anyone, signed in or not, because job adverts are public.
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
       and o.verification_status = 'verified'
       and (j.application_deadline is null or j.application_deadline >= current_date)
       and (p_track is null or j.career_track_id = p_track)
       and (p_employment is null or j.employment_type = p_employment)
       and (p_arrangement is null or j.work_arrangement = p_arrangement)
       and (p_level is null or j.experience_level = p_level)
       and (nullif(btrim(coalesce(p_location, '')), '') is null
            or j.location_city    ilike '%' || btrim(p_location) || '%'
            or j.location_country ilike '%' || btrim(p_location) || '%')
       and (nullif(btrim(coalesce(p_query, '')), '') is null
            or j.title ilike '%' || btrim(p_query) || '%'
            or o.name  ilike '%' || btrim(p_query) || '%'
            or exists (select 1 from unnest(j.skills) s where s ilike '%' || btrim(p_query) || '%'))
  )
  select b.id, b.title, b.org_id, b.o_name, b.o_logo, b.o_industry, b.ct_name,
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
  v_app jsonb;
begin
  select * into j from public.jobs where id = p_job;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  select * into o from public.organizations where id = j.org_id;
  v_is_member := public.is_org_member(j.org_id);

  select jsonb_build_object('id', a.id, 'status', a.status, 'applied_at', a.applied_at)
    into v_app
    from public.applications a
   where a.job_id = p_job and a.candidate_id = auth.uid();

  -- A draft, paused or closed vacancy is visible to its own team, and to a candidate who already
  -- applied to it: pausing a vacancy must not hide the advert from the people in its pipeline.
  if not v_is_member and v_app is null
     and (j.status <> 'published' or o.verification_status <> 'verified') then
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
      'career_track', (select name from public.career_tracks where id = j.career_track_id)
    ),
    'organization', jsonb_build_object(
      'id', o.id, 'name', o.name, 'slug', o.slug, 'tagline', o.tagline,
      'description', o.description, 'industry', o.industry, 'company_size', o.company_size,
      'website_url', o.website_url, 'logo_path', o.logo_path,
      'verification_status', o.verification_status,
      'locations', coalesce((
        select jsonb_agg(jsonb_build_object('city', l.city, 'region', l.region, 'country', l.country)
                          order by l.is_headquarters desc)
          from public.organization_locations l where l.org_id = o.id), '[]'::jsonb)
    ),
    'screening_questions', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', q.id, 'position', q.position, 'prompt', q.prompt,
               'kind', q.kind, 'options', q.options, 'is_required', q.is_required)
             order by q.position)
        from public.job_screening_questions q where q.job_id = p_job), '[]'::jsonb),
    'my_application', v_app,
    'is_team_member', v_is_member
  );
end $$;

-- Recording a view is deliberately forgiving: a duplicate inside the same hour is ignored rather
-- than raised, and a failure here must never stop a candidate reading the advert.
create or replace function public.record_job_view(p_job uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.jobs where id = p_job and status = 'published') then
    return;
  end if;
  insert into public.job_views (job_id, viewer_id)
  values (p_job, auth.uid())
  on conflict do nothing;
end $$;

-- A candidate applies. Everything that matters is decided here, on the server: that the vacancy is
-- open, that they have not applied already, that required screening answers are present, and which
-- resume is attached.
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
begin
  if not public.is_active_student() then
    raise exception 'Sign in with your job seeker account to apply.' using errcode = 'GZ001';
  end if;

  select * into j from public.jobs where id = p_job;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  if j.status <> 'published' then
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

  return v_app;
end $$;

create or replace function public.withdraw_application(p_app uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.applications;
begin
  select * into a from public.applications where id = p_app for update;
  if not found or a.candidate_id <> auth.uid() then
    raise exception 'That application is not yours.' using errcode = 'GZ001';
  end if;
  if not public.application_transition_allowed(a.status, 'withdrawn', 'candidate') then
    raise exception 'This application can no longer be withdrawn.' using errcode = 'GZ001';
  end if;

  update public.applications
     set status = 'withdrawn', status_changed_at = now(), withdrawn_at = now()
   where id = p_app;
  insert into public.application_status_history (application_id, from_status, to_status, changed_by, actor_side, note)
  values (p_app, a.status, 'withdrawn', auth.uid(), 'candidate', left(nullif(btrim(p_reason), ''), 1000));
end $$;

-- The candidate's own list, with the live status the company set and the company's own message.
create or replace function public.my_applications()
returns table (
  application_id uuid,
  job_id         uuid,
  job_title      text,
  org_name       text,
  org_logo_path  text,
  location_city  text,
  location_country text,
  employment_type public.employment_type,
  work_arrangement public.work_arrangement,
  status         public.application_status,
  applied_at     timestamptz,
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
    select a.id, j.id, j.title, o.name, o.logo_path, j.location_city, j.location_country,
           j.employment_type, j.work_arrangement, a.status, a.applied_at, a.status_changed_at,
           a.candidate_message, 0, null::timestamptz
      from public.applications a
      join public.jobs j on j.id = a.job_id
      join public.organizations o on o.id = a.org_id
     where a.candidate_id = auth.uid()
     order by a.status_changed_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- Company: review applicants and move the pipeline
-- ---------------------------------------------------------------------------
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
                        or pr.email   ilike '%' || btrim(p_query) || '%'))
              or j.title ilike '%' || btrim(p_query) || '%')
    )
    select b.id, b.job_id, b.j_title, b.candidate_id, pr.full_name, pr.email,
           sp.location, sp.college, sp.degree, sp.graduation_year, ct.name,
           coalesce((select array_agg(s.skill order by s.skill)
                       from public.student_skills s where s.student_id = b.candidate_id), '{}'::text[]),
           b.status, b.internal_rating, b.applied_at, b.status_changed_at,
           b.resume_path is not null,
           (select max(r.score) from public.assessment_results r
             where r.student_id = b.candidate_id and not r.is_demo),
           0,
           (select count(*) from base)
      from base b
      join public.profiles pr on pr.id = b.candidate_id
      left join public.student_profiles sp on sp.user_id = b.candidate_id
      left join public.career_tracks ct on ct.id = sp.career_track_id
     order by b.applied_at desc
     limit least(greatest(coalesce(p_limit, 50), 1), 200)
    offset greatest(coalesce(p_offset, 0), 0);
end $$;

create or replace function public.company_get_application(p_app uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  a public.applications;
  v_track text;
begin
  select * into a from public.applications where id = p_app;
  if not found then
    raise exception 'That application does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(a.org_id, 'applicant.view');

  select ct.name into v_track
    from public.student_profiles sp
    left join public.career_tracks ct on ct.id = sp.career_track_id
   where sp.user_id = a.candidate_id;

  return jsonb_build_object(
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
        'id', pr.id, 'full_name', pr.full_name, 'email', pr.email, 'phone', pr.phone,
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

-- Moving an application is the one write that both sides can see, so it is strict: the transition
-- has to be legal, the caller has to be allowed to decide, and the change is always recorded.
create or replace function public.company_set_application_status(
  p_app uuid,
  p_status public.application_status,
  p_note text default null,
  p_candidate_message text default null
) returns void language plpgsql security definer set search_path = public as $$
declare a public.applications;
begin
  select * into a from public.applications where id = p_app for update;
  if not found then
    raise exception 'That application does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(a.org_id, 'applicant.decide');

  if a.status = p_status then
    return;
  end if;
  if not public.application_transition_allowed(a.status, p_status, 'company') then
    raise exception 'An application cannot move from % to %.', a.status, p_status using errcode = 'GZ001';
  end if;
  if p_status = 'rejected' and coalesce(btrim(p_note), '') = '' then
    raise exception 'Record a reason for the rejection.' using errcode = 'GZ001';
  end if;

  update public.applications set
    status = p_status,
    status_changed_at = now(),
    rejection_reason = case when p_status = 'rejected' then left(btrim(p_note), 1000) else rejection_reason end,
    candidate_message = case when p_candidate_message is not null
                             then left(nullif(btrim(p_candidate_message), ''), 2000)
                             else candidate_message end
  where id = p_app;

  insert into public.application_status_history (application_id, from_status, to_status, changed_by, actor_side, note)
  values (p_app, a.status, p_status, auth.uid(), 'company', left(nullif(btrim(p_note), ''), 1000));

  perform public.org_audit(a.org_id, 'application.status_changed', 'applications', p_app::text,
                           jsonb_build_object('old', a.status, 'new', p_status, 'candidate_id', a.candidate_id));
end $$;

-- Bulk shortlist or reject from the applicant table. Each row is checked individually, and rows
-- that cannot move are reported rather than silently skipped.
create or replace function public.company_bulk_set_status(
  p_apps uuid[],
  p_status public.application_status,
  p_note text default null
) returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_done int := 0;
  v_skipped jsonb := '[]'::jsonb;
begin
  if p_apps is null or array_length(p_apps, 1) is null then
    raise exception 'Select at least one application.' using errcode = 'GZ001';
  end if;
  if array_length(p_apps, 1) > 200 then
    raise exception 'Select up to 200 applications at a time.' using errcode = 'GZ001';
  end if;

  foreach v_id in array p_apps loop
    begin
      perform public.company_set_application_status(v_id, p_status, p_note, null);
      v_done := v_done + 1;
    exception when others then
      v_skipped := v_skipped || jsonb_build_object('id', v_id, 'reason', sqlerrm);
    end;
  end loop;

  return jsonb_build_object('updated', v_done, 'skipped', v_skipped);
end $$;

create or replace function public.company_rate_application(p_app uuid, p_rating int)
returns void language plpgsql security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.applications where id = p_app;
  if v_org is null then
    raise exception 'That application does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'applicant.decide');
  if p_rating is not null and (p_rating < 1 or p_rating > 5) then
    raise exception 'Rate from 1 to 5.' using errcode = 'GZ001';
  end if;
  update public.applications set internal_rating = p_rating where id = p_app;
end $$;

create or replace function public.company_add_application_note(p_app uuid, p_body text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_org uuid;
  v_id  uuid;
begin
  select org_id into v_org from public.applications where id = p_app;
  if v_org is null then
    raise exception 'That application does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'applicant.view');
  if coalesce(btrim(p_body), '') = '' then
    raise exception 'Write a note first.' using errcode = 'GZ001';
  end if;
  insert into public.application_notes (application_id, author_id, body)
  values (p_app, auth.uid(), left(btrim(p_body), 4000))
  returning id into v_id;
  return v_id;
end $$;

-- The company's own vacancy list, with the live pipeline counts behind each one.
create or replace function public.company_list_jobs(p_org uuid, p_status public.job_status default null)
returns table (
  job_id          uuid,
  title           text,
  status          public.job_status,
  employment_type public.employment_type,
  work_arrangement public.work_arrangement,
  experience_level public.experience_level,
  location_city   text,
  location_country text,
  track_name      text,
  openings        int,
  published_at    timestamptz,
  application_deadline date,
  created_at      timestamptz,
  hiring_manager_name text,
  view_count      int,
  application_count int,
  shortlisted_count int,
  interview_count int,
  hired_count     int,
  new_count       int
)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'analytics.view');
  return query
    select j.id, j.title, j.status, j.employment_type, j.work_arrangement, j.experience_level,
           j.location_city, j.location_country, ct.name, j.openings, j.published_at,
           j.application_deadline, j.created_at, hm.full_name,
           (select count(*)::int from public.job_views v where v.job_id = j.id),
           (select count(*)::int from public.applications a where a.job_id = j.id),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'shortlisted'),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'interview'),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'hired'),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'submitted')
      from public.jobs j
      left join public.career_tracks ct on ct.id = j.career_track_id
      left join public.profiles hm on hm.id = j.hiring_manager_id
     where j.org_id = p_org
       and (p_status is null or j.status = p_status)
     order by case j.status when 'published' then 0 when 'draft' then 1 when 'paused' then 2 else 3 end,
              j.created_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------
alter table public.jobs                           enable row level security;
alter table public.job_screening_questions        enable row level security;
alter table public.job_views                      enable row level security;
alter table public.applications                   enable row level security;
alter table public.application_screening_answers  enable row level security;
alter table public.application_status_history      enable row level security;
alter table public.application_notes              enable row level security;

-- Jobs: a published vacancy from a verified employer is public; everything else is team-only.
create policy jobs_select_published on public.jobs for select
  using (status = 'published' and public.is_org_verified(org_id));
create policy jobs_select_team on public.jobs for select
  using (public.is_org_member(org_id));
create policy jobs_select_admin on public.jobs for select using (public.is_admin());

create policy screening_select_public on public.job_screening_questions for select
  using (exists (select 1 from public.jobs j
                  where j.id = job_id and j.status = 'published' and public.is_org_verified(j.org_id)));
create policy screening_select_team on public.job_screening_questions for select
  using (exists (select 1 from public.jobs j where j.id = job_id and public.is_org_member(j.org_id)));

-- Views are written through record_job_view() and read only as aggregates by the team.
create policy job_views_select_team on public.job_views for select
  using (exists (select 1 from public.jobs j where j.id = job_id and public.org_can(j.org_id, 'analytics.view')));

-- Applications: the candidate sees their own rows, the employing team sees the rows for their own
-- organization, and nobody sees anyone else's. This is the tenant boundary that matters most.
create policy applications_select_candidate on public.applications for select
  using (candidate_id = auth.uid());
create policy applications_select_org on public.applications for select
  using (public.org_can(org_id, 'applicant.view'));

create policy app_answers_select_candidate on public.application_screening_answers for select
  using (exists (select 1 from public.applications a
                  where a.id = application_id and a.candidate_id = auth.uid()));
create policy app_answers_select_org on public.application_screening_answers for select
  using (exists (select 1 from public.applications a
                  where a.id = application_id and public.org_can(a.org_id, 'applicant.view')));

create policy app_history_select_candidate on public.application_status_history for select
  using (exists (select 1 from public.applications a
                  where a.id = application_id and a.candidate_id = auth.uid()));
create policy app_history_select_org on public.application_status_history for select
  using (exists (select 1 from public.applications a
                  where a.id = application_id and public.org_can(a.org_id, 'applicant.view')));

-- Internal notes are never readable by the candidate.
create policy app_notes_select_org on public.application_notes for select
  using (exists (select 1 from public.applications a
                  where a.id = application_id and public.org_can(a.org_id, 'applicant.view')));
create policy app_notes_delete_own on public.application_notes for delete
  using (author_id = auth.uid());

-- ---------------------------------------------------------------------------
-- Privileges. Every write goes through a function above, so clients get SELECT only.
-- ---------------------------------------------------------------------------
grant select on public.jobs, public.job_screening_questions to anon, authenticated;
grant select on public.job_views, public.applications, public.application_screening_answers,
                public.application_status_history, public.application_notes to authenticated;
grant delete on public.application_notes to authenticated;  -- own notes only (RLS)

revoke insert, update, delete on public.jobs, public.job_screening_questions, public.job_views,
  public.applications, public.application_screening_answers, public.application_status_history
  from anon, authenticated;

revoke execute on function
  public.applications_sync_org(),
  public.application_transition_allowed(public.application_status, public.application_status, text),
  public.company_upsert_job(uuid, uuid, jsonb),
  public.company_set_job_status(uuid, public.job_status),
  public.company_duplicate_job(uuid),
  public.company_set_screening_questions(uuid, jsonb),
  public.search_jobs(text, uuid, public.employment_type, public.work_arrangement, public.experience_level, text, int, int),
  public.get_job(uuid), public.record_job_view(uuid),
  public.apply_to_job(uuid, text, jsonb), public.withdraw_application(uuid, text),
  public.my_applications(),
  public.company_list_applications(uuid, uuid, public.application_status, text, int, int),
  public.company_get_application(uuid),
  public.company_set_application_status(uuid, public.application_status, text, text),
  public.company_bulk_set_status(uuid[], public.application_status, text),
  public.company_rate_application(uuid, int),
  public.company_add_application_note(uuid, text),
  public.company_list_jobs(uuid, public.job_status)
  from public, anon, authenticated;

grant execute on function
  public.company_upsert_job(uuid, uuid, jsonb),
  public.company_set_job_status(uuid, public.job_status),
  public.company_duplicate_job(uuid),
  public.company_set_screening_questions(uuid, jsonb),
  public.get_job(uuid), public.record_job_view(uuid),
  public.apply_to_job(uuid, text, jsonb), public.withdraw_application(uuid, text),
  public.my_applications(),
  public.company_list_applications(uuid, uuid, public.application_status, text, int, int),
  public.company_get_application(uuid),
  public.company_set_application_status(uuid, public.application_status, text, text),
  public.company_bulk_set_status(uuid[], public.application_status, text),
  public.company_rate_application(uuid, int),
  public.company_add_application_note(uuid, text),
  public.company_list_jobs(uuid, public.job_status)
  to authenticated;

-- Job search and the job advert itself are open to visitors who have not signed in yet, the way a
-- careers page is. Recording a view stays signed-in only, so view counts cannot be inflated
-- anonymously.
grant execute on function
  public.search_jobs(text, uuid, public.employment_type, public.work_arrangement, public.experience_level, text, int, int),
  public.get_job(uuid)
  to anon, authenticated;
grant execute on function
  public.application_transition_allowed(public.application_status, public.application_status, text)
  to authenticated;
