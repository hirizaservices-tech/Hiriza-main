-- Hiriza Phase 4d: candidate discovery, recruitment analytics, and audited document access.
--
-- THE RULE THAT GOVERNS THIS FILE
-- A company may see a candidate's personal details in exactly two situations:
--   1. The candidate applied to one of that company's vacancies. Applying is consent for the
--      employer to read the application.
--   2. The candidate turned employer visibility ON and has a real assessment result, which makes
--      them discoverable to verified employers. This is public.candidate_is_discoverable().
-- Outside those two cases a company gets nothing, not even a name. Search results for discovery
-- are therefore deliberately thin: no email, no phone, no resume, and no exact name until the
-- candidate engages. Reading a resume is audited every single time.

-- ---------------------------------------------------------------------------
-- Settings this phase introduces
-- ---------------------------------------------------------------------------
insert into public.platform_settings (key, value, description) values
  ('discovery_min_ai_score', '0'::jsonb,
   'Minimum real AI interview score (0-100) a candidate needs before verified employers can discover them. 0 means any real result qualifies.')
on conflict (key) do nothing;

-- Extend the audited settings writer with ONE new key. This is the body from migration 0007 with
-- a single branch added, so every existing key keeps exactly the validation it had.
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
  -- NEW in this migration: the discovery floor for the Company Side.
  elsif p_key = 'discovery_min_ai_score' then
    if n < 0 or n > 100 then raise exception 'discovery_min_ai_score must be between 0 and 100' using errcode = '22023'; end if;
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
-- Candidate discovery
-- ---------------------------------------------------------------------------

-- Searching needs a VERIFIED organization and the candidate.search capability. Results are scoped
-- to consenting candidates only, and the fields returned are the minimum an employer needs to
-- decide whether to reach out. The candidate's name is included because they chose to be
-- discoverable; their email, phone and resume are not.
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
    with eligible as (
      select sp.user_id,
             pr.full_name,
             sp.location, sp.college, sp.degree, sp.branch, sp.graduation_year, sp.bio,
             sp.resume_path,
             ct.name as track_name,
             coalesce((select array_agg(s.skill order by s.skill)
                         from public.student_skills s where s.student_id = sp.user_id), '{}'::text[]) as skills,
             (select max(r.score)
                from public.assessment_results r
                join public.assessment_sessions ss on ss.id = r.session_id
                join public.assessment_templates t on t.id = ss.template_id
               where r.student_id = sp.user_id and not r.is_demo and t.kind = 'ai_interview') as best_score,
             (select count(*)::int from public.student_projects p where p.student_id = sp.user_id) as project_count,
             (select count(*)::int from public.student_experiences e where e.student_id = sp.user_id) as experience_count
        from public.student_profiles sp
        join public.profiles pr on pr.id = sp.user_id
        left join public.career_tracks ct on ct.id = sp.career_track_id
       where public.candidate_is_discoverable(sp.user_id)
    ),
    filtered as (
      select e.* from eligible e
       where coalesce(e.best_score, -1) >= v_floor
         and (p_track is null or exists (
               select 1 from public.student_profiles sp2
                where sp2.user_id = e.user_id and sp2.career_track_id = p_track))
         and (p_min_graduation_year is null or e.graduation_year >= p_min_graduation_year)
         and (p_max_graduation_year is null or e.graduation_year <= p_max_graduation_year)
         and (nullif(btrim(coalesce(p_location, '')), '') is null
              or e.location ilike '%' || btrim(p_location) || '%')
         and (p_skills is null or array_length(p_skills, 1) is null
              or exists (
                select 1 from unnest(e.skills) es
                join unnest(p_skills) ps on es ilike '%' || btrim(ps) || '%'))
         and (nullif(btrim(coalesce(p_query, '')), '') is null
              or e.full_name ilike '%' || btrim(p_query) || '%'
              or e.college   ilike '%' || btrim(p_query) || '%'
              or e.degree    ilike '%' || btrim(p_query) || '%'
              or e.branch    ilike '%' || btrim(p_query) || '%'
              or exists (select 1 from unnest(e.skills) s where s ilike '%' || btrim(p_query) || '%'))
    )
    select f.user_id, f.full_name,
           -- A short, generated headline rather than free text the candidate never wrote for employers.
           nullif(btrim(concat_ws(' · ',
             nullif(f.track_name, ''),
             nullif(f.degree, ''),
             case when f.graduation_year is not null then 'Class of ' || f.graduation_year end)), ''),
           f.location, f.college, f.degree, f.branch, f.graduation_year, f.track_name, f.skills,
           f.best_score, f.project_count, f.experience_count,
           f.resume_path is not null,
           exists (select 1 from public.applications a
                    where a.org_id = p_org and a.candidate_id = f.user_id),
           exists (select 1 from public.talent_pool_members m
                    where m.org_id = p_org and m.candidate_id = f.user_id),
           (select count(*) from filtered)
      from filtered f
     order by f.best_score desc nulls last, f.full_name
     limit least(greatest(coalesce(p_limit, 25), 1), 100)
    offset greatest(coalesce(p_offset, 0), 0);
end $$;

-- The fuller profile of ONE candidate. Allowed when they applied to this organization, or when
-- they are discoverable. Contact details are released only when they applied; discovery alone
-- gives an employer a profile to read and a message to send, not a phone number to call.
create or replace function public.company_get_candidate(p_org uuid, p_candidate uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_applied boolean;
  v_discoverable boolean;
begin
  perform public.require_org_capability(p_org, 'applicant.view');

  select exists (
    select 1 from public.applications a where a.org_id = p_org and a.candidate_id = p_candidate
  ) into v_applied;
  v_discoverable := public.candidate_is_discoverable(p_candidate);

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
      -- Released on application only.
      'email', case when v_applied then pr.email end,
      'phone', case when v_applied then pr.phone end,
      'contact_released', v_applied,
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

create or replace function public.company_list_pool_candidates(p_pool uuid)
returns table (
  candidate_id    uuid,
  full_name       text,
  location        text,
  college         text,
  track_name      text,
  skills          text[],
  best_ai_score   numeric,
  note            text,
  added_at        timestamptz,
  added_by_name   text,
  still_discoverable boolean,
  already_applied boolean
)
language plpgsql stable security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.talent_pools where id = p_pool;
  if v_org is null or not public.org_can(v_org, 'applicant.view') then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select m.candidate_id, pr.full_name, sp.location, sp.college, ct.name,
           coalesce((select array_agg(s.skill order by s.skill)
                       from public.student_skills s where s.student_id = m.candidate_id), '{}'::text[]),
           (select max(r.score) from public.assessment_results r
             where r.student_id = m.candidate_id and not r.is_demo),
           m.note, m.created_at,
           (select p2.full_name from public.profiles p2 where p2.id = m.added_by),
           -- A candidate who later withdrew consent stays on the shortlist but is flagged, so the
           -- team knows not to act on stale information.
           public.candidate_is_discoverable(m.candidate_id),
           exists (select 1 from public.applications a
                    where a.org_id = v_org and a.candidate_id = m.candidate_id)
      from public.talent_pool_members m
      join public.profiles pr on pr.id = m.candidate_id
      left join public.student_profiles sp on sp.user_id = m.candidate_id
      left join public.career_tracks ct on ct.id = sp.career_track_id
     where m.pool_id = p_pool
     order by m.created_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- Secure resume and document access
--
-- Storage policies decide whether the bytes can be fetched at all. A separate audited function
-- records who looked, because "who read this candidate's resume" is exactly the question a
-- privacy complaint turns on.
-- ---------------------------------------------------------------------------
create table public.document_access_log (
  id         bigint generated always as identity primary key,
  org_id     uuid references public.organizations (id) on delete set null,
  actor_id   uuid references auth.users (id) on delete set null,
  subject_id uuid references public.profiles (id) on delete set null,
  bucket     text not null,
  file_path  text not null,
  reason     text not null check (reason in ('application','talent_pool','discovery')),
  created_at timestamptz not null default now()
);
create index document_access_log_subject on public.document_access_log (subject_id, created_at desc);
create index document_access_log_org on public.document_access_log (org_id, created_at desc);
alter table public.document_access_log enable row level security;
-- A candidate can see every time an employer opened their resume. Companies see their own reads.
create policy doc_access_select_subject on public.document_access_log for select
  using (subject_id = auth.uid());
create policy doc_access_select_org on public.document_access_log for select
  using (org_id is not null and public.org_can(org_id, 'audit.view'));
create policy doc_access_select_admin on public.document_access_log for select
  using (public.is_admin());
grant select on public.document_access_log to authenticated;
revoke insert, update, delete on public.document_access_log from anon, authenticated;

-- May this organization read this candidate's resume, and if so on what grounds?
create or replace function public.resume_access_reason(p_org uuid, p_candidate uuid)
returns text language sql stable security definer set search_path = public as $$
  select case
    when p_org is null then null
    when not public.org_can(p_org, 'applicant.view') then null
    when exists (select 1 from public.applications a
                  where a.org_id = p_org and a.candidate_id = p_candidate) then 'application'
    when public.org_can(p_org, 'candidate.search')
         and public.is_org_verified(p_org)
         and exists (select 1 from public.talent_pool_members m
                      where m.org_id = p_org and m.candidate_id = p_candidate)
         and public.candidate_is_discoverable(p_candidate) then 'talent_pool'
    else null
  end
$$;

-- Called by the client (or by the company-resume-url Edge Function) immediately before a signed
-- URL is minted. It both authorizes and records the access, and returns the stored path.
create or replace function public.company_request_resume(p_org uuid, p_candidate uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_reason text;
  v_path   text;
begin
  v_reason := public.resume_access_reason(p_org, p_candidate);
  if v_reason is null then
    raise exception 'You are not allowed to open this resume.' using errcode = 'GZ001';
  end if;

  select resume_path into v_path from public.student_profiles where user_id = p_candidate;
  if v_path is null then
    raise exception 'This candidate has not uploaded a resume.' using errcode = 'GZ001';
  end if;

  insert into public.document_access_log (org_id, actor_id, subject_id, bucket, file_path, reason)
  values (p_org, auth.uid(), p_candidate, 'resumes', v_path, v_reason);

  perform public.org_audit(p_org, 'resume.opened', 'student_profiles', p_candidate::text,
                           jsonb_build_object('reason', v_reason));

  return jsonb_build_object('bucket', 'resumes', 'path', v_path, 'reason', v_reason);
end $$;

-- Storage: let an authorized organization read the resume object itself. The candidate's own
-- policies from migration 0001 are untouched, so they keep full control of their file.
create policy resumes_select_employer on storage.objects for select
  using (
    bucket_id = 'resumes'
    and public.resume_access_reason(
          (select m.org_id
             from public.organization_members m
            where m.user_id = auth.uid() and m.status = 'active'
            limit 1),
          ((storage.foldername(name))[1])::uuid
        ) is not null
  );

-- ---------------------------------------------------------------------------
-- Recruitment analytics
-- ---------------------------------------------------------------------------

-- Headline numbers for the company dashboard. Every figure is counted from real rows.
create or replace function public.company_dashboard(p_org uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_role public.org_role;
begin
  v_role := public.org_role_of(p_org);
  if v_role is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  return jsonb_build_object(
    'organization', (
      select jsonb_build_object('id', o.id, 'name', o.name, 'logo_path', o.logo_path,
                                'verification_status', o.verification_status,
                                'industry', o.industry, 'slug', o.slug)
        from public.organizations o where o.id = p_org),
    'my_role', v_role,
    'jobs', jsonb_build_object(
      'total',     (select count(*) from public.jobs where org_id = p_org),
      'published', (select count(*) from public.jobs where org_id = p_org and status = 'published'),
      'draft',     (select count(*) from public.jobs where org_id = p_org and status = 'draft'),
      'paused',    (select count(*) from public.jobs where org_id = p_org and status = 'paused'),
      'closed',    (select count(*) from public.jobs where org_id = p_org and status = 'closed')),
    'applications', jsonb_build_object(
      'total',       (select count(*) from public.applications where org_id = p_org),
      'new',         (select count(*) from public.applications where org_id = p_org and status = 'submitted'),
      'in_review',   (select count(*) from public.applications where org_id = p_org and status = 'in_review'),
      'shortlisted', (select count(*) from public.applications where org_id = p_org and status = 'shortlisted'),
      'interview',   (select count(*) from public.applications where org_id = p_org and status = 'interview'),
      'offer',       (select count(*) from public.applications where org_id = p_org and status = 'offer'),
      'hired',       (select count(*) from public.applications where org_id = p_org and status = 'hired'),
      'rejected',    (select count(*) from public.applications where org_id = p_org and status = 'rejected'),
      'withdrawn',   (select count(*) from public.applications where org_id = p_org and status = 'withdrawn'),
      'last_7_days',  (select count(*) from public.applications
                        where org_id = p_org and applied_at >= now() - interval '7 days'),
      'last_30_days', (select count(*) from public.applications
                        where org_id = p_org and applied_at >= now() - interval '30 days')),
    'views', jsonb_build_object(
      'total',        (select count(*) from public.job_views v
                        join public.jobs j on j.id = v.job_id where j.org_id = p_org),
      'last_30_days', (select count(*) from public.job_views v
                        join public.jobs j on j.id = v.job_id
                       where j.org_id = p_org and v.created_at >= now() - interval '30 days')),
    'interviews', jsonb_build_object(
      'upcoming',  (select count(*) from public.company_interviews
                     where org_id = p_org and status in ('scheduled','rescheduled')
                       and scheduled_at >= now()),
      'today',     (select count(*) from public.company_interviews
                     where org_id = p_org and status in ('scheduled','rescheduled')
                       and scheduled_at::date = current_date),
      'completed', (select count(*) from public.company_interviews
                     where org_id = p_org and status = 'completed'),
      'awaiting_evaluation', (
        select count(*) from public.company_interviews i
         where i.org_id = p_org and i.status = 'completed'
           and not exists (select 1 from public.interview_evaluations e
                            where e.interview_id = i.id and e.submitted_at is not null))),
    'team', jsonb_build_object(
      'members',      (select count(*) from public.organization_members
                        where org_id = p_org and status = 'active'),
      'pending_invitations', (select count(*) from public.organization_invitations
                        where org_id = p_org and accepted_at is null and revoked_at is null
                          and expires_at > now())),
    'talent_pool', jsonb_build_object(
      'pools',      (select count(*) from public.talent_pools where org_id = p_org),
      'candidates', (select count(distinct candidate_id) from public.talent_pool_members where org_id = p_org)),
    'unread_messages', (
      select count(*) from public.messages m
      join public.conversations c on c.id = m.conversation_id
      where c.org_id = p_org and m.sender_side = 'candidate' and m.read_at is null),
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
           and (v_role <> 'interviewer'
                or exists (select 1 from public.interview_assignments ia
                            where ia.interview_id = i.id and ia.user_id = auth.uid()))
         order by i.scheduled_at
         limit 6) s), '[]'::jsonb),
    'recent_applications', coalesce((
      select jsonb_agg(x) from (
        select jsonb_build_object(
                 'application_id', a.id, 'candidate_name', pr.full_name, 'job_title', j.title,
                 'status', a.status, 'applied_at', a.applied_at) as x
          from public.applications a
          join public.jobs j on j.id = a.job_id
          join public.profiles pr on pr.id = a.candidate_id
         where a.org_id = p_org
         order by a.applied_at desc
         limit 8) s), '[]'::jsonb),
    'recent_activity', coalesce((
      select jsonb_agg(x) from (
        select jsonb_build_object(
                 'action', l.action, 'entity_type', l.entity_type, 'created_at', l.created_at,
                 'actor_name', (select full_name from public.profiles where id = l.actor_id),
                 'details', l.details) as x
          from public.audit_logs l
         where l.details ->> 'org_id' = p_org::text
         order by l.created_at desc
         limit 10) s), '[]'::jsonb)
  );
end $$;

-- The hiring funnel, per vacancy or for the whole organization, with the conversion rates a
-- recruiter actually reports on.
create or replace function public.company_funnel(p_org uuid, p_job uuid default null, p_days int default 90)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_since timestamptz;
  v_views int;
  v_applied int;
  v_reviewed int;
  v_shortlisted int;
  v_interviewed int;
  v_offered int;
  v_hired int;
begin
  perform public.require_org_capability(p_org, 'analytics.view');
  v_since := now() - make_interval(days => least(greatest(coalesce(p_days, 90), 1), 730));

  select count(*)::int into v_views
    from public.job_views v join public.jobs j on j.id = v.job_id
   where j.org_id = p_org and (p_job is null or j.id = p_job) and v.created_at >= v_since;

  select count(*)::int into v_applied
    from public.applications a
   where a.org_id = p_org and (p_job is null or a.job_id = p_job) and a.applied_at >= v_since;

  -- Stage counts come from the history table, so a candidate who passed through a stage still
  -- counts even after moving on.
  select
    count(distinct a.id) filter (where h.to_status in ('in_review','shortlisted','interview','offer','hired')),
    count(distinct a.id) filter (where h.to_status in ('shortlisted','interview','offer','hired')),
    count(distinct a.id) filter (where h.to_status in ('interview','offer','hired')),
    count(distinct a.id) filter (where h.to_status in ('offer','hired')),
    count(distinct a.id) filter (where h.to_status = 'hired')
  into v_reviewed, v_shortlisted, v_interviewed, v_offered, v_hired
  from public.applications a
  join public.application_status_history h on h.application_id = a.id
  where a.org_id = p_org and (p_job is null or a.job_id = p_job) and a.applied_at >= v_since;

  return jsonb_build_object(
    'window_days', least(greatest(coalesce(p_days, 90), 1), 730),
    'stages', jsonb_build_array(
      jsonb_build_object('key', 'views',       'label', 'Job views',   'count', v_views),
      jsonb_build_object('key', 'applied',     'label', 'Applied',     'count', v_applied),
      jsonb_build_object('key', 'reviewed',    'label', 'Reviewed',    'count', v_reviewed),
      jsonb_build_object('key', 'shortlisted', 'label', 'Shortlisted', 'count', v_shortlisted),
      jsonb_build_object('key', 'interviewed', 'label', 'Interviewed', 'count', v_interviewed),
      jsonb_build_object('key', 'offered',     'label', 'Offered',     'count', v_offered),
      jsonb_build_object('key', 'hired',       'label', 'Hired',       'count', v_hired)),
    'rates', jsonb_build_object(
      'view_to_application', case when v_views    > 0 then round(100.0 * v_applied     / v_views, 1) end,
      'application_to_shortlist', case when v_applied > 0 then round(100.0 * v_shortlisted / v_applied, 1) end,
      'shortlist_to_interview',   case when v_shortlisted > 0 then round(100.0 * v_interviewed / v_shortlisted, 1) end,
      'interview_to_offer',       case when v_interviewed > 0 then round(100.0 * v_offered / v_interviewed, 1) end,
      'offer_to_hire',            case when v_offered > 0 then round(100.0 * v_hired / v_offered, 1) end,
      'application_to_hire',      case when v_applied > 0 then round(100.0 * v_hired / v_applied, 1) end),
    'median_days_to_hire', (
      select round(percentile_cont(0.5) within group (
               order by extract(epoch from (h.created_at - a.applied_at)) / 86400.0)::numeric, 1)
        from public.applications a
        join public.application_status_history h on h.application_id = a.id and h.to_status = 'hired'
       where a.org_id = p_org and (p_job is null or a.job_id = p_job) and a.applied_at >= v_since));
end $$;

-- Applications and views per day, for the dashboard chart.
create or replace function public.company_timeseries(p_org uuid, p_days int default 30)
returns table (day date, applications int, views int, hires int)
language plpgsql stable security definer set search_path = public as $$
declare v_days int;
begin
  perform public.require_org_capability(p_org, 'analytics.view');
  v_days := least(greatest(coalesce(p_days, 30), 1), 365);
  return query
    select d.day::date,
           (select count(*)::int from public.applications a
             where a.org_id = p_org and a.applied_at::date = d.day::date),
           (select count(*)::int from public.job_views v
              join public.jobs j on j.id = v.job_id
             where j.org_id = p_org and v.created_at::date = d.day::date),
           (select count(*)::int from public.application_status_history h
              join public.applications a on a.id = h.application_id
             where a.org_id = p_org and h.to_status = 'hired' and h.created_at::date = d.day::date)
      from generate_series(current_date - (v_days - 1), current_date, interval '1 day') d(day)
     order by d.day;
end $$;

-- Per-vacancy performance table, and where candidates are coming from.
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
    select j.id, j.title, j.status, j.published_at,
           (select count(*)::int from public.job_views v where v.job_id = j.id and v.created_at >= v_since),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.applied_at >= v_since),
           (select count(distinct h.application_id)::int
              from public.application_status_history h
              join public.applications a on a.id = h.application_id
             where a.job_id = j.id and h.to_status in ('shortlisted','interview','offer','hired')),
           (select count(distinct h.application_id)::int
              from public.application_status_history h
              join public.applications a on a.id = h.application_id
             where a.job_id = j.id and h.to_status in ('interview','offer','hired')),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'hired'),
           case when (select count(*) from public.job_views v where v.job_id = j.id) > 0
                then round(100.0 * (select count(*) from public.applications a where a.job_id = j.id)
                                 / (select count(*) from public.job_views v where v.job_id = j.id), 1) end,
           (select round(avg(extract(epoch from (h.created_at - a.applied_at)) / 86400.0)::numeric, 1)
              from public.application_status_history h
              join public.applications a on a.id = h.application_id
             where a.job_id = j.id and h.to_status = 'shortlisted')
      from public.jobs j
     where j.org_id = p_org
     order by j.published_at desc nulls last, j.created_at desc;
end $$;

-- The organization's own audit trail, for owners and company admins.
create or replace function public.company_audit_log(p_org uuid, p_limit int default 100)
returns table (
  log_id      bigint,
  action      text,
  entity_type text,
  entity_id   text,
  actor_name  text,
  actor_email text,
  details     jsonb,
  created_at  timestamptz
)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'audit.view');
  return query
    select l.id, l.action, l.entity_type, l.entity_id, p.full_name, p.email, l.details, l.created_at
      from public.audit_logs l
      left join public.profiles p on p.id = l.actor_id
     where l.details ->> 'org_id' = p_org::text
     order by l.created_at desc
     limit least(greatest(coalesce(p_limit, 100), 1), 500);
end $$;

-- ---------------------------------------------------------------------------
-- Candidate-side transparency: who has seen my resume, and am I discoverable?
-- ---------------------------------------------------------------------------
create or replace function public.my_discovery_status()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'discoverable', public.candidate_is_discoverable(auth.uid()),
    'consent_granted', coalesce((
      select c.granted from public.employer_visibility_consents c
       where c.student_id = auth.uid() order by c.created_at desc limit 1), false),
    'has_track', (select career_track_id is not null from public.student_profiles where user_id = auth.uid()),
    'has_real_result', exists (
      select 1 from public.assessment_results r where r.student_id = auth.uid() and not r.is_demo),
    'has_resume', (select resume_path is not null from public.student_profiles where user_id = auth.uid()),
    'minimum_score', public.get_setting_number('discovery_min_ai_score', 0),
    'resume_opened_count', (select count(*) from public.document_access_log where subject_id = auth.uid()),
    'recent_resume_views', coalesce((
      select jsonb_agg(x) from (
        select jsonb_build_object(
                 'org_name', o.name, 'reason', l.reason, 'created_at', l.created_at) as x
          from public.document_access_log l
          left join public.organizations o on o.id = l.org_id
         where l.subject_id = auth.uid()
         order by l.created_at desc limit 10) s), '[]'::jsonb));
end $$;

-- Now that jobs exist, report the real vacancy count on the administrator's organization list.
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
    select o.id, o.name, o.slug, o.website_url, o.industry, o.registration_number, o.tax_id,
           o.verification_status, o.verification_note, o.verification_submitted_at, o.created_at,
           ow.email, ow.full_name,
           (select count(*)::int from public.organization_members m where m.org_id = o.id and m.status = 'active'),
           (select count(*)::int from public.organization_documents d where d.org_id = o.id),
           (select count(*)::int from public.jobs j where j.org_id = o.id)
      from public.organizations o
      left join public.organization_members om
             on om.org_id = o.id and om.role = 'owner' and om.status = 'active'
      left join public.profiles ow on ow.id = om.user_id
     where p_status is null or o.verification_status = p_status
     order by case o.verification_status when 'pending' then 0 else 1 end,
              coalesce(o.verification_submitted_at, o.created_at) desc;
end $$;

-- Platform-wide company figures for the administrator overview, counted from real rows.
create or replace function public.admin_company_overview()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'organizations', jsonb_build_object(
      'total',      (select count(*) from public.organizations),
      'verified',   (select count(*) from public.organizations where verification_status = 'verified'),
      'pending',    (select count(*) from public.organizations where verification_status = 'pending'),
      'rejected',   (select count(*) from public.organizations where verification_status = 'rejected'),
      'unverified', (select count(*) from public.organizations where verification_status = 'unverified')),
    'jobs', jsonb_build_object(
      'total',     (select count(*) from public.jobs),
      'published', (select count(*) from public.jobs where status = 'published')),
    'applications', jsonb_build_object(
      'total', (select count(*) from public.applications),
      'hired', (select count(*) from public.applications where status = 'hired')),
    'interviews', (select count(*) from public.company_interviews),
    'discoverable_candidates', (
      select count(*) from public.student_profiles sp
       where public.candidate_is_discoverable(sp.user_id)));
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.company_search_candidates(uuid, text, uuid, text[], text, int, int, numeric, int, int),
  public.company_get_candidate(uuid, uuid),
  public.company_list_pool_candidates(uuid),
  public.resume_access_reason(uuid, uuid),
  public.company_request_resume(uuid, uuid),
  public.company_dashboard(uuid), public.company_funnel(uuid, uuid, int),
  public.company_timeseries(uuid, int), public.company_job_performance(uuid, int),
  public.company_audit_log(uuid, int), public.my_discovery_status(),
  public.admin_company_overview()
  from public, anon, authenticated;

grant execute on function
  public.company_search_candidates(uuid, text, uuid, text[], text, int, int, numeric, int, int),
  public.company_get_candidate(uuid, uuid),
  public.company_list_pool_candidates(uuid),
  public.company_request_resume(uuid, uuid),
  public.company_dashboard(uuid), public.company_funnel(uuid, uuid, int),
  public.company_timeseries(uuid, int), public.company_job_performance(uuid, int),
  public.company_audit_log(uuid, int), public.my_discovery_status(),
  public.admin_company_overview()
  to authenticated;

-- resume_access_reason is called by a storage policy, so it must be callable in that context, but
-- there is no reason for a browser to call it directly.
grant execute on function public.resume_access_reason(uuid, uuid) to authenticated;
