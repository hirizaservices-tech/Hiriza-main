-- Hiriza Company Side, Phase 6 (part 2 of 2): job moderation and lifecycle.
--
-- Decisions recorded with the product owner (2026-11-22):
--  * Every new vacancy is approved by a Hiriza administrator before it is public.
--  * A MATERIAL edit to a live vacancy (title, description, pay, location,
--    requirements and similar) sends it back to review and takes it offline.
--    Small edits (deadline, number of openings, hiring manager, whether the pay
--    range is shown) do not.
--  * A vacancy is live for 45 days from approval. A reminder goes out on day 35.
--    On day 45 it becomes 'expired'. The company may renew it for another 45
--    days without review, provided its content is unchanged since approval.
--
-- Lifecycle
--   draft ──submit──> pending_review ──approve──> published <──pause/resume──> paused
--     ^                  │   │                       │                          │
--     └──withdraw────────┘   └──reject──> rejected   └─────────45 days──────────┴──> expired ──renew──> published
--                                   │                material edit ──> pending_review
--                                   └──edit + resubmit──> pending_review
--   any state ──close──> closed   (final; duplicate to reuse)
--
-- Exposure: a vacancy is public only while it is 'published', its organization
-- is verified, and it is inside its 45 days. job_is_live() is the single test,
-- and every candidate-facing read uses it, so a late expiry sweep can never
-- leave an expired vacancy visible.

-- ---------------------------------------------------------------------------
-- Columns
-- ---------------------------------------------------------------------------
alter table public.jobs
  add column submitted_for_review_at timestamptz,
  add column reviewed_at             timestamptz,
  add column reviewed_by             uuid references auth.users (id) on delete set null,
  -- What the moderator told the company. Shown to the company, never to candidates.
  add column review_note             text check (review_note is null or char_length(review_note) <= 1000),
  add column approved_at             timestamptz,
  -- Fingerprint of the material content at the moment of approval.
  add column approved_content_hash   text,
  add column expires_at              timestamptz,
  add column expiry_reminder_sent_at timestamptz,
  add column renewal_count           int not null default 0 check (renewal_count >= 0);

create index jobs_review_queue on public.jobs (submitted_for_review_at) where status = 'pending_review';
create index jobs_expiry on public.jobs (expires_at) where status in ('published', 'paused');

-- ---------------------------------------------------------------------------
-- Material content
-- ---------------------------------------------------------------------------

-- Everything a moderator approves. Changing any of these on a live vacancy sends
-- it back to review. Deliberately absent: openings, application_deadline,
-- hiring_manager_id, salary_is_public.
create or replace function public.job_content_hash(j public.jobs)
returns text language sql immutable set search_path = public as $$
  select md5(jsonb_build_array(
    j.title, j.description, j.responsibilities, j.requirements, j.benefits,
    j.category, j.employment_type, j.work_arrangement, j.experience_level,
    j.location_city, j.location_country, j.min_experience_years,
    j.salary_min, j.salary_max, j.salary_currency, j.salary_period,
    j.skills, j.education_level, j.education_details, j.working_hours,
    j.shift_type, j.travel_required, j.working_conditions, j.career_track_id
  )::text)
$$;

-- The one definition of "candidates may see and apply to this".
create or replace function public.job_is_live(j public.jobs)
returns boolean language sql stable set search_path = public as $$
  select j.status = 'published' and (j.expires_at is null or j.expires_at > now())
$$;

-- Vacancies published before this migration were never moderated, but they
-- were published by verified organizations under the old rules. They keep their
-- status and get an approval fingerprint and a 45-day window from now.
update public.jobs j set
  approved_at = coalesce(j.published_at, now()),
  approved_content_hash = public.job_content_hash(j),
  expires_at = now() + interval '45 days'
where j.status in ('published', 'paused');

-- ---------------------------------------------------------------------------
-- Status history
-- ---------------------------------------------------------------------------
create table public.job_status_history (
  id          bigint generated always as identity primary key,
  job_id      uuid not null references public.jobs (id) on delete cascade,
  from_status public.job_status,
  to_status   public.job_status not null,
  changed_by  uuid references auth.users (id) on delete set null,
  actor_side  text not null check (actor_side in ('company', 'admin', 'system')),
  note        text check (note is null or char_length(note) <= 1000),
  created_at  timestamptz not null default now()
);
create index job_status_history_job on public.job_status_history (job_id, created_at);
alter table public.job_status_history enable row level security;
create policy job_history_select_team on public.job_status_history for select
  using (exists (select 1 from public.jobs j where j.id = job_id and public.is_org_member(j.org_id)));
create policy job_history_select_admin on public.job_status_history for select
  using (public.is_admin());
grant select on public.job_status_history to authenticated;
revoke insert, update, delete on public.job_status_history from anon, authenticated;

-- Functions say who is acting by setting hiriza.job_actor for the transaction.
-- Anything else (no session at all) is the system.
create or replace function public.track_job_status()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_side text;
begin
  if tg_op = 'UPDATE' and new.status is not distinct from old.status then
    return new;
  end if;
  v_side := coalesce(nullif(current_setting('hiriza.job_actor', true), ''),
                     case when auth.uid() is null then 'system' else 'company' end);
  insert into public.job_status_history (job_id, from_status, to_status, changed_by, actor_side, note)
  values (new.id, case when tg_op = 'UPDATE' then old.status end, new.status,
          auth.uid(), v_side, nullif(current_setting('hiriza.job_note', true), ''));
  return new;
end $$;
create trigger jobs_track_status after insert or update of status on public.jobs
  for each row execute function public.track_job_status();

-- Seed the history with where every existing vacancy stands today.
insert into public.job_status_history (job_id, from_status, to_status, actor_side, note, created_at)
select id, null, status, 'system', 'Recorded when moderation was introduced.', now() from public.jobs;

create or replace function public.set_job_actor(p_side text, p_note text default null)
returns void language plpgsql set search_path = public as $$
begin
  perform set_config('hiriza.job_actor', p_side, true);
  perform set_config('hiriza.job_note', coalesce(p_note, ''), true);
end $$;

-- ---------------------------------------------------------------------------
-- Notification helpers
-- ---------------------------------------------------------------------------
create or replace function public.notify_job_team(p_job public.jobs, p_kind public.notification_kind,
                                                  p_title text, p_body text)
returns void language plpgsql security definer set search_path = public as $$
declare v_uid uuid;
begin
  for v_uid in select * from public.org_recipients(p_job.org_id, 'job.write') loop
    perform public.push_notification(v_uid, p_kind, p_title, p_body,
      '/company/jobs/' || p_job.id::text, 'jobs', p_job.id::text, p_job.org_id);
  end loop;
end $$;

create or replace function public.notify_admins(p_kind public.notification_kind, p_title text,
                                                p_body text, p_link text, p_entity_type text, p_entity_id text)
returns void language plpgsql security definer set search_path = public as $$
declare v_uid uuid;
begin
  for v_uid in select r.user_id from public.user_roles r join public.profiles p on p.id = r.user_id
                where r.role = 'admin' and p.account_status = 'active' loop
    perform public.push_notification(v_uid, p_kind, p_title, p_body, p_link, p_entity_type, p_entity_id, null);
  end loop;
end $$;

-- ---------------------------------------------------------------------------
-- Material edits send a live vacancy back to review (replaces the no-op from 0015)
-- ---------------------------------------------------------------------------
create or replace function public.job_after_edit(p_old public.jobs, p_new public.jobs)
returns void language plpgsql security definer set search_path = public as $$
begin
  if p_old.status in ('published', 'paused', 'expired')
     and public.job_content_hash(p_new) is distinct from public.job_content_hash(p_old) then
    perform public.set_job_actor('company', 'A material change sent the vacancy back to review.');
    update public.jobs
       set status = 'pending_review', submitted_for_review_at = now(), review_note = null
     where id = p_new.id;
    perform public.notify_admins('job_submitted', 'Edited vacancy to review: ' || p_new.title,
      'A live vacancy was changed and needs review again.', '/admin/jobs', 'jobs', p_new.id::text);
    perform public.org_audit(p_new.org_id, 'job.resubmitted_after_edit', 'jobs', p_new.id::text,
      jsonb_build_object('previous_status', p_old.status));
  end if;
end $$;

-- Screening questions are approved content too. They can only change while no
-- one has applied (migration 0009), but on a live vacancy that still needs review.
create or replace function public.screening_after_change()
returns trigger language plpgsql security definer set search_path = public as $$
declare j public.jobs;
begin
  select * into j from public.jobs where id = coalesce(new.job_id, old.job_id);
  if j.status in ('published', 'paused') then
    perform public.set_job_actor('company', 'Screening questions changed.');
    update public.jobs set status = 'pending_review', submitted_for_review_at = now(), review_note = null
     where id = j.id;
  end if;
  return null;
end $$;
create trigger screening_after_change after insert or update or delete on public.job_screening_questions
  for each row execute function public.screening_after_change();

-- ---------------------------------------------------------------------------
-- Company actions
-- ---------------------------------------------------------------------------

-- Submit a draft (or a rejected vacancy, after fixing it) for review.
create or replace function public.company_submit_job(p_job uuid)
returns void language plpgsql security definer set search_path = public as $$
declare j public.jobs;
begin
  select * into j from public.jobs where id = p_job for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(j.org_id, 'job.publish');
  if not public.is_org_verified(j.org_id) then
    raise exception 'Your organization has to be verified before a vacancy can be submitted for review.'
      using errcode = 'GZ001';
  end if;
  if j.status = 'pending_review' then
    raise exception 'This vacancy is already waiting for review.' using errcode = 'GZ001';
  end if;
  if j.status not in ('draft', 'rejected') then
    raise exception 'Only a draft or a vacancy sent back by the moderator can be submitted.' using errcode = 'GZ001';
  end if;
  -- A complete advert, so the moderator is not reviewing half a form.
  if j.category is null then
    raise exception 'Choose a category before submitting.' using errcode = 'GZ001';
  end if;
  if j.work_arrangement <> 'remote' and coalesce(btrim(j.location_city), '') = '' then
    raise exception 'Add a city, or set the arrangement to remote.' using errcode = 'GZ001';
  end if;
  if j.application_deadline is not null and j.application_deadline < current_date then
    raise exception 'The application deadline has passed. Set a new one.' using errcode = 'GZ001';
  end if;

  perform public.set_job_actor('company', case when j.status = 'rejected' then 'Resubmitted after changes.' end);
  update public.jobs
     set status = 'pending_review', submitted_for_review_at = now(), review_note = null
   where id = p_job;

  perform public.notify_admins('job_submitted', 'Vacancy to review: ' || j.title,
    (select name from public.organizations where id = j.org_id) || ' submitted a vacancy.',
    '/admin/jobs', 'jobs', p_job::text);
  perform public.org_audit(j.org_id, 'job.submitted', 'jobs', p_job::text,
    jsonb_build_object('resubmission', j.status = 'rejected', 'risk_flags', j.risk_flags));
end $$;

-- Take a vacancy out of the review queue to keep editing it.
create or replace function public.company_withdraw_job(p_job uuid)
returns void language plpgsql security definer set search_path = public as $$
declare j public.jobs;
begin
  select * into j from public.jobs where id = p_job for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(j.org_id, 'job.write');
  if j.status <> 'pending_review' then
    raise exception 'This vacancy is not waiting for review.' using errcode = 'GZ001';
  end if;
  perform public.set_job_actor('company', 'Withdrawn from review.');
  update public.jobs set status = 'draft', submitted_for_review_at = null where id = p_job;
  perform public.org_audit(j.org_id, 'job.withdrawn_from_review', 'jobs', p_job::text, '{}'::jsonb);
end $$;

-- Pause, resume and close. Publishing is no longer possible from here: a vacancy
-- reaches 'published' only through admin approval or renewal.
create or replace function public.company_set_job_status(p_job uuid, p_status public.job_status)
returns void language plpgsql security definer set search_path = public as $$
declare j public.jobs;
begin
  select * into j from public.jobs where id = p_job for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(j.org_id, case when p_status = 'published' then 'job.publish' else 'job.write' end);

  if j.status = p_status then
    return;
  end if;
  if j.status = 'closed' then
    raise exception 'A closed vacancy cannot be reopened. Duplicate it instead.' using errcode = 'GZ001';
  end if;

  if p_status = 'paused' then
    if j.status <> 'published' then
      raise exception 'Only a live vacancy can be paused.' using errcode = 'GZ001';
    end if;
  elsif p_status = 'published' then
    -- Resume a paused vacancy. Anything else has to go through review or renewal.
    if j.status <> 'paused' then
      raise exception 'Submit this vacancy for review. A Hiriza moderator publishes it once approved.'
        using errcode = 'GZ001';
    end if;
    if not public.is_org_verified(j.org_id) then
      raise exception 'Your organization has to be verified before you can publish a vacancy.' using errcode = 'GZ001';
    end if;
    if j.expires_at is not null and j.expires_at <= now() then
      raise exception 'This vacancy has expired. Renew it instead.' using errcode = 'GZ001';
    end if;
    if j.approved_content_hash is distinct from public.job_content_hash(j) then
      raise exception 'This vacancy changed after it was approved, so it needs review again.' using errcode = 'GZ001';
    end if;
  elsif p_status = 'closed' then
    null;  -- always allowed
  else
    raise exception 'Use submit or withdraw to move a vacancy into or out of review.' using errcode = 'GZ001';
  end if;

  perform public.set_job_actor('company');
  update public.jobs set
    status    = p_status,
    closed_at = case when p_status = 'closed' then now() else closed_at end
  where id = p_job;

  if p_status = 'closed' then
    perform public.notify_job_team(j, 'job_closed', 'Vacancy closed: ' || j.title,
      'It no longer accepts applications. Applications already received stay in your pipeline.');
  end if;
  perform public.org_audit(j.org_id, 'job.status_changed', 'jobs', p_job::text,
                           jsonb_build_object('old', j.status, 'new', p_status));
end $$;

-- Renew for another 45 days without review, if nothing material changed.
create or replace function public.company_renew_job(p_job uuid)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_until timestamptz := now() + interval '45 days';
begin
  select * into j from public.jobs where id = p_job for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(j.org_id, 'job.publish');
  if not public.is_org_verified(j.org_id) then
    raise exception 'Your organization has to be verified to renew a vacancy.' using errcode = 'GZ001';
  end if;
  if j.status = 'expired' then
    null;
  elsif j.status in ('published', 'paused') then
    -- Early renewal is offered from the reminder (day 35) onwards.
    if j.expires_at is null or j.expires_at > now() + interval '10 days' then
      raise exception 'A vacancy can be renewed in the last 10 days before it expires.' using errcode = 'GZ001';
    end if;
  else
    raise exception 'Only a live or expired vacancy can be renewed.' using errcode = 'GZ001';
  end if;
  if j.approved_content_hash is null
     or j.approved_content_hash is distinct from public.job_content_hash(j) then
    raise exception 'This vacancy changed after it was approved. Submit it for review instead.' using errcode = 'GZ001';
  end if;
  if j.application_deadline is not null and j.application_deadline < current_date then
    raise exception 'The application deadline has passed. Move it before renewing.' using errcode = 'GZ001';
  end if;

  perform public.set_job_actor('company', 'Renewed for 45 days.');
  update public.jobs set
    status = case when status = 'expired' then 'published' else status end,
    expires_at = v_until,
    expiry_reminder_sent_at = null,
    renewal_count = renewal_count + 1
  where id = p_job;
  perform public.org_audit(j.org_id, 'job.renewed', 'jobs', p_job::text,
    jsonb_build_object('expires_at', v_until, 'renewal', j.renewal_count + 1));
  return v_until;
end $$;

-- Migration 0009's duplicate missed every field added since. Copies all content,
-- none of the review or lifecycle state.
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
    working_conditions
  ) values (
    j.org_id, left(j.title || ' (copy)', 160), j.description, j.responsibilities, j.requirements,
    j.benefits, j.career_track_id, j.employment_type, j.work_arrangement, j.experience_level,
    j.location_city, j.location_country, j.min_experience_years, j.salary_min, j.salary_max,
    j.salary_currency, j.salary_period, j.salary_is_public, j.openings, j.skills,
    null, j.hiring_manager_id, auth.uid(), 'draft',
    j.category, j.education_level, j.education_details, j.working_hours, j.shift_type,
    j.travel_required, j.working_conditions
  ) returning id into v_new;

  insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required, knockout_expected)
  select v_new, q.position, q.prompt, q.kind, q.options, q.is_required, q.knockout_expected
    from public.job_screening_questions q where q.job_id = p_job;

  perform public.org_audit(j.org_id, 'job.duplicated', 'jobs', v_new::text, jsonb_build_object('from', p_job));
  return v_new;
end $$;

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
           -- The moderator is "Hiriza", not a named person.
           case when h.actor_side = 'admin' then 'Hiriza moderator'
                else (select p.full_name from public.profiles p where p.id = h.changed_by) end,
           h.note, h.created_at
      from public.job_status_history h
     where h.job_id = p_job
     order by h.created_at, h.id;
end $$;

-- "My Jobs", with the moderation and expiry state. Return type changes, so drop first.
drop function public.company_list_jobs(uuid, public.job_status);
create function public.company_list_jobs(p_org uuid, p_status public.job_status default null)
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
    select j.id, j.title, j.status, j.employment_type, j.work_arrangement, j.experience_level,
           j.location_city, j.location_country, ct.name, j.category, j.openings, j.published_at,
           j.application_deadline, j.created_at, hm.full_name,
           (select count(*)::int from public.job_views v where v.job_id = j.id),
           (select count(*)::int from public.applications a where a.job_id = j.id),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'shortlisted'),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'interview'),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'hired'),
           (select count(*)::int from public.applications a where a.job_id = j.id and a.status = 'submitted'),
           j.submitted_for_review_at, j.review_note, j.approved_at, j.expires_at,
           case when j.expires_at is null then null
                else greatest(0, ceil(extract(epoch from (j.expires_at - now())) / 86400))::int end,
           j.renewal_count, jsonb_array_length(j.risk_flags),
           (j.approved_content_hash = public.job_content_hash(j)
             and (j.status = 'expired'
                  or (j.status in ('published','paused') and j.expires_at <= now() + interval '10 days'))),
           (j.approved_content_hash is not null and j.approved_content_hash <> public.job_content_hash(j))
      from public.jobs j
      left join public.career_tracks ct on ct.id = j.career_track_id
      left join public.profiles hm on hm.id = j.hiring_manager_id
     where j.org_id = p_org
       and (p_status is null or j.status = p_status)
     order by case j.status when 'pending_review' then 0 when 'rejected' then 1 when 'published' then 2
                            when 'draft' then 3 when 'paused' then 4 when 'expired' then 5 else 6 end,
              j.created_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- Administrator moderation
-- ---------------------------------------------------------------------------
create or replace function public.admin_list_jobs_for_review(p_status public.job_status default 'pending_review')
returns table (
  job_id uuid, title text, status public.job_status, org_id uuid, org_name text,
  org_verification public.org_verification_status, category text, location_city text,
  employment_type public.employment_type, submitted_for_review_at timestamptz,
  risk_flags jsonb, previously_approved boolean, review_note text
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select j.id, j.title, j.status, o.id, o.name, o.verification_status, j.category,
           j.location_city, j.employment_type, j.submitted_for_review_at, j.risk_flags,
           j.approved_at is not null, j.review_note
      from public.jobs j join public.organizations o on o.id = j.org_id
     where p_status is null or j.status = p_status
     order by jsonb_array_length(j.risk_flags) desc, j.submitted_for_review_at nulls last;
end $$;

create or replace function public.admin_get_job_for_review(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
      'job', to_jsonb(j) - 'approved_content_hash',
      'fraud_screen', public.job_fraud_screen(j),
      'changed_since_approval', j.approved_content_hash is not null
                                and j.approved_content_hash <> public.job_content_hash(j),
      'organization', jsonb_build_object('id', o.id, 'name', o.name, 'website_url', o.website_url,
                                         'verification_status', o.verification_status),
      'screening_questions', coalesce((select jsonb_agg(to_jsonb(q) order by q.position)
                                         from public.job_screening_questions q where q.job_id = j.id), '[]'::jsonb),
      'history', coalesce((select jsonb_agg(jsonb_build_object('from', h.from_status, 'to', h.to_status,
                             'actor_side', h.actor_side, 'note', h.note, 'created_at', h.created_at)
                             order by h.created_at, h.id)
                             from public.job_status_history h where h.job_id = j.id), '[]'::jsonb))
      from public.jobs j join public.organizations o on o.id = j.org_id
     where j.id = p_job);
end $$;

create or replace function public.admin_review_job(p_job uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_until timestamptz := now() + interval '45 days';
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select * into j from public.jobs where id = p_job for update;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  if j.status <> 'pending_review' then
    raise exception 'This vacancy is not waiting for review.' using errcode = 'GZ001';
  end if;

  if p_approve then
    if not public.is_org_verified(j.org_id) then
      raise exception 'The organization is no longer verified, so the vacancy cannot go live.' using errcode = 'GZ001';
    end if;
    if j.application_deadline is not null and j.application_deadline < current_date then
      raise exception 'The application deadline has passed. Reject it so the company can fix it.' using errcode = 'GZ001';
    end if;
    perform public.set_job_actor('admin', nullif(btrim(p_note), ''));
    update public.jobs set
      status = 'published',
      published_at = coalesce(published_at, now()),
      approved_at = now(),
      approved_content_hash = public.job_content_hash(j),
      expires_at = v_until,
      expiry_reminder_sent_at = null,
      reviewed_at = now(), reviewed_by = auth.uid(),
      review_note = left(nullif(btrim(p_note), ''), 1000)
    where id = p_job;
    perform public.notify_job_team(j, 'job_approved', 'Vacancy approved: ' || j.title,
      'It is live for candidates until ' || to_char(v_until, 'DD Mon YYYY') || '.');
  else
    if coalesce(btrim(p_note), '') = '' then
      raise exception 'Give a reason so the company knows what to change.' using errcode = 'GZ001';
    end if;
    perform public.set_job_actor('admin', btrim(p_note));
    update public.jobs set
      status = 'rejected', reviewed_at = now(), reviewed_by = auth.uid(),
      review_note = left(btrim(p_note), 1000)
    where id = p_job;
    perform public.notify_job_team(j, 'job_rejected', 'Vacancy needs changes: ' || j.title, left(btrim(p_note), 900));
  end if;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), case when p_approve then 'job.approved' else 'job.rejected' end, 'jobs', p_job::text,
          jsonb_build_object('org_id', j.org_id, 'note', p_note, 'risk_flags', j.risk_flags));
end $$;

-- ---------------------------------------------------------------------------
-- The 45-day clock
-- ---------------------------------------------------------------------------

-- Run hourly by pg_cron (scheduled below if the extension is enabled) or by any
-- scheduler with the service role. Safe to run as often as you like: each step
-- only touches rows that have not been handled yet.
create or replace function public.process_job_lifecycle()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_reminded int := 0;
  v_expired int := 0;
begin
  perform public.set_job_actor('system', 'Reached the 45-day limit.');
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

  return jsonb_build_object('expired', v_expired, 'reminded', v_reminded, 'ran_at', now());
end $$;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('hiriza-job-lifecycle', '7 * * * *', 'select public.process_job_lifecycle()');
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- Candidate-facing reads, unchanged from migration 0009 except that "live"
-- now also means "inside its 45 days".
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
  with base as (
    select j.*, o.name as o_name, o.logo_path as o_logo, o.industry as o_industry, ct.name as ct_name
      from public.jobs j
      join public.organizations o on o.id = j.org_id
      left join public.career_tracks ct on ct.id = j.career_track_id
     where j.status = 'published'
       -- Not past its 45-day expiry, even if the hourly sweep has not run yet.
       and (j.expires_at is null or j.expires_at > now())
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

  return v_app;
end $$;

drop policy jobs_select_published on public.jobs;
create policy jobs_select_published on public.jobs for select
  using (status = 'published' and (expires_at is null or expires_at > now())
         and public.is_org_verified(org_id));
drop policy screening_select_public on public.job_screening_questions;
create policy screening_select_public on public.job_screening_questions for select
  using (exists (select 1 from public.jobs j
                  where j.id = job_id and public.job_is_live(j) and public.is_org_verified(j.org_id)));

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.job_content_hash(public.jobs), public.track_job_status(), public.set_job_actor(text, text),
  public.notify_job_team(public.jobs, public.notification_kind, text, text),
  public.notify_admins(public.notification_kind, text, text, text, text, text),
  public.screening_after_change(), public.process_job_lifecycle(),
  public.company_submit_job(uuid), public.company_withdraw_job(uuid), public.company_renew_job(uuid),
  public.company_job_history(uuid), public.company_list_jobs(uuid, public.job_status),
  public.admin_list_jobs_for_review(public.job_status), public.admin_get_job_for_review(uuid),
  public.admin_review_job(uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function
  public.company_submit_job(uuid), public.company_withdraw_job(uuid), public.company_renew_job(uuid),
  public.company_job_history(uuid), public.company_list_jobs(uuid, public.job_status),
  public.admin_list_jobs_for_review(public.job_status), public.admin_get_job_for_review(uuid),
  public.admin_review_job(uuid, boolean, text)
  to authenticated;
-- job_is_live is used inside RLS policies, which run as the caller.
grant execute on function public.job_is_live(public.jobs) to anon, authenticated;
