-- Hiriza Phase 4c: interviews, talent pools, messaging and notifications.
--
-- Two kinds of interview already exist on the platform, and they stay separate:
--   * AI interviews (migrations 0003/0006) are a Hiriza assessment, scored by a model.
--   * company_interviews, added here, are a real meeting an employer schedules for one
--     application, optionally run by a member of their own team with the 'interviewer' role.
--
-- NOTIFICATIONS ARE NEVER WRITTEN BY A CLIENT. Each one comes from a trigger on the row that
-- actually changed, so a notification can only exist if the event behind it really happened.

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------
create type public.interview_status as enum (
  'scheduled', 'rescheduled', 'completed', 'cancelled', 'no_show'
);

create type public.interview_mode as enum ('video', 'phone', 'on_site');

create type public.interview_recommendation as enum ('strong_yes', 'yes', 'neutral', 'no', 'strong_no');

create type public.notification_kind as enum (
  'application_received',
  'application_status_changed',
  'interview_scheduled',
  'interview_rescheduled',
  'interview_cancelled',
  'message_received',
  'organization_verified',
  'organization_rejected',
  'team_invitation',
  'evaluation_submitted'
);

-- ---------------------------------------------------------------------------
-- Interviews
-- ---------------------------------------------------------------------------
create table public.company_interviews (
  id             uuid primary key default gen_random_uuid(),
  application_id uuid not null references public.applications (id) on delete cascade,
  org_id         uuid not null references public.organizations (id) on delete cascade,
  -- Which hiring round this is, for example "Technical round 1".
  round_name     text not null default 'Interview' check (char_length(btrim(round_name)) between 1 and 120),
  round_number   int not null default 1 check (round_number between 1 and 20),
  mode           public.interview_mode not null default 'video',
  status         public.interview_status not null default 'scheduled',
  scheduled_at   timestamptz not null,
  duration_minutes int not null default 45 check (duration_minutes between 10 and 480),
  timezone       text check (timezone is null or char_length(timezone) <= 60),
  meeting_url    text check (meeting_url is null or (meeting_url ~* '^https?://' and char_length(meeting_url) <= 500)),
  location       text check (location is null or char_length(location) <= 300),
  -- Shown to the candidate.
  instructions   text check (instructions is null or char_length(instructions) <= 2000),
  -- Team-only.
  internal_note  text check (internal_note is null or char_length(internal_note) <= 2000),
  cancel_reason  text check (cancel_reason is null or char_length(cancel_reason) <= 1000),
  created_by     uuid references auth.users (id),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create trigger company_interviews_updated_at before update on public.company_interviews
  for each row execute function public.set_updated_at();
create index company_interviews_org  on public.company_interviews (org_id, scheduled_at);
create index company_interviews_app  on public.company_interviews (application_id, round_number);
create index company_interviews_time on public.company_interviews (scheduled_at)
  where status in ('scheduled', 'rescheduled');

-- org_id always follows the application it belongs to.
create or replace function public.company_interviews_sync_org()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  select org_id into new.org_id from public.applications where id = new.application_id;
  if new.org_id is null then
    raise exception 'That application no longer exists.' using errcode = 'GZ001';
  end if;
  return new;
end $$;
create trigger company_interviews_set_org before insert or update of application_id on public.company_interviews
  for each row execute function public.company_interviews_sync_org();

-- Who is running the interview. More than one person can be assigned to the same round.
create table public.interview_assignments (
  id           uuid primary key default gen_random_uuid(),
  interview_id uuid not null references public.company_interviews (id) on delete cascade,
  user_id      uuid not null references public.profiles (id) on delete cascade,
  is_lead      boolean not null default false,
  created_at   timestamptz not null default now(),
  unique (interview_id, user_id)
);
create index interview_assignments_user on public.interview_assignments (user_id);

-- One evaluation per interviewer per interview. An interviewer writes their own and, unless their
-- role allows reading everyone's, cannot see anybody else's.
create table public.interview_evaluations (
  id             uuid primary key default gen_random_uuid(),
  interview_id   uuid not null references public.company_interviews (id) on delete cascade,
  org_id         uuid not null references public.organizations (id) on delete cascade,
  evaluator_id   uuid not null references public.profiles (id) on delete cascade,
  overall_score  int check (overall_score is null or overall_score between 1 and 10),
  recommendation public.interview_recommendation,
  -- Per-skill marks, for example {"problem_solving": 8, "communication": 7}.
  dimension_scores jsonb not null default '{}'::jsonb,
  strengths      text check (strengths is null or char_length(strengths) <= 4000),
  concerns       text check (concerns is null or char_length(concerns) <= 4000),
  notes          text check (notes is null or char_length(notes) <= 8000),
  submitted_at   timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  unique (interview_id, evaluator_id)
);
create trigger interview_evaluations_updated_at before update on public.interview_evaluations
  for each row execute function public.set_updated_at();
create index interview_evaluations_interview on public.interview_evaluations (interview_id);

-- ---------------------------------------------------------------------------
-- Talent pool
-- ---------------------------------------------------------------------------
create table public.talent_pools (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references public.organizations (id) on delete cascade,
  name        text not null check (char_length(btrim(name)) between 1 and 120),
  description text check (description is null or char_length(description) <= 1000),
  colour      text check (colour is null or colour ~ '^#[0-9a-fA-F]{6}$'),
  created_by  uuid references auth.users (id),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
-- Shortlist names are unique per organization, ignoring case.
create unique index talent_pools_name_unique on public.talent_pools (org_id, lower(name));
create trigger talent_pools_updated_at before update on public.talent_pools
  for each row execute function public.set_updated_at();

create table public.talent_pool_members (
  id          uuid primary key default gen_random_uuid(),
  pool_id     uuid not null references public.talent_pools (id) on delete cascade,
  org_id      uuid not null references public.organizations (id) on delete cascade,
  candidate_id uuid not null references public.profiles (id) on delete cascade,
  note        text check (note is null or char_length(note) <= 2000),
  added_by    uuid references auth.users (id),
  created_at  timestamptz not null default now(),
  unique (pool_id, candidate_id)
);
create index talent_pool_members_org  on public.talent_pool_members (org_id, created_at desc);
create index talent_pool_members_cand on public.talent_pool_members (candidate_id);

create or replace function public.talent_pool_members_sync_org()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  select org_id into new.org_id from public.talent_pools where id = new.pool_id;
  if new.org_id is null then
    raise exception 'That shortlist no longer exists.' using errcode = 'GZ001';
  end if;
  return new;
end $$;
create trigger talent_pool_members_set_org before insert or update of pool_id on public.talent_pool_members
  for each row execute function public.talent_pool_members_sync_org();

-- ---------------------------------------------------------------------------
-- Messaging between an employer and a candidate
-- ---------------------------------------------------------------------------
create table public.conversations (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null references public.organizations (id) on delete cascade,
  candidate_id   uuid not null references public.profiles (id) on delete cascade,
  -- A conversation is usually about one application, but can exist without one (sourced candidate).
  application_id uuid references public.applications (id) on delete set null,
  subject        text check (subject is null or char_length(subject) <= 200),
  last_message_at timestamptz not null default now(),
  created_by     uuid references auth.users (id),
  created_at     timestamptz not null default now(),
  unique (org_id, candidate_id, application_id)
);
create index conversations_org  on public.conversations (org_id, last_message_at desc);
create index conversations_cand on public.conversations (candidate_id, last_message_at desc);

create table public.messages (
  id              uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations (id) on delete cascade,
  sender_id       uuid not null references public.profiles (id) on delete cascade,
  -- Which side wrote it, so the thread renders correctly even if someone leaves the team.
  sender_side     text not null check (sender_side in ('company','candidate')),
  body            text not null check (char_length(btrim(body)) between 1 and 8000),
  read_at         timestamptz,
  created_at      timestamptz not null default now()
);
create index messages_conversation on public.messages (conversation_id, created_at);

-- ---------------------------------------------------------------------------
-- Notifications
-- ---------------------------------------------------------------------------
create table public.notifications (
  id          bigint generated always as identity primary key,
  user_id     uuid not null references public.profiles (id) on delete cascade,
  kind        public.notification_kind not null,
  title       text not null check (char_length(title) <= 200),
  body        text check (body is null or char_length(body) <= 1000),
  -- Where the app should send the person when they open it.
  link        text check (link is null or char_length(link) <= 300),
  entity_type text,
  entity_id   text,
  org_id      uuid references public.organizations (id) on delete cascade,
  read_at     timestamptz,
  created_at  timestamptz not null default now()
);
create index notifications_user on public.notifications (user_id, read_at nulls first, created_at desc);

-- Internal. Called only by the triggers below, never by a client.
create or replace function public.push_notification(
  p_user uuid, p_kind public.notification_kind, p_title text, p_body text,
  p_link text, p_entity_type text, p_entity_id text, p_org uuid
) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_user is null then return; end if;
  insert into public.notifications (user_id, kind, title, body, link, entity_type, entity_id, org_id)
  values (p_user, p_kind, left(p_title, 200), left(p_body, 1000), left(p_link, 300), p_entity_type, p_entity_id, p_org);
end $$;

-- Everyone on the employing team who should hear about an application event.
create or replace function public.org_recipients(p_org uuid, p_capability text)
returns setof uuid language sql stable security definer set search_path = public as $$
  select m.user_id
    from public.organization_members m
   where m.org_id = p_org
     and m.status = 'active'
     and public.org_role_can(m.role, p_capability)
$$;

-- A new application notifies the employing team.
create or replace function public.notify_application_created()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_title text;
  v_name  text;
  v_uid   uuid;
begin
  select j.title into v_title from public.jobs j where j.id = new.job_id;
  select coalesce(full_name, 'A candidate') into v_name from public.profiles where id = new.candidate_id;
  for v_uid in select * from public.org_recipients(new.org_id, 'applicant.view') loop
    perform public.push_notification(
      v_uid, 'application_received',
      'New application: ' || coalesce(v_title, 'a vacancy'),
      v_name || ' applied.',
      '/company/applicants/' || new.id::text,
      'applications', new.id::text, new.org_id);
  end loop;
  return new;
end $$;
create trigger applications_notify_created after insert on public.applications
  for each row execute function public.notify_application_created();

-- A stage change notifies the candidate, in their own words, with no internal detail.
create or replace function public.notify_application_status()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_title text;
  v_org   text;
  v_body  text;
begin
  if new.status = old.status then return new; end if;
  select j.title into v_title from public.jobs j where j.id = new.job_id;
  select o.name into v_org from public.organizations o where o.id = new.org_id;

  -- The candidate withdrew it themselves; they do not need telling.
  if new.status = 'withdrawn' then return new; end if;

  v_body := case new.status
    when 'in_review'   then 'Your application is being reviewed.'
    when 'shortlisted' then 'You have been shortlisted.'
    when 'interview'   then 'You have reached the interview stage.'
    when 'offer'       then 'You have received an offer.'
    when 'hired'       then 'You have been hired. Congratulations.'
    when 'rejected'    then 'This application was not taken forward.'
    else 'Your application status changed.'
  end;
  if new.candidate_message is not null and new.candidate_message is distinct from old.candidate_message then
    v_body := v_body || ' ' || new.candidate_message;
  end if;

  perform public.push_notification(
    new.candidate_id, 'application_status_changed',
    coalesce(v_org, 'An employer') || ': ' || coalesce(v_title, 'your application'),
    v_body,
    '/student/applications',
    'applications', new.id::text, new.org_id);
  return new;
end $$;
create trigger applications_notify_status after update of status on public.applications
  for each row execute function public.notify_application_status();

-- Scheduling, rescheduling or cancelling an interview notifies the candidate and the interviewers.
create or replace function public.notify_interview()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_cand uuid;
  v_job  text;
  v_org  text;
  v_kind public.notification_kind;
  v_body text;
  v_uid  uuid;
begin
  select a.candidate_id, j.title, o.name into v_cand, v_job, v_org
    from public.applications a
    join public.jobs j on j.id = a.job_id
    join public.organizations o on o.id = a.org_id
   where a.id = new.application_id;

  if tg_op = 'INSERT' then
    v_kind := 'interview_scheduled';
    v_body := new.round_name || ' on ' || to_char(new.scheduled_at, 'DD Mon YYYY at HH24:MI') || ' UTC.';
  elsif new.status = 'cancelled' and old.status <> 'cancelled' then
    v_kind := 'interview_cancelled';
    v_body := new.round_name || ' was cancelled.';
  elsif new.scheduled_at is distinct from old.scheduled_at then
    v_kind := 'interview_rescheduled';
    v_body := new.round_name || ' moved to ' || to_char(new.scheduled_at, 'DD Mon YYYY at HH24:MI') || ' UTC.';
  else
    return new;
  end if;

  perform public.push_notification(
    v_cand, v_kind,
    coalesce(v_org, 'An employer') || ': ' || coalesce(v_job, 'interview'),
    v_body, '/student/interviews', 'company_interviews', new.id::text, new.org_id);

  for v_uid in select user_id from public.interview_assignments where interview_id = new.id loop
    perform public.push_notification(
      v_uid, v_kind, 'Interview: ' || coalesce(v_job, 'a vacancy'), v_body,
      '/company/interviews', 'company_interviews', new.id::text, new.org_id);
  end loop;
  return new;
end $$;
create trigger company_interviews_notify after insert or update on public.company_interviews
  for each row execute function public.notify_interview();

create or replace function public.notify_interview_assigned()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_job text;
  v_when timestamptz;
  v_org uuid;
begin
  select j.title, i.scheduled_at, i.org_id into v_job, v_when, v_org
    from public.company_interviews i
    join public.applications a on a.id = i.application_id
    join public.jobs j on j.id = a.job_id
   where i.id = new.interview_id;
  perform public.push_notification(
    new.user_id, 'interview_scheduled',
    'You are interviewing for ' || coalesce(v_job, 'a vacancy'),
    to_char(v_when, 'DD Mon YYYY at HH24:MI') || ' UTC.',
    '/company/interviews', 'company_interviews', new.interview_id::text, v_org);
  return new;
end $$;
create trigger interview_assignments_notify after insert on public.interview_assignments
  for each row execute function public.notify_interview_assigned();

create or replace function public.notify_message()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  c public.conversations;
  v_sender text;
  v_uid uuid;
begin
  select * into c from public.conversations where id = new.conversation_id;
  select coalesce(full_name, 'Someone') into v_sender from public.profiles where id = new.sender_id;
  update public.conversations set last_message_at = new.created_at where id = c.id;

  if new.sender_side = 'company' then
    perform public.push_notification(
      c.candidate_id, 'message_received',
      'Message from ' || (select name from public.organizations where id = c.org_id),
      left(new.body, 160), '/student/messages', 'conversations', c.id::text, c.org_id);
  else
    for v_uid in select * from public.org_recipients(c.org_id, 'message.send') loop
      perform public.push_notification(
        v_uid, 'message_received', 'Message from ' || v_sender,
        left(new.body, 160), '/company/messages', 'conversations', c.id::text, c.org_id);
    end loop;
  end if;
  return new;
end $$;
create trigger messages_notify after insert on public.messages
  for each row execute function public.notify_message();

-- The verification decision reaches the whole team, because it changes what they can do.
create or replace function public.notify_organization_reviewed()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_uid uuid;
begin
  if new.verification_status = old.verification_status then return new; end if;
  if new.verification_status not in ('verified','rejected') then return new; end if;

  for v_uid in select user_id from public.organization_members
                where org_id = new.id and status = 'active' loop
    if new.verification_status = 'verified' then
      perform public.push_notification(
        v_uid, 'organization_verified', new.name || ' is verified',
        'You can now publish vacancies and search candidates.',
        '/company', 'organizations', new.id::text, new.id);
    else
      perform public.push_notification(
        v_uid, 'organization_rejected', 'Verification needs attention',
        coalesce(new.verification_note, 'Your verification request was not approved.'),
        '/company/profile', 'organizations', new.id::text, new.id);
    end if;
  end loop;
  return new;
end $$;
create trigger organizations_notify_reviewed after update of verification_status on public.organizations
  for each row execute function public.notify_organization_reviewed();

create or replace function public.notify_evaluation_submitted()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_job text;
  v_uid uuid;
  v_who text;
begin
  if new.submitted_at is null or old.submitted_at is not null then return new; end if;
  select j.title into v_job
    from public.company_interviews i
    join public.applications a on a.id = i.application_id
    join public.jobs j on j.id = a.job_id
   where i.id = new.interview_id;
  select coalesce(full_name, 'An interviewer') into v_who from public.profiles where id = new.evaluator_id;

  for v_uid in select * from public.org_recipients(new.org_id, 'evaluation.read.all') loop
    if v_uid <> new.evaluator_id then
      perform public.push_notification(
        v_uid, 'evaluation_submitted', 'Evaluation ready: ' || coalesce(v_job, 'a vacancy'),
        v_who || ' submitted an interview evaluation.',
        '/company/interviews', 'interview_evaluations', new.id::text, new.org_id);
    end if;
  end loop;
  return new;
end $$;
create trigger interview_evaluations_notify after update of submitted_at on public.interview_evaluations
  for each row execute function public.notify_evaluation_submitted();

-- ---------------------------------------------------------------------------
-- Interview write functions
-- ---------------------------------------------------------------------------
create or replace function public.company_schedule_interview(
  p_app uuid,
  p_scheduled_at timestamptz,
  p_round_name text default 'Interview',
  p_mode public.interview_mode default 'video',
  p_duration int default 45,
  p_meeting_url text default null,
  p_location text default null,
  p_instructions text default null,
  p_interviewers uuid[] default null,
  p_timezone text default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  a public.applications;
  v_id uuid;
  v_round int;
  v_uid uuid;
begin
  select * into a from public.applications where id = p_app;
  if not found then
    raise exception 'That application does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(a.org_id, 'interview.manage');

  if p_scheduled_at is null or p_scheduled_at < now() - interval '1 hour' then
    raise exception 'Choose an interview time in the future.' using errcode = 'GZ001';
  end if;
  if a.status in ('rejected','withdrawn','hired') then
    raise exception 'This application is closed, so an interview cannot be scheduled.' using errcode = 'GZ001';
  end if;
  if p_mode = 'video' and coalesce(btrim(p_meeting_url), '') = '' then
    raise exception 'Add the meeting link for a video interview.' using errcode = 'GZ001';
  end if;
  if p_mode = 'on_site' and coalesce(btrim(p_location), '') = '' then
    raise exception 'Add the address for an on-site interview.' using errcode = 'GZ001';
  end if;

  select coalesce(max(round_number), 0) + 1 into v_round
    from public.company_interviews where application_id = p_app;

  insert into public.company_interviews (
    application_id, org_id, round_name, round_number, mode, scheduled_at,
    duration_minutes, timezone, meeting_url, location, instructions, created_by
  ) values (
    p_app, a.org_id, coalesce(nullif(btrim(p_round_name), ''), 'Interview'), v_round, p_mode,
    p_scheduled_at, coalesce(p_duration, 45), nullif(btrim(p_timezone), ''),
    nullif(btrim(p_meeting_url), ''), nullif(btrim(p_location), ''),
    nullif(btrim(p_instructions), ''), auth.uid()
  ) returning id into v_id;

  if p_interviewers is not null then
    foreach v_uid in array p_interviewers loop
      if not exists (
        select 1 from public.organization_members m
         where m.org_id = a.org_id and m.user_id = v_uid and m.status = 'active'
      ) then
        raise exception 'Assign interviewers from your own team.' using errcode = 'GZ001';
      end if;
      insert into public.interview_assignments (interview_id, user_id, is_lead)
      values (v_id, v_uid, v_uid = p_interviewers[1])
      on conflict do nothing;
    end loop;
  end if;

  -- Reaching the interview stage is implied by scheduling one.
  if public.application_transition_allowed(a.status, 'interview', 'company') then
    perform public.company_set_application_status(p_app, 'interview', 'Interview scheduled.', null);
  end if;

  perform public.org_audit(a.org_id, 'interview.scheduled', 'company_interviews', v_id::text,
                           jsonb_build_object('application_id', p_app, 'at', p_scheduled_at));
  return v_id;
end $$;

create or replace function public.company_reschedule_interview(
  p_interview uuid, p_scheduled_at timestamptz, p_note text default null
) returns void language plpgsql security definer set search_path = public as $$
declare i public.company_interviews;
begin
  select * into i from public.company_interviews where id = p_interview for update;
  if not found then
    raise exception 'That interview does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(i.org_id, 'interview.manage');
  if i.status in ('completed','cancelled') then
    raise exception 'This interview is already finished.' using errcode = 'GZ001';
  end if;
  if p_scheduled_at is null or p_scheduled_at < now() then
    raise exception 'Choose a new time in the future.' using errcode = 'GZ001';
  end if;

  update public.company_interviews
     set scheduled_at = p_scheduled_at, status = 'rescheduled',
         internal_note = coalesce(nullif(btrim(p_note), ''), internal_note)
   where id = p_interview;
  perform public.org_audit(i.org_id, 'interview.rescheduled', 'company_interviews', p_interview::text,
                           jsonb_build_object('old', i.scheduled_at, 'new', p_scheduled_at));
end $$;

create or replace function public.company_set_interview_status(
  p_interview uuid, p_status public.interview_status, p_reason text default null
) returns void language plpgsql security definer set search_path = public as $$
declare i public.company_interviews;
begin
  select * into i from public.company_interviews where id = p_interview for update;
  if not found then
    raise exception 'That interview does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(i.org_id, 'interview.manage');
  if p_status = 'cancelled' and coalesce(btrim(p_reason), '') = '' then
    raise exception 'Give a reason so the candidate is told why.' using errcode = 'GZ001';
  end if;

  update public.company_interviews
     set status = p_status,
         cancel_reason = case when p_status = 'cancelled' then left(btrim(p_reason), 1000) else cancel_reason end
   where id = p_interview;
  perform public.org_audit(i.org_id, 'interview.status_changed', 'company_interviews', p_interview::text,
                           jsonb_build_object('old', i.status, 'new', p_status));
end $$;

create or replace function public.company_assign_interviewer(p_interview uuid, p_user uuid, p_is_lead boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.company_interviews where id = p_interview;
  if v_org is null then
    raise exception 'That interview does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'interview.manage');
  if not exists (
    select 1 from public.organization_members m
     where m.org_id = v_org and m.user_id = p_user and m.status = 'active'
  ) then
    raise exception 'Assign interviewers from your own team.' using errcode = 'GZ001';
  end if;
  insert into public.interview_assignments (interview_id, user_id, is_lead)
  values (p_interview, p_user, coalesce(p_is_lead, false))
  on conflict (interview_id, user_id) do update set is_lead = excluded.is_lead;
  perform public.org_audit(v_org, 'interview.interviewer_assigned', 'interview_assignments', p_interview::text,
                           jsonb_build_object('user_id', p_user));
end $$;

create or replace function public.company_unassign_interviewer(p_interview uuid, p_user uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.company_interviews where id = p_interview;
  if v_org is null then return; end if;
  perform public.require_org_capability(v_org, 'interview.manage');
  delete from public.interview_assignments where interview_id = p_interview and user_id = p_user;
  perform public.org_audit(v_org, 'interview.interviewer_unassigned', 'interview_assignments', p_interview::text,
                           jsonb_build_object('user_id', p_user));
end $$;

-- An evaluation can be saved as a draft and then submitted. Only the person assigned to the
-- interview (or a senior role on the team) may write one, and only for their own row.
create or replace function public.company_save_evaluation(
  p_interview uuid,
  p_overall int default null,
  p_recommendation public.interview_recommendation default null,
  p_dimensions jsonb default '{}'::jsonb,
  p_strengths text default null,
  p_concerns text default null,
  p_notes text default null,
  p_submit boolean default false
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  i public.company_interviews;
  v_id uuid;
  v_assigned boolean;
begin
  select * into i from public.company_interviews where id = p_interview;
  if not found then
    raise exception 'That interview does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(i.org_id, 'interview.evaluate');

  select exists (
    select 1 from public.interview_assignments where interview_id = p_interview and user_id = auth.uid()
  ) into v_assigned;
  if not v_assigned and not public.org_can(i.org_id, 'interview.manage') then
    raise exception 'You are not assigned to this interview.' using errcode = 'GZ001';
  end if;
  if p_submit and p_recommendation is null then
    raise exception 'Choose a recommendation before submitting.' using errcode = 'GZ001';
  end if;
  if p_overall is not null and (p_overall < 1 or p_overall > 10) then
    raise exception 'Score from 1 to 10.' using errcode = 'GZ001';
  end if;
  if jsonb_typeof(coalesce(p_dimensions, '{}'::jsonb)) <> 'object' then
    raise exception 'Send the per-skill scores as an object.' using errcode = 'GZ001';
  end if;

  insert into public.interview_evaluations (
    interview_id, org_id, evaluator_id, overall_score, recommendation,
    dimension_scores, strengths, concerns, notes, submitted_at
  ) values (
    p_interview, i.org_id, auth.uid(), p_overall, p_recommendation,
    coalesce(p_dimensions, '{}'::jsonb), nullif(btrim(p_strengths), ''),
    nullif(btrim(p_concerns), ''), nullif(btrim(p_notes), ''),
    case when p_submit then now() end
  )
  on conflict (interview_id, evaluator_id) do update set
    overall_score    = excluded.overall_score,
    recommendation   = excluded.recommendation,
    dimension_scores = excluded.dimension_scores,
    strengths        = excluded.strengths,
    concerns         = excluded.concerns,
    notes            = excluded.notes,
    submitted_at     = case when p_submit then coalesce(public.interview_evaluations.submitted_at, now())
                            else public.interview_evaluations.submitted_at end
  returning id into v_id;

  if p_submit then
    perform public.org_audit(i.org_id, 'interview.evaluation_submitted', 'interview_evaluations', v_id::text,
                             jsonb_build_object('interview_id', p_interview));
  end if;
  return v_id;
end $$;

-- The team's interview schedule. An 'interviewer' sees only the rounds they are running; everyone
-- else with interview.manage sees the whole organization's calendar.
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
  average_score  numeric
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
             where e.interview_id = i.id and e.submitted_at is not null)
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

-- Evaluations for one interview. An interviewer gets only their own row back unless their role
-- allows reading everybody's.
create or replace function public.company_get_evaluations(p_interview uuid)
returns table (
  evaluation_id  uuid,
  evaluator_id   uuid,
  evaluator_name text,
  overall_score  int,
  recommendation public.interview_recommendation,
  dimension_scores jsonb,
  strengths      text,
  concerns       text,
  notes          text,
  submitted_at   timestamptz,
  is_mine        boolean
)
language plpgsql stable security definer set search_path = public as $$
declare
  v_org uuid;
  v_all boolean;
begin
  select org_id into v_org from public.company_interviews where id = p_interview;
  if v_org is null or public.org_role_of(v_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  v_all := public.org_can(v_org, 'evaluation.read.all');

  return query
    select e.id, e.evaluator_id, pr.full_name, e.overall_score, e.recommendation,
           e.dimension_scores, e.strengths, e.concerns, e.notes, e.submitted_at,
           e.evaluator_id = auth.uid()
      from public.interview_evaluations e
      join public.profiles pr on pr.id = e.evaluator_id
     where e.interview_id = p_interview
       and (v_all or e.evaluator_id = auth.uid())
     order by e.submitted_at nulls last, pr.full_name;
end $$;

-- The candidate's own interview schedule. Internal notes and evaluations are never included.
create or replace function public.my_interviews()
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
  cancel_reason text
)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select i.id, j.title, o.name, i.round_name, i.mode, i.status, i.scheduled_at,
           i.duration_minutes, i.timezone, i.meeting_url, i.location, i.instructions, i.cancel_reason
      from public.company_interviews i
      join public.applications a on a.id = i.application_id
      join public.jobs j on j.id = a.job_id
      join public.organizations o on o.id = i.org_id
     where a.candidate_id = auth.uid()
     order by i.scheduled_at desc;
end $$;

-- ---------------------------------------------------------------------------
-- Candidate consent gate
--
-- A candidate is discoverable by employers only when ALL of these hold:
--   1. Their latest employer-visibility consent row says granted = true.
--      (public.employer_visibility_consents is append-only, so the newest row is the choice.)
--   2. Their account is an active student account.
--   3. They have chosen a career track, so there is something to match against.
--   4. They have at least one real, non-simulated assessment result, which is what "verified"
--      means on this platform. Consent alone never makes someone visible.
--
-- Every place that reaches a candidate the organization has no application from goes through this
-- one function, so withdrawing consent takes effect everywhere at once.
-- ---------------------------------------------------------------------------
create or replace function public.candidate_is_discoverable(p_candidate uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1
      from public.profiles p
      join public.user_roles r on r.user_id = p.id
      join public.student_profiles sp on sp.user_id = p.id
     where p.id = p_candidate
       and r.role = 'student'
       and p.account_status = 'active'
       and sp.career_track_id is not null
       and coalesce((
             select c.granted
               from public.employer_visibility_consents c
              where c.student_id = p.id
              order by c.created_at desc
              limit 1), false)
       and exists (
             select 1 from public.assessment_results ar
              where ar.student_id = p.id and not ar.is_demo)
  )
$$;

-- ---------------------------------------------------------------------------
-- Talent pool functions
-- ---------------------------------------------------------------------------
create or replace function public.company_create_pool(p_org uuid, p_name text, p_description text default null, p_colour text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public.require_org_capability(p_org, 'pool.write');
  if coalesce(btrim(p_name), '') = '' then
    raise exception 'Name this shortlist.' using errcode = 'GZ001';
  end if;
  if exists (select 1 from public.talent_pools where org_id = p_org and lower(name) = lower(btrim(p_name))) then
    raise exception 'You already have a shortlist with that name.' using errcode = 'GZ001';
  end if;
  insert into public.talent_pools (org_id, name, description, colour, created_by)
  values (p_org, left(btrim(p_name), 120), nullif(btrim(p_description), ''), nullif(btrim(p_colour), ''), auth.uid())
  returning id into v_id;
  perform public.org_audit(p_org, 'pool.created', 'talent_pools', v_id::text, jsonb_build_object('name', btrim(p_name)));
  return v_id;
end $$;

create or replace function public.company_delete_pool(p_pool uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.talent_pools where id = p_pool;
  if v_org is null then return; end if;
  perform public.require_org_capability(v_org, 'pool.write');
  delete from public.talent_pools where id = p_pool;
  perform public.org_audit(v_org, 'pool.deleted', 'talent_pools', p_pool::text, '{}'::jsonb);
end $$;

-- Saving a candidate is only allowed for someone the organization is actually permitted to see:
-- either they applied to one of its vacancies, or they are discoverable by consent.
create or replace function public.company_add_to_pool(p_pool uuid, p_candidate uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_org uuid;
  v_allowed boolean;
begin
  select org_id into v_org from public.talent_pools where id = p_pool;
  if v_org is null then
    raise exception 'That shortlist does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'pool.write');

  select exists (
    select 1 from public.applications a where a.org_id = v_org and a.candidate_id = p_candidate
  ) or public.candidate_is_discoverable(p_candidate) into v_allowed;

  if not v_allowed then
    raise exception 'That candidate is not discoverable by your organization.' using errcode = 'GZ001';
  end if;

  insert into public.talent_pool_members (pool_id, org_id, candidate_id, note, added_by)
  values (p_pool, v_org, p_candidate, nullif(btrim(p_note), ''), auth.uid())
  on conflict (pool_id, candidate_id) do update set note = coalesce(excluded.note, public.talent_pool_members.note);

  perform public.org_audit(v_org, 'pool.candidate_added', 'talent_pool_members', p_candidate::text,
                           jsonb_build_object('pool_id', p_pool));
end $$;

create or replace function public.company_remove_from_pool(p_pool uuid, p_candidate uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.talent_pools where id = p_pool;
  if v_org is null then return; end if;
  perform public.require_org_capability(v_org, 'pool.write');
  delete from public.talent_pool_members where pool_id = p_pool and candidate_id = p_candidate;
  perform public.org_audit(v_org, 'pool.candidate_removed', 'talent_pool_members', p_candidate::text,
                           jsonb_build_object('pool_id', p_pool));
end $$;

create or replace function public.company_list_pools(p_org uuid)
returns table (pool_id uuid, name text, description text, colour text, member_count int, created_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if public.org_role_of(p_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select p.id, p.name, p.description, p.colour,
           (select count(*)::int from public.talent_pool_members m where m.pool_id = p.id),
           p.created_at
      from public.talent_pools p
     where p.org_id = p_org
     order by p.name;
end $$;

-- ---------------------------------------------------------------------------
-- Messaging functions
-- ---------------------------------------------------------------------------
create or replace function public.company_open_conversation(p_org uuid, p_candidate uuid, p_application uuid default null, p_subject text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_allowed boolean;
begin
  perform public.require_org_capability(p_org, 'message.send');

  select exists (
    select 1 from public.applications a where a.org_id = p_org and a.candidate_id = p_candidate
  ) or public.candidate_is_discoverable(p_candidate) into v_allowed;
  if not v_allowed then
    raise exception 'You can only message candidates who applied to you or who are discoverable.' using errcode = 'GZ001';
  end if;
  if p_application is not null and not exists (
    select 1 from public.applications a
     where a.id = p_application and a.org_id = p_org and a.candidate_id = p_candidate
  ) then
    raise exception 'That application does not match this candidate.' using errcode = 'GZ001';
  end if;

  select id into v_id from public.conversations
   where org_id = p_org and candidate_id = p_candidate and application_id is not distinct from p_application;
  if v_id is not null then return v_id; end if;

  insert into public.conversations (org_id, candidate_id, application_id, subject, created_by)
  values (p_org, p_candidate, p_application, nullif(btrim(p_subject), ''), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.send_message(p_conversation uuid, p_body text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.conversations;
  v_side text;
  v_id uuid;
begin
  select * into c from public.conversations where id = p_conversation;
  if not found then
    raise exception 'That conversation does not exist.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(p_body), '') = '' then
    raise exception 'Write a message first.' using errcode = 'GZ001';
  end if;

  if c.candidate_id = auth.uid() then
    v_side := 'candidate';
  elsif public.org_can(c.org_id, 'message.send') then
    v_side := 'company';
  else
    raise exception 'You cannot write in this conversation.' using errcode = 'GZ001';
  end if;

  insert into public.messages (conversation_id, sender_id, sender_side, body)
  values (p_conversation, auth.uid(), v_side, left(btrim(p_body), 8000))
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.list_conversations(p_org uuid default null)
returns table (
  conversation_id uuid,
  org_id          uuid,
  org_name        text,
  candidate_id    uuid,
  candidate_name  text,
  application_id  uuid,
  job_title       text,
  subject         text,
  last_message_at timestamptz,
  last_message    text,
  unread_count    int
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
    select c.id, c.org_id, o.name, c.candidate_id, pr.full_name, c.application_id, j.title,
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

create or replace function public.mark_conversation_read(p_conversation uuid)
returns void language plpgsql security definer set search_path = public as $$
declare
  c public.conversations;
  v_side text;
begin
  select * into c from public.conversations where id = p_conversation;
  if not found then return; end if;
  if c.candidate_id = auth.uid() then
    v_side := 'candidate';
  elsif public.org_can(c.org_id, 'message.send') then
    v_side := 'company';
  else
    raise exception 'not authorized' using errcode = '42501';
  end if;

  update public.messages set read_at = now()
   where conversation_id = p_conversation and read_at is null and sender_side <> v_side;
end $$;

-- ---------------------------------------------------------------------------
-- Notification functions
-- ---------------------------------------------------------------------------
create or replace function public.my_notifications(p_unread_only boolean default false, p_limit int default 50)
returns table (
  notification_id bigint,
  kind       public.notification_kind,
  title      text,
  body       text,
  link       text,
  org_name   text,
  read_at    timestamptz,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select n.id, n.kind, n.title, n.body, n.link,
           (select o.name from public.organizations o where o.id = n.org_id),
           n.read_at, n.created_at
      from public.notifications n
     where n.user_id = auth.uid()
       and (not coalesce(p_unread_only, false) or n.read_at is null)
     order by n.created_at desc
     limit least(greatest(coalesce(p_limit, 50), 1), 200);
end $$;

create or replace function public.mark_notifications_read(p_ids bigint[] default null)
returns int language plpgsql security definer set search_path = public as $$
declare v_count int;
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  update public.notifications set read_at = now()
   where user_id = auth.uid() and read_at is null
     and (p_ids is null or id = any (p_ids));
  get diagnostics v_count = row_count;
  return v_count;
end $$;

-- ---------------------------------------------------------------------------
-- Now that interviews exist, fill in the counts the earlier migration left at zero.
-- ---------------------------------------------------------------------------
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
           a.candidate_message,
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

-- ---------------------------------------------------------------------------
-- Policy helpers
--
-- A policy on company_interviews that queries interview_assignments, while a policy on
-- interview_assignments queries company_interviews, is mutually recursive and PostgreSQL rejects
-- it at query time. These two SECURITY DEFINER helpers read the tables directly, outside RLS, so
-- each policy can answer its question without re-entering the other table's policy.
-- ---------------------------------------------------------------------------
create or replace function public.interview_org(p_interview uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select i.org_id from public.company_interviews i where i.id = p_interview
$$;

create or replace function public.is_interview_assignee(p_interview uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.interview_assignments ia
     where ia.interview_id = p_interview and ia.user_id = auth.uid()
  )
$$;

-- The candidate an interview is about, read outside RLS for the same reason.
create or replace function public.interview_candidate(p_interview uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select a.candidate_id
    from public.company_interviews i
    join public.applications a on a.id = i.application_id
   where i.id = p_interview
$$;

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------
alter table public.company_interviews     enable row level security;
alter table public.interview_assignments  enable row level security;
alter table public.interview_evaluations  enable row level security;
alter table public.talent_pools           enable row level security;
alter table public.talent_pool_members    enable row level security;
alter table public.conversations          enable row level security;
alter table public.messages               enable row level security;
alter table public.notifications          enable row level security;

-- Interviews: the candidate sees their own; the team sees its own organization's; an interviewer
-- sees only the rounds they are assigned to.
create policy interviews_select_candidate on public.company_interviews for select
  using (exists (select 1 from public.applications a
                  where a.id = application_id and a.candidate_id = auth.uid()));
create policy interviews_select_team on public.company_interviews for select
  using (public.org_can(org_id, 'interview.manage'));
create policy interviews_select_assigned on public.company_interviews for select
  using (public.is_interview_assignee(id));

create policy assignments_select_own on public.interview_assignments for select
  using (user_id = auth.uid());
create policy assignments_select_team on public.interview_assignments for select
  using (public.org_can(public.interview_org(interview_id), 'interview.manage'));

-- Evaluations are never visible to the candidate. An interviewer reads only their own.
create policy evaluations_select_own on public.interview_evaluations for select
  using (evaluator_id = auth.uid());
create policy evaluations_select_authorized on public.interview_evaluations for select
  using (public.org_can(org_id, 'evaluation.read.all'));

create policy pools_select on public.talent_pools for select using (public.is_org_member(org_id));
create policy pool_members_select on public.talent_pool_members for select
  using (public.org_can(org_id, 'pool.write') or public.org_can(org_id, 'applicant.view'));

create policy conversations_select_candidate on public.conversations for select
  using (candidate_id = auth.uid());
create policy conversations_select_team on public.conversations for select
  using (public.org_can(org_id, 'message.send'));

create policy messages_select on public.messages for select
  using (exists (
    select 1 from public.conversations c
     where c.id = conversation_id
       and (c.candidate_id = auth.uid() or public.org_can(c.org_id, 'message.send'))));

-- A notification belongs to one person and nobody else, on either side of the platform.
create policy notifications_select_own on public.notifications for select using (user_id = auth.uid());

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
grant select on public.company_interviews, public.interview_assignments, public.interview_evaluations,
                public.talent_pools, public.talent_pool_members, public.conversations,
                public.messages, public.notifications to authenticated;
revoke insert, update, delete on public.company_interviews, public.interview_assignments,
  public.interview_evaluations, public.talent_pools, public.talent_pool_members,
  public.conversations, public.messages, public.notifications from anon, authenticated;

revoke execute on function
  public.company_interviews_sync_org(), public.talent_pool_members_sync_org(),
  public.candidate_is_discoverable(uuid),
  public.interview_org(uuid), public.is_interview_assignee(uuid), public.interview_candidate(uuid),
  public.push_notification(uuid, public.notification_kind, text, text, text, text, text, uuid),
  public.org_recipients(uuid, text),
  public.notify_application_created(), public.notify_application_status(), public.notify_interview(),
  public.notify_interview_assigned(), public.notify_message(), public.notify_organization_reviewed(),
  public.notify_evaluation_submitted(),
  public.company_schedule_interview(uuid, timestamptz, text, public.interview_mode, int, text, text, text, uuid[], text),
  public.company_reschedule_interview(uuid, timestamptz, text),
  public.company_set_interview_status(uuid, public.interview_status, text),
  public.company_assign_interviewer(uuid, uuid, boolean),
  public.company_unassign_interviewer(uuid, uuid),
  public.company_save_evaluation(uuid, int, public.interview_recommendation, jsonb, text, text, text, boolean),
  public.company_list_interviews(uuid, timestamptz, timestamptz, public.interview_status),
  public.company_get_evaluations(uuid), public.my_interviews(),
  public.company_create_pool(uuid, text, text, text), public.company_delete_pool(uuid),
  public.company_add_to_pool(uuid, uuid, text), public.company_remove_from_pool(uuid, uuid),
  public.company_list_pools(uuid),
  public.company_open_conversation(uuid, uuid, uuid, text), public.send_message(uuid, text),
  public.list_conversations(uuid), public.mark_conversation_read(uuid),
  public.my_notifications(boolean, int), public.mark_notifications_read(bigint[])
  from public, anon, authenticated;

grant execute on function
  public.candidate_is_discoverable(uuid),
  public.interview_org(uuid), public.is_interview_assignee(uuid),
  public.company_schedule_interview(uuid, timestamptz, text, public.interview_mode, int, text, text, text, uuid[], text),
  public.company_reschedule_interview(uuid, timestamptz, text),
  public.company_set_interview_status(uuid, public.interview_status, text),
  public.company_assign_interviewer(uuid, uuid, boolean),
  public.company_unassign_interviewer(uuid, uuid),
  public.company_save_evaluation(uuid, int, public.interview_recommendation, jsonb, text, text, text, boolean),
  public.company_list_interviews(uuid, timestamptz, timestamptz, public.interview_status),
  public.company_get_evaluations(uuid), public.my_interviews(),
  public.company_create_pool(uuid, text, text, text), public.company_delete_pool(uuid),
  public.company_add_to_pool(uuid, uuid, text), public.company_remove_from_pool(uuid, uuid),
  public.company_list_pools(uuid),
  public.company_open_conversation(uuid, uuid, uuid, text), public.send_message(uuid, text),
  public.list_conversations(uuid), public.mark_conversation_read(uuid),
  public.my_notifications(boolean, int), public.mark_notifications_read(bigint[])
  to authenticated;
