-- HIRIZA performance remediation (0035).
-- Additive only: migrations 0001-0034 remain unchanged.
-- Existing table grants, RLS policies and function ACLs are preserved by CREATE OR REPLACE.

-- ---------------------------------------------------------------------------
-- 1. Missing indexes identified by the read/query inventory.
--    Existing indexes for primary keys, org/status filters, job views, notifications,
--    assessment sessions, and retry queues are reused rather than duplicated.
-- ---------------------------------------------------------------------------

create extension if not exists pg_trgm with schema extensions;

-- Substring ILIKE predicates used by candidate/job search.
create index if not exists profiles_full_name_trgm
  on public.profiles using gin (full_name extensions.gin_trgm_ops);
create index if not exists profiles_email_trgm
  on public.profiles using gin (email extensions.gin_trgm_ops);
create index if not exists jobs_title_trgm
  on public.jobs using gin (title extensions.gin_trgm_ops);
create index if not exists jobs_location_city_trgm
  on public.jobs using gin (location_city extensions.gin_trgm_ops);
create index if not exists jobs_location_country_trgm
  on public.jobs using gin (location_country extensions.gin_trgm_ops);
create index if not exists organizations_name_trgm
  on public.organizations using gin (name extensions.gin_trgm_ops);

-- Company application pagination and optional job filtering.
create index if not exists applications_org_applied
  on public.applications (org_id, applied_at desc);
create index if not exists applications_org_job_applied
  on public.applications (org_id, job_id, applied_at desc);

-- Ordered company profile/reference lists.
create index if not exists organization_locations_org_hq
  on public.organization_locations (org_id, is_headquarters desc);
create index if not exists organization_documents_org_created
  on public.organization_documents (org_id, created_at desc);
create index if not exists career_tracks_active_sort
  on public.career_tracks (sort_order, id) where is_active;

-- Webhook destination listing and pending delivery counts.
create index if not exists organization_webhooks_org_created
  on public.organization_webhooks (org_id, created_at);
create index if not exists webhook_deliveries_webhook_pending
  on public.webhook_deliveries (webhook_id, status)
  where status in ('pending', 'sending');

-- Organization audit activity lookup uses a JSONB org_id expression predicate.
create index if not exists audit_logs_org_created
  on public.audit_logs ((details ->> 'org_id'), created_at desc);

-- Deferred Talent Pool backend remains intact; index its actual pool listing path.
create index if not exists talent_pool_members_pool_created
  on public.talent_pool_members (pool_id, created_at desc);

-- Best non-demo score lookup used by application and pool responses.
create index if not exists assessment_results_student_best
  on public.assessment_results (student_id, score desc)
  where not is_demo;

-- Batched interview/application aggregates.
create index if not exists company_interviews_application_active
  on public.company_interviews (application_id, status)
  where status <> 'cancelled';
create index if not exists interview_evaluations_submitted
  on public.interview_evaluations (interview_id, submitted_at)
  where submitted_at is not null;

-- Company job list uses a CASE expression for its display order.
create index if not exists jobs_org_display_order
  on public.jobs (
    org_id,
    (case status when 'pending_review' then 0 when 'rejected' then 1 when 'published' then 2
                 when 'draft' then 3 when 'paused' then 4 when 'expired' then 5 else 6 end),
    created_at desc
  );

-- Published-job search equality/range filters not covered by jobs_track/jobs_discovery.
create index if not exists jobs_employment_published
  on public.jobs (employment_type) where status = 'published';
create index if not exists jobs_arrangement_published
  on public.jobs (work_arrangement) where status = 'published';
create index if not exists jobs_level_published
  on public.jobs (experience_level) where status = 'published';
create index if not exists jobs_deadline_published
  on public.jobs (application_deadline, published_at desc) where status = 'published';

-- ---------------------------------------------------------------------------
-- 2. Company job list: aggregate views/applications once for all scoped jobs.
-- ---------------------------------------------------------------------------

create or replace function public.company_list_jobs(p_org uuid, p_status public.job_status default null)
returns table (
  job_id uuid, title text, status public.job_status,
  employment_type public.employment_type, work_arrangement public.work_arrangement,
  experience_level public.experience_level, location_city text, location_country text,
  track_name text, category text, openings int, published_at timestamptz,
  application_deadline date, created_at timestamptz, hiring_manager_name text,
  view_count int, application_count int, shortlisted_count int, interview_count int,
  hired_count int, new_count int,
  submitted_for_review_at timestamptz, review_note text, approved_at timestamptz,
  expires_at timestamptz, days_left int, renewal_count int, risk_flag_count int,
  can_renew boolean, changed_since_approval boolean
)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'analytics.view');
  return query
    with scoped_jobs as materialized (
      select j.*
        from public.jobs j
       where j.org_id = p_org
         and (p_status is null or j.status = p_status)
    ),
    view_counts as (
      select v.job_id, count(*)::int as n
        from public.job_views v
        join scoped_jobs j on j.id = v.job_id
       group by v.job_id
    ),
    application_counts as (
      select a.job_id,
             count(*)::int as total,
             count(*) filter (where a.status = 'shortlisted')::int as shortlisted,
             count(*) filter (where a.status = 'interview')::int as interviewing,
             count(*) filter (where a.status = 'hired')::int as hired,
             count(*) filter (where a.status = 'submitted')::int as new
        from public.applications a
        join scoped_jobs j on j.id = a.job_id
       group by a.job_id
    )
    select j.id, j.title, j.status, j.employment_type, j.work_arrangement, j.experience_level,
           j.location_city, j.location_country, ct.name, j.category, j.openings, j.published_at,
           j.application_deadline, j.created_at, hm.full_name,
           coalesce(vc.n, 0), coalesce(ac.total, 0), coalesce(ac.shortlisted, 0),
           coalesce(ac.interviewing, 0), coalesce(ac.hired, 0), coalesce(ac.new, 0),
           j.submitted_for_review_at, j.review_note, j.approved_at, j.expires_at,
           case when j.expires_at is null then null
                else greatest(0, ceil(extract(epoch from (j.expires_at - now())) / 86400))::int end,
           j.renewal_count, jsonb_array_length(j.risk_flags),
           (j.approved_content_hash = public.job_content_hash(j)
             and (j.status = 'expired'
                  or (j.status in ('published','paused') and j.expires_at <= now() + interval '10 days'))),
           (j.approved_content_hash is not null and j.approved_content_hash <> public.job_content_hash(j))
      from scoped_jobs j
      left join public.career_tracks ct on ct.id = j.career_track_id
      left join public.profiles hm on hm.id = j.hiring_manager_id
      left join view_counts vc on vc.job_id = j.id
      left join application_counts ac on ac.job_id = j.id
     order by case j.status when 'pending_review' then 0 when 'rejected' then 1 when 'published' then 2
                            when 'draft' then 3 when 'paused' then 4 when 'expired' then 5 else 6 end,
              j.created_at desc;
end $$;

-- Replace the per-history-row profile lookup with one batched join.
create or replace function public.company_job_history(p_job uuid)
returns table (from_status public.job_status, to_status public.job_status, actor_side text,
               actor_name text, note text, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.jobs where id = p_job;
  if v_org is null or public.org_role_of(v_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select h.from_status, h.to_status, h.actor_side,
           case when h.actor_side = 'admin' then 'Hiriza moderator'
                else p.full_name end,
           h.note, h.created_at
      from public.job_status_history h
      left join public.profiles p on p.id = h.changed_by
     where h.job_id = p_job
     order by h.created_at, h.id;
end $$;

-- ---------------------------------------------------------------------------
-- 3. Company applications: page first, then batch skills, best scores and interviews.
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
    with base as materialized (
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
    ),
    totals as (
      select count(*)::bigint as total_count from base
    ),
    page as materialized (
      select b.*
        from base b
       order by b.applied_at desc
       limit least(greatest(coalesce(p_limit, 50), 1), 200)
      offset greatest(coalesce(p_offset, 0), 0)
    ),
    page_candidates as (
      select distinct p.candidate_id from page p
    ),
    skill_lists as (
      select s.student_id, array_agg(s.skill order by s.skill) as skills
        from public.student_skills s
        join page_candidates pc on pc.candidate_id = s.student_id
       group by s.student_id
    ),
    best_scores as (
      select r.student_id, max(r.score) as best_ai_score
        from public.assessment_results r
        join page_candidates pc on pc.candidate_id = r.student_id
       where not r.is_demo
       group by r.student_id
    ),
    interview_counts as (
      select i.application_id, count(*)::int as interview_count
        from public.company_interviews i
        join page p on p.id = i.application_id
       where i.status <> 'cancelled'
       group by i.application_id
    )
    select p.id, p.job_id, p.j_title, p.candidate_id, pr.full_name,
           case when public.candidate_contact_released(p_org, p.candidate_id) then pr.email end,
           sp.location, sp.college, sp.degree, sp.graduation_year, ct.name,
           coalesce(sl.skills, '{}'::text[]),
           p.status, p.internal_rating, p.applied_at, p.status_changed_at,
           p.resume_path is not null,
           bs.best_ai_score,
           coalesce(ic.interview_count, 0),
           totals.total_count
      from page p
      cross join totals
      join public.profiles pr on pr.id = p.candidate_id
      left join public.student_profiles sp on sp.user_id = p.candidate_id
      left join public.career_tracks ct on ct.id = sp.career_track_id
      left join skill_lists sl on sl.student_id = p.candidate_id
      left join best_scores bs on bs.student_id = p.candidate_id
      left join interview_counts ic on ic.application_id = p.id
     order by p.applied_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- 4. Public job search: calculate applicant counts for the returned page once.
--    The public employer/contact privacy rules and date semantics are unchanged.
-- ---------------------------------------------------------------------------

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
  with base as materialized (
    select j.*, o.name as o_name, o.logo_path as o_logo, o.industry as o_industry, ct.name as ct_name
      from public.jobs j
      join public.organizations o on o.id = j.org_id
      left join public.career_tracks ct on ct.id = j.career_track_id
     where j.status = 'published'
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
  ),
  totals as (
    select count(*)::bigint as total_count from base
  ),
  page as materialized (
    select b.*
      from base b
     order by b.published_at desc nulls last
     limit least(greatest(coalesce(p_limit, 20), 1), 50)
    offset greatest(coalesce(p_offset, 0), 0)
  ),
  application_counts as (
    select a.job_id, count(*)::int as applicant_count
      from public.applications a
      join page p on p.id = a.job_id
     group by a.job_id
  )
  select p.id, p.title,
         case when public.is_org_member(p.org_id) then p.org_id else null::uuid end,
         case when public.is_org_member(p.org_id) then p.o_name else 'Confidential employer' end,
         case when public.is_org_member(p.org_id) then p.o_logo else null::text end,
         case when public.is_org_member(p.org_id) then p.o_industry else null::text end,
         p.ct_name,
         p.employment_type, p.work_arrangement, p.experience_level,
         p.location_city, p.location_country,
         case when p.salary_is_public then p.salary_min end,
         case when p.salary_is_public then p.salary_max end,
         case when p.salary_is_public then p.salary_currency end,
         case when p.salary_is_public then p.salary_period end,
         p.skills, p.published_at, p.application_deadline,
         coalesce(ac.applicant_count, 0), totals.total_count
    from page p
    cross join totals
    left join application_counts ac on ac.job_id = p.id
   order by p.published_at desc nulls last
$$;

-- ---------------------------------------------------------------------------
-- 5. Webhook list: aggregate pending delivery counts once per organization.
-- ---------------------------------------------------------------------------

create or replace function public.company_list_webhooks(p_org uuid)
returns table (webhook_id uuid, channel text, label text, url_hint text, events text[], active boolean,
               created_at timestamptz, last_success_at timestamptz, last_failure_at timestamptz,
               last_error text, consecutive_failures int, pending int)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'org.settings');
  return query
    with scoped_webhooks as materialized (
      select w.* from public.organization_webhooks w where w.org_id = p_org
    ),
    pending_counts as (
      select d.webhook_id, count(*)::int as pending
        from public.webhook_deliveries d
        join scoped_webhooks w on w.id = d.webhook_id
       where d.status in ('pending', 'sending')
       group by d.webhook_id
    )
    select w.id, w.channel, w.label, public.webhook_url_hint(w.url), w.events, w.active, w.created_at,
           w.last_success_at, w.last_failure_at, w.last_error, w.consecutive_failures,
           coalesce(pc.pending, 0)
      from scoped_webhooks w
      left join pending_counts pc on pc.webhook_id = w.id
     order by w.created_at;
end $$;

-- ---------------------------------------------------------------------------
-- 6. Application detail: join history/note authors in their aggregate scans.
-- ---------------------------------------------------------------------------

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
        'id', pr.id, 'full_name', pr.full_name,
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
               'note', h.note, 'created_at', h.created_at, 'actor_name', hp.full_name)
             order by h.created_at)
        from public.application_status_history h
        left join public.profiles hp on hp.id = h.changed_by
       where h.application_id = p_app), '[]'::jsonb),
    'notes', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', n.id, 'body', n.body, 'created_at', n.created_at, 'author_name', np.full_name)
             order by n.created_at desc)
        from public.application_notes n
        left join public.profiles np on np.id = n.author_id
       where n.application_id = p_app), '[]'::jsonb)
  );
end $$;

-- ---------------------------------------------------------------------------
-- 7. Team invitations: resolve inviter names in the same joined scan.
-- ---------------------------------------------------------------------------

create or replace function public.org_list_invitations(p_org uuid, p_include_closed boolean default false)
returns table (
  invitation_id uuid,
  email         text,
  role          public.org_role,
  job_title     text,
  state         text,
  token         text,
  expires_at    timestamptz,
  created_at    timestamptz,
  last_sent_at  timestamptz,
  send_count    int,
  can_resend    boolean,
  invited_by_name text
)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'org.members');
  return query
    select i.id, i.email, i.role, i.job_title, s.state,
           case when s.state = 'open' then i.token end,
           i.expires_at, i.created_at, i.last_sent_at, i.send_count,
           (s.state in ('open', 'expired') and i.send_count < 6
            and i.last_sent_at <= now() - interval '10 minutes'
            and public.can_manage_role(p_org, i.role)),
           inviter.full_name
      from public.organization_invitations i
      left join public.profiles inviter on inviter.id = i.invited_by
      cross join lateral (select case
          when i.accepted_at is not null then 'accepted'
          when i.revoked_at is not null then 'revoked'
          when i.expires_at <= now() then 'expired'
          else 'open' end as state) s
     where i.org_id = p_org
       and (p_include_closed or s.state in ('open', 'expired'))
     order by i.created_at desc
     limit 200;
end $$;

-- ---------------------------------------------------------------------------
-- 8. Company dashboard: join actor names once for the recent-activity page.
--    Fixed dashboard metric aggregates are bounded scalar stats, not row N+1s.
-- ---------------------------------------------------------------------------

create or replace function public.company_dashboard(p_org uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_role public.org_role;
  v_people boolean;
  v_numbers boolean;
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
                   'actor_name', actor.full_name) as x
            from public.audit_logs l
            left join public.profiles actor on actor.id = l.actor_id
           where l.details ->> 'org_id' = p_org::text
           order by l.created_at desc limit 10) s), '[]'::jsonb));
  else
    v_result := v_result || jsonb_build_object('recent_activity', '[]'::jsonb);
  end if;

  return v_result;
end $$;

-- ---------------------------------------------------------------------------
-- 9. Deferred Talent Pool backend: batch discoverability, consent, skills,
--    assessment scores and application checks across all pool members.
--    The existing candidate_is_discoverable rule is copied set-wise without
--    changing its consent, role, account-status or assessment requirements.
-- ---------------------------------------------------------------------------

create or replace function public.company_list_pool_candidates(p_pool uuid)
returns table (candidate_id uuid, full_name text, location text, college text, track_name text, skills text[],
               best_ai_score numeric, note text, added_at timestamptz, added_by_name text,
               still_discoverable boolean, already_applied boolean)
language plpgsql stable security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.talent_pools where id = p_pool;
  if v_org is null or not public.org_can(v_org, 'applicant.view') then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  return query
    with members as materialized (
      select m.* from public.talent_pool_members m where m.pool_id = p_pool
    ),
    member_ids as (
      select distinct m.candidate_id from members m
    ),
    latest_consent as (
      select distinct on (c.student_id) c.student_id, c.granted
        from public.employer_visibility_consents c
        join member_ids mi on mi.candidate_id = c.student_id
       order by c.student_id, c.created_at desc
    ),
    discoverability as (
      select mi.candidate_id,
             (p.account_status = 'active'
              and r.user_id is not null
              and sp.career_track_id is not null
              and coalesce(lc.granted, false)
              and exists (select 1 from public.assessment_results ar
                           where ar.student_id = mi.candidate_id and not ar.is_demo)) as discoverable
        from member_ids mi
        join public.profiles p on p.id = mi.candidate_id
        left join public.user_roles r on r.user_id = mi.candidate_id and r.role = 'student'
        left join public.student_profiles sp on sp.user_id = mi.candidate_id
        left join latest_consent lc on lc.student_id = mi.candidate_id
    ),
    applications_for_org as (
      select distinct a.candidate_id
        from public.applications a
        join member_ids mi on mi.candidate_id = a.candidate_id
       where a.org_id = v_org
    ),
    skill_lists as (
      select s.student_id, array_agg(s.skill order by s.skill) as skills
        from public.student_skills s
        join member_ids mi on mi.candidate_id = s.student_id
       group by s.student_id
    ),
    best_scores as (
      select ar.student_id, max(ar.score) as score
        from public.assessment_results ar
        join member_ids mi on mi.candidate_id = ar.student_id
       where not ar.is_demo
       group by ar.student_id
    )
    select m.candidate_id,
           case when coalesce(d.discoverable, false) or ap.candidate_id is not null then pr.full_name end,
           case when coalesce(d.discoverable, false) or ap.candidate_id is not null then sp.location end,
           case when coalesce(d.discoverable, false) or ap.candidate_id is not null then sp.college end,
           case when coalesce(d.discoverable, false) or ap.candidate_id is not null then ct.name end,
           case when coalesce(d.discoverable, false) or ap.candidate_id is not null
                then coalesce(sl.skills, '{}'::text[]) else '{}'::text[] end,
           case when coalesce(d.discoverable, false) or ap.candidate_id is not null then bs.score end,
           m.note, m.created_at, adder.full_name,
           coalesce(d.discoverable, false), ap.candidate_id is not null
      from members m
      join public.profiles pr on pr.id = m.candidate_id
      left join public.student_profiles sp on sp.user_id = m.candidate_id
      left join public.career_tracks ct on ct.id = sp.career_track_id
      left join public.profiles adder on adder.id = m.added_by
      left join discoverability d on d.candidate_id = m.candidate_id
      left join applications_for_org ap on ap.candidate_id = m.candidate_id
      left join skill_lists sl on sl.student_id = m.candidate_id
      left join best_scores bs on bs.student_id = m.candidate_id
     order by m.created_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- 10. Company interviews: batch interviewer assignments and evaluation metrics.
--     The existing function remains deployed, authenticated and scoped to the org.
-- ---------------------------------------------------------------------------

create or replace function public.company_list_interviews(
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
    with scoped_interviews as materialized (
      select i.*
        from public.company_interviews i
       where i.org_id = p_org
         and (p_status is null or i.status = p_status)
         and (p_from is null or i.scheduled_at >= p_from)
         and (p_to is null or i.scheduled_at <= p_to)
         and (v_role <> 'interviewer'
              or exists (select 1 from public.interview_assignments ia
                          where ia.interview_id = i.id and ia.user_id = auth.uid()))
    ),
    evaluation_by_reviewer as (
      select e.interview_id, e.evaluator_id, bool_or(e.submitted_at is not null) as submitted
        from public.interview_evaluations e
        join scoped_interviews si on si.id = e.interview_id
       group by e.interview_id, e.evaluator_id
    ),
    evaluation_stats as (
      select e.interview_id,
             count(*) filter (where e.submitted_at is not null)::int as evaluation_count,
             round(avg(e.overall_score) filter (where e.submitted_at is not null), 1) as average_score,
             coalesce(bool_or(e.evaluator_id = auth.uid() and e.submitted_at is not null), false)
               as my_evaluation_submitted
        from public.interview_evaluations e
        join scoped_interviews si on si.id = e.interview_id
       group by e.interview_id
    ),
    interviewer_lists as (
      select ia.interview_id,
             jsonb_agg(jsonb_build_object(
               'user_id', ia.user_id, 'is_lead', ia.is_lead, 'name', p.full_name,
               'submitted', coalesce(er.submitted, false)
             ) order by ia.is_lead desc, p.full_name) as interviewers
        from public.interview_assignments ia
        join scoped_interviews si on si.id = ia.interview_id
        join public.profiles p on p.id = ia.user_id
        left join evaluation_by_reviewer er
          on er.interview_id = ia.interview_id and er.evaluator_id = ia.user_id
       group by ia.interview_id
    )
    select i.id, a.id, j.id, j.title, a.candidate_id, pr.full_name,
           i.round_name, i.round_number, i.mode, i.status, i.scheduled_at, i.duration_minutes,
           i.meeting_url, i.location,
           coalesce(il.interviewers, '[]'::jsonb),
           coalesce(es.my_evaluation_submitted, false),
           coalesce(es.evaluation_count, 0), es.average_score,
           i.candidate_response, i.candidate_response_note,
           i.candidate_responded_at, i.candidate_suggested_slots
      from scoped_interviews i
      join public.applications a on a.id = i.application_id
      join public.jobs j on j.id = a.job_id
      join public.profiles pr on pr.id = a.candidate_id
      left join interviewer_lists il on il.interview_id = i.id
      left join evaluation_stats es on es.interview_id = i.id
     order by i.scheduled_at;
end $$;

-- ---------------------------------------------------------------------------
-- 11. Admin organization list: grouped counts instead of three correlated counts
--     for every organization row.
-- ---------------------------------------------------------------------------

create or replace function public.admin_list_organizations(p_status public.org_verification_status default null)
returns table (
  org_id              uuid,
  name                text,
  slug                text,
  website_url         text,
  industry            text,
  registration_number text,
  tax_id              text,
  verification_status public.org_verification_status,
  verification_note   text,
  submitted_at        timestamptz,
  created_at          timestamptz,
  owner_email         text,
  owner_name          text,
  member_count        int,
  document_count      int,
  job_count           int
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    with member_counts as (
      select m.org_id, count(*)::int as n
        from public.organization_members m
       where m.status = 'active'
       group by m.org_id
    ),
    document_counts as (
      select d.org_id, count(*)::int as n
        from public.organization_documents d
       group by d.org_id
    ),
    job_counts as (
      select j.org_id, count(*)::int as n
        from public.jobs j
       group by j.org_id
    )
    select o.id, o.name, o.slug, o.website_url, o.industry, o.registration_number, o.tax_id,
           o.verification_status, o.verification_note, o.verification_submitted_at, o.created_at,
           ow.email, ow.full_name,
           coalesce(mc.n, 0), coalesce(dc.n, 0), coalesce(jc.n, 0)
      from public.organizations o
      left join public.organization_members om
             on om.org_id = o.id and om.role = 'owner' and om.status = 'active'
      left join public.profiles ow on ow.id = om.user_id
      left join member_counts mc on mc.org_id = o.id
      left join document_counts dc on dc.org_id = o.id
      left join job_counts jc on jc.org_id = o.id
     where p_status is null or o.verification_status = p_status
     order by case o.verification_status when 'pending' then 0 else 1 end,
              coalesce(o.verification_submitted_at, o.created_at) desc;
end $$;

-- ---------------------------------------------------------------------------
-- 12. Admin account requests: join requester organization role once.
-- ---------------------------------------------------------------------------

create or replace function public.admin_list_account_requests(p_status text default null)
returns table (request_id uuid, org_id uuid, org_name text, kind text, label text, details text, status text,
               admin_note text, requested_by_name text, requested_by_email text, requester_role public.org_role,
               created_at timestamptz, updated_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select r.id, r.org_id, o.name, r.kind, public.account_request_label(r.kind), r.details, r.status,
           r.admin_note, p.full_name, p.email, m.role,
           r.created_at, r.updated_at
      from public.account_requests r
      join public.profiles p on p.id = r.requested_by
      left join public.organizations o on o.id = r.org_id
      left join public.organization_members m
        on m.org_id = r.org_id and m.user_id = r.requested_by
     where (p_status is null and r.status in ('open', 'in_progress')) or r.status = p_status
     order by r.created_at;
end $$;

-- Additional indexes for retained but currently deferred discovery/conversation backends.
create index if not exists student_profiles_location_trgm
  on public.student_profiles using gin (location extensions.gin_trgm_ops);
create index if not exists student_profiles_college_trgm
  on public.student_profiles using gin (college extensions.gin_trgm_ops);
create index if not exists student_profiles_degree_trgm
  on public.student_profiles using gin (degree extensions.gin_trgm_ops);
create index if not exists student_profiles_branch_trgm
  on public.student_profiles using gin (branch extensions.gin_trgm_ops);
create index if not exists student_skills_skill_trgm
  on public.student_skills using gin (skill extensions.gin_trgm_ops);
create index if not exists student_profiles_career_track
  on public.student_profiles (career_track_id) where career_track_id is not null;
create index if not exists applications_org_candidate
  on public.applications (org_id, candidate_id);
create index if not exists talent_pool_members_org_candidate
  on public.talent_pool_members (org_id, candidate_id);
create index if not exists messages_unread_by_conversation
  on public.messages (conversation_id, sender_side) where read_at is null;
create index if not exists organization_members_org_role_active
  on public.organization_members (org_id, role, user_id) where status = 'active';
create index if not exists jobs_org_published_created
  on public.jobs (org_id, published_at desc nulls last, created_at desc);

-- ---------------------------------------------------------------------------
-- 13. Pool listing: batch member counts across pools.
-- ---------------------------------------------------------------------------

create or replace function public.company_list_pools(p_org uuid)
returns table (pool_id uuid, name text, description text, colour text, member_count int, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if public.org_role_of(p_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    with scoped_pools as materialized (
      select p.* from public.talent_pools p where p.org_id = p_org
    ),
    member_counts as (
      select m.pool_id, count(*)::int as n
        from public.talent_pool_members m
        join scoped_pools p on p.id = m.pool_id
       group by m.pool_id
    )
    select p.id, p.name, p.description, p.colour, coalesce(mc.n, 0), p.created_at
      from scoped_pools p
      left join member_counts mc on mc.pool_id = p.id
     order by p.name;
end $$;

-- ---------------------------------------------------------------------------
-- 14. Discovery search: batch candidate eligibility and all candidate aggregates.
--     This function remains in the deferred discovery backend; it is not activated
--     as a Company Side V1 route by this migration.
-- ---------------------------------------------------------------------------

create or replace function public.company_search_candidates(
  p_org    uuid,
  p_query  text default null,
  p_track  uuid default null,
  p_skills text[] default null,
  p_location text default null,
  p_min_graduation_year int default null,
  p_max_graduation_year int default null,
  p_min_score numeric default null,
  p_limit  int default 25,
  p_offset int default 0
) returns table (
  candidate_id    uuid,
  full_name       text,
  headline        text,
  location        text,
  college         text,
  degree          text,
  branch          text,
  graduation_year int,
  track_name      text,
  skills          text[],
  best_ai_score   numeric,
  project_count   int,
  experience_count int,
  has_resume      boolean,
  already_applied boolean,
  in_talent_pool  boolean,
  total_count     bigint
)
language plpgsql stable security definer set search_path = public as $$
declare v_floor numeric;
begin
  perform public.require_org_capability(p_org, 'candidate.search');
  if not public.is_org_verified(p_org) then
    raise exception 'Your organization has to be verified before you can search candidates.' using errcode = 'GZ001';
  end if;

  v_floor := greatest(
    public.get_setting_number('discovery_min_ai_score', 0),
    coalesce(p_min_score, 0)
  );

  return query
    with latest_consents as (
      select distinct on (c.student_id) c.student_id, c.granted
        from public.employer_visibility_consents c
        join public.student_profiles sp on sp.user_id = c.student_id
       order by c.student_id, c.created_at desc
    ),
    assessed_candidates as (
      select distinct r.student_id
        from public.assessment_results r
       where not r.is_demo
    ),
    eligible as materialized (
      select sp.user_id, sp.career_track_id,
             pr.full_name,
             sp.location, sp.college, sp.degree, sp.branch, sp.graduation_year,
             sp.resume_path,
             ct.name as track_name
        from public.student_profiles sp
        join public.profiles pr on pr.id = sp.user_id
        join public.user_roles ur on ur.user_id = sp.user_id and ur.role = 'student'
        join assessed_candidates ac on ac.student_id = sp.user_id
        left join latest_consents lc on lc.student_id = sp.user_id
        left join public.career_tracks ct on ct.id = sp.career_track_id
       where pr.account_status = 'active'
         and sp.career_track_id is not null
         and coalesce(lc.granted, false)
    ),
    skill_lists as (
      select s.student_id, array_agg(s.skill order by s.skill) as skills
        from public.student_skills s
        join eligible e on e.user_id = s.student_id
       group by s.student_id
    ),
    ai_scores as (
      select r.student_id, max(r.score) as best_score
        from public.assessment_results r
        join public.assessment_sessions ss on ss.id = r.session_id
        join public.assessment_templates t on t.id = ss.template_id
        join eligible e on e.user_id = r.student_id
       where not r.is_demo and t.kind = 'ai_interview'
       group by r.student_id
    ),
    project_counts as (
      select p.student_id, count(*)::int as project_count
        from public.student_projects p
        join eligible e on e.user_id = p.student_id
       group by p.student_id
    ),
    experience_counts as (
      select x.student_id, count(*)::int as experience_count
        from public.student_experiences x
        join eligible e on e.user_id = x.student_id
       group by x.student_id
    ),
    candidate_data as materialized (
      select e.*,
             coalesce(sl.skills, '{}'::text[]) as skills,
             sc.best_score,
             coalesce(pc.project_count, 0) as project_count,
             coalesce(ec.experience_count, 0) as experience_count
        from eligible e
        left join skill_lists sl on sl.student_id = e.user_id
        left join ai_scores sc on sc.student_id = e.user_id
        left join project_counts pc on pc.student_id = e.user_id
        left join experience_counts ec on ec.student_id = e.user_id
    ),
    skill_filter as (
      select distinct s.student_id
        from public.student_skills s
       where p_skills is not null
         and array_length(p_skills, 1) is not null
         and exists (
           select 1 from unnest(p_skills) ps
            where s.skill ilike '%' || btrim(ps) || '%'
         )
    ),
    query_skill_matches as (
      select distinct s.student_id
        from public.student_skills s
       where nullif(btrim(coalesce(p_query, '')), '') is not null
         and s.skill ilike '%' || btrim(p_query) || '%'
    ),
    applied_candidates as (
      select distinct a.candidate_id
        from public.applications a
       where a.org_id = p_org
    ),
    pooled_candidates as (
      select distinct m.candidate_id
        from public.talent_pool_members m
       where m.org_id = p_org
    ),
    filtered as materialized (
      select c.*
        from candidate_data c
        left join skill_filter sf on sf.student_id = c.user_id
        left join query_skill_matches qsm on qsm.student_id = c.user_id
       where coalesce(c.best_score, -1) >= v_floor
         and (p_track is null or c.career_track_id = p_track)
         and (p_min_graduation_year is null or c.graduation_year >= p_min_graduation_year)
         and (p_max_graduation_year is null or c.graduation_year <= p_max_graduation_year)
         and (nullif(btrim(coalesce(p_location, '')), '') is null
              or c.location ilike '%' || btrim(p_location) || '%')
         and (p_skills is null or array_length(p_skills, 1) is null or sf.student_id is not null)
         and (nullif(btrim(coalesce(p_query, '')), '') is null
              or c.full_name ilike '%' || btrim(p_query) || '%'
              or c.college   ilike '%' || btrim(p_query) || '%'
              or c.degree    ilike '%' || btrim(p_query) || '%'
              or c.branch    ilike '%' || btrim(p_query) || '%'
              or qsm.student_id is not null)
    ),
    totals as (
      select count(*)::bigint as total_count from filtered
    ),
    page as (
      select f.* from filtered f
       order by f.best_score desc nulls last, f.full_name
       limit least(greatest(coalesce(p_limit, 25), 1), 100)
      offset greatest(coalesce(p_offset, 0), 0)
    )
    select p.user_id, p.full_name,
           nullif(btrim(concat_ws(' · ',
             nullif(p.track_name, ''),
             nullif(p.degree, ''),
             case when p.graduation_year is not null then 'Class of ' || p.graduation_year end)), ''),
           p.location, p.college, p.degree, p.branch, p.graduation_year, p.track_name, p.skills,
           p.best_score, p.project_count, p.experience_count,
           p.resume_path is not null,
           (ap.candidate_id is not null),
           (pool.candidate_id is not null),
           totals.total_count
      from page p
      cross join totals
      left join applied_candidates ap on ap.candidate_id = p.user_id
      left join pooled_candidates pool on pool.candidate_id = p.user_id
     order by p.best_score desc nulls last, p.full_name;
end $$;

-- ---------------------------------------------------------------------------
-- 15. Job performance: aggregate view/application/status-history metrics once
--     for the organization's jobs, keeping the original reporting definitions.
-- ---------------------------------------------------------------------------

create or replace function public.company_job_performance(p_org uuid, p_days int default 90)
returns table (
  job_id      uuid,
  title       text,
  status      public.job_status,
  published_at timestamptz,
  views       int,
  applications int,
  shortlisted int,
  interviewed int,
  hired       int,
  conversion_rate numeric,
  avg_days_to_shortlist numeric
)
language plpgsql stable security definer set search_path = public as $$
declare v_since timestamptz;
begin
  perform public.require_org_capability(p_org, 'analytics.view');
  v_since := now() - make_interval(days => least(greatest(coalesce(p_days, 90), 1), 730));
  return query
    with scoped_jobs as materialized (
      select j.* from public.jobs j where j.org_id = p_org
    ),
    view_stats as (
      select v.job_id,
             count(*)::int as all_views,
             count(*) filter (where v.created_at >= v_since)::int as recent_views
        from public.job_views v
        join scoped_jobs j on j.id = v.job_id
       group by v.job_id
    ),
    application_stats as (
      select a.job_id,
             count(*)::int as all_applications,
             count(*) filter (where a.applied_at >= v_since)::int as recent_applications,
             count(*) filter (where a.status = 'hired')::int as hired
        from public.applications a
        join scoped_jobs j on j.id = a.job_id
       group by a.job_id
    ),
    history_stats as (
      select a.job_id,
             count(distinct h.application_id)
               filter (where h.to_status in ('shortlisted','interview','offer','hired'))::int as shortlisted,
             count(distinct h.application_id)
               filter (where h.to_status in ('interview','offer','hired'))::int as interviewed,
             round(avg(extract(epoch from (h.created_at - a.applied_at)) / 86400.0)
               filter (where h.to_status = 'shortlisted')::numeric, 1) as avg_days_to_shortlist
        from public.application_status_history h
        join public.applications a on a.id = h.application_id
        join scoped_jobs j on j.id = a.job_id
       where h.to_status in ('shortlisted','interview','offer','hired')
       group by a.job_id
    )
    select j.id, j.title, j.status, j.published_at,
           coalesce(vs.recent_views, 0), coalesce(ast.recent_applications, 0),
           coalesce(hs.shortlisted, 0), coalesce(hs.interviewed, 0), coalesce(ast.hired, 0),
           case when coalesce(vs.all_views, 0) > 0
                then round(100.0 * coalesce(ast.all_applications, 0) / vs.all_views, 1) end,
           hs.avg_days_to_shortlist
      from scoped_jobs j
      left join view_stats vs on vs.job_id = j.id
      left join application_stats ast on ast.job_id = j.id
      left join history_stats hs on hs.job_id = j.id
     order by j.published_at desc nulls last, j.created_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- 16. Company time series: group each source by calendar day and join to the
--     generated date spine instead of executing three aggregates per day.
-- ---------------------------------------------------------------------------

create or replace function public.company_timeseries(p_org uuid, p_days int default 30)
returns table (day date, applications int, views int, hires int)
language plpgsql stable security definer set search_path = public as $$
declare v_days int;
begin
  perform public.require_org_capability(p_org, 'analytics.view');
  v_days := least(greatest(coalesce(p_days, 30), 1), 365);
  return query
    with days as (
      select d.day::date as day
        from generate_series(current_date - (v_days - 1), current_date, interval '1 day') d(day)
    ),
    application_counts as (
      select a.applied_at::date as day, count(*)::int as n
        from public.applications a
       where a.org_id = p_org
         and a.applied_at >= (current_date - (v_days - 1))::timestamptz
         and a.applied_at < (current_date + 1)::timestamptz
       group by a.applied_at::date
    ),
    scoped_jobs as (
      select j.id from public.jobs j where j.org_id = p_org
    ),
    view_counts as (
      select v.created_at::date as day, count(*)::int as n
        from public.job_views v
        join scoped_jobs j on j.id = v.job_id
       where v.created_at >= (current_date - (v_days - 1))::timestamptz
         and v.created_at < (current_date + 1)::timestamptz
       group by v.created_at::date
    ),
    hire_counts as (
      select h.created_at::date as day, count(*)::int as n
        from public.application_status_history h
        join public.applications a on a.id = h.application_id
       where a.org_id = p_org
         and h.to_status = 'hired'
         and h.created_at >= (current_date - (v_days - 1))::timestamptz
         and h.created_at < (current_date + 1)::timestamptz
       group by h.created_at::date
    )
    select d.day, coalesce(ac.n, 0), coalesce(vc.n, 0), coalesce(hc.n, 0)
      from days d
      left join application_counts ac on ac.day = d.day
      left join view_counts vc on vc.day = d.day
      left join hire_counts hc on hc.day = d.day
     order by d.day;
end $$;

-- ---------------------------------------------------------------------------
-- 17. Conversations: batch last-message previews and unread counts.
--     Candidate/company visibility and sender-side unread semantics are unchanged.
-- ---------------------------------------------------------------------------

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
    with scoped_conversations as materialized (
      select c.*
        from public.conversations c
       where (p_org is not null and c.org_id = p_org and public.org_can(c.org_id, 'message.send'))
          or (p_org is null and c.candidate_id = auth.uid())
    ),
    last_messages as (
      select distinct on (m.conversation_id)
             m.conversation_id, left(m.body, 160) as preview
        from public.messages m
        join scoped_conversations c on c.id = m.conversation_id
       order by m.conversation_id, m.created_at desc
    ),
    unread_counts as (
      select m.conversation_id, count(*)::int as unread_count
        from public.messages m
        join scoped_conversations c on c.id = m.conversation_id
       where m.read_at is null
         and m.sender_side <> (case when c.candidate_id = auth.uid() then 'candidate' else 'company' end)
       group by m.conversation_id
    )
    select c.id,
           case when p_org is not null then c.org_id else null::uuid end,
           case when p_org is not null then o.name else 'Hiring team'::text end,
           c.candidate_id, pr.full_name, c.application_id, j.title,
           c.subject, c.last_message_at, lm.preview, coalesce(uc.unread_count, 0)
      from scoped_conversations c
      join public.organizations o on o.id = c.org_id
      join public.profiles pr on pr.id = c.candidate_id
      left join public.applications a on a.id = c.application_id
      left join public.jobs j on j.id = a.job_id
      left join last_messages lm on lm.conversation_id = c.id
      left join unread_counts uc on uc.conversation_id = c.id
     order by c.last_message_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- 18. Admin verification flags: batch document/owner/attempt facts. The result
--     remains admin-only and warning definitions match organization_verification_signals.
-- ---------------------------------------------------------------------------

create or replace function public.admin_organization_flags(p_status public.org_verification_status default null)
returns table (org_id uuid, free_email boolean, email_matches_website boolean,
               warning_count int, attempt_count int)
language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    with owner_data as (
      select distinct on (m.org_id)
             m.org_id, lower(u.email) as owner_email
        from public.organization_members m
        join auth.users u on u.id = m.user_id
       where m.role = 'owner' and m.status = 'active'
       order by m.org_id
    ),
    document_data as (
      select d.org_id, array_agg(distinct d.kind order by d.kind) as kinds
        from public.organization_documents d
       group by d.org_id
    ),
    attempt_data as (
      select s.org_id, count(*)::int as attempts
        from public.verification_submissions s
       group by s.org_id
    ),
    signals as (
      select o.id as org_id,
             public.email_domain(od.owner_email) as email_domain,
             public.url_host(o.website_url) as website_host,
             coalesce(('domain_proof' = any(coalesce(dd.kinds, '{}'::text[]))), false) as has_domain_proof,
             o.business_id_type,
             o.registered_address_line1,
             exists (
               select 1 from public.free_email_domains f
                where f.domain = public.email_domain(od.owner_email)
             ) as free_email
        from public.organizations o
        left join owner_data od on od.org_id = o.id
        left join document_data dd on dd.org_id = o.id
       where p_status is null or o.verification_status = p_status
    )
    select s.org_id,
           s.free_email,
           public.domains_match(s.email_domain, s.website_host),
           (case when s.free_email then 1 else 0 end
            + case when s.website_host is not null and s.email_domain is not null
                        and not public.domains_match(s.email_domain, s.website_host)
                        and not s.free_email then 1 else 0 end
            + case when s.website_host is null then 1 else 0 end
            + case when s.business_id_type is null then 1 else 0 end
            + case when coalesce(btrim(s.registered_address_line1), '') = '' then 1 else 0 end
            + case when not s.has_domain_proof
                        and (s.free_email or not public.domains_match(s.email_domain, s.website_host))
                   then 1 else 0 end)::int,
           coalesce(ad.attempts, 0)
      from signals s
      left join attempt_data ad on ad.org_id = s.org_id;
end $$;
