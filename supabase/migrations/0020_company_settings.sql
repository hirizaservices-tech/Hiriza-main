-- =============================================================================
-- 0020  Company settings (Phase 9)
--
-- Additive. Billing and subscriptions are deliberately absent.
--
--   * organization_settings: per-organization preferences (time zone, defaults for
--     new vacancies and interviews) and privacy controls over what candidates see
--     of the organization on vacancy pages. Owners and company admins edit them;
--     every member can read them.
--   * notification_preferences: per-person, per-category switches for in-app and
--     email notifications. Security and account notices cannot be switched off.
--     push_notification() now honours the in-app switch; the email outbox (0021)
--     honours the email switch.
--   * account_requests: things a company cannot do with a button because they
--     reach beyond its own account (deleting the organization, correcting a
--     verified legal name, a data export, recovering ownership, closing a personal
--     account). Hiriza administrators work through them.
--   * my_account_overview(): the signed-in person's own account facts.
--   * get_job() now honours the privacy controls and returns the Phase 5 fields
--     (category, education, working hours, shift, travel, working conditions)
--     to candidates.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- Organization settings
-- ---------------------------------------------------------------------------
create table if not exists public.organization_settings (
  org_id                    uuid primary key references public.organizations (id) on delete cascade,
  timezone                  text not null default 'Asia/Kolkata' check (char_length(timezone) between 1 and 60),
  default_salary_currency   text not null default 'INR' check (default_salary_currency ~ '^[A-Z]{3}$'),
  default_salary_public     boolean not null default true,
  default_interview_minutes int not null default 45 check (default_interview_minutes between 10 and 480),
  -- Privacy controls: what candidates see of the organization on vacancy pages.
  show_company_size         boolean not null default true,
  show_office_locations     boolean not null default true,
  show_website              boolean not null default true,
  updated_by                uuid references auth.users (id),
  updated_at                timestamptz not null default now()
);
alter table public.organization_settings enable row level security;
drop policy if exists org_settings_select on public.organization_settings;
create policy org_settings_select on public.organization_settings for select
  using (public.org_role_of(org_id) is not null);
grant select on public.organization_settings to authenticated;
revoke insert, update, delete on public.organization_settings from anon, authenticated;

create or replace function public.company_get_settings(p_org uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if public.org_role_of(p_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select to_jsonb(s) - 'updated_by' into v from public.organization_settings s where s.org_id = p_org;
  if v is null then
    -- Defaults, as the table would hold them.
    v := jsonb_build_object(
      'org_id', p_org, 'timezone', 'Asia/Kolkata', 'default_salary_currency', 'INR',
      'default_salary_public', true, 'default_interview_minutes', 45,
      'show_company_size', true, 'show_office_locations', true, 'show_website', true,
      'updated_at', null);
  end if;
  return v || jsonb_build_object('can_edit', public.org_can(p_org, 'org.settings'));
end $$;

create or replace function public.company_update_settings(p_org uuid, p_patch jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  k text;
  v_allowed text[] := array['timezone','default_salary_currency','default_salary_public',
                            'default_interview_minutes','show_company_size','show_office_locations','show_website'];
  v_old jsonb;
  v_new jsonb;
  v_changed text[] := '{}';
begin
  perform public.require_org_capability(p_org, 'org.settings');
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception 'Nothing to save.' using errcode = 'GZ001';
  end if;
  for k in select jsonb_object_keys(p_patch) loop
    if not k = any (v_allowed) then
      raise exception 'The setting "%" cannot be changed here.', k using errcode = 'GZ001';
    end if;
  end loop;
  if p_patch ? 'timezone' and not exists (select 1 from pg_timezone_names where name = p_patch ->> 'timezone') then
    raise exception 'Choose a time zone from the list.' using errcode = 'GZ001';
  end if;
  if p_patch ? 'default_salary_currency' then
    p_patch := jsonb_set(p_patch, '{default_salary_currency}', to_jsonb(upper(btrim(p_patch ->> 'default_salary_currency'))));
  end if;
  for k in select unnest(array['default_salary_public','show_company_size','show_office_locations','show_website']) loop
    if p_patch ? k and jsonb_typeof(p_patch -> k) <> 'boolean' then
      raise exception 'The value for % must be on or off.', replace(k, '_', ' ') using errcode = 'GZ001';
    end if;
  end loop;

  insert into public.organization_settings (org_id) values (p_org) on conflict (org_id) do nothing;
  select to_jsonb(s) into v_old from public.organization_settings s where s.org_id = p_org for update;
  begin
    update public.organization_settings s
       set timezone = coalesce(p_patch ->> 'timezone', s.timezone),
           default_salary_currency = coalesce(p_patch ->> 'default_salary_currency', s.default_salary_currency),
           default_salary_public = coalesce((p_patch ->> 'default_salary_public')::boolean, s.default_salary_public),
           default_interview_minutes = coalesce((p_patch ->> 'default_interview_minutes')::int, s.default_interview_minutes),
           show_company_size = coalesce((p_patch ->> 'show_company_size')::boolean, s.show_company_size),
           show_office_locations = coalesce((p_patch ->> 'show_office_locations')::boolean, s.show_office_locations),
           show_website = coalesce((p_patch ->> 'show_website')::boolean, s.show_website),
           updated_by = auth.uid(), updated_at = now()
     where s.org_id = p_org;
  exception
    when check_violation or invalid_text_representation or numeric_value_out_of_range then
      raise exception 'One of those values is not valid.' using errcode = 'GZ001';
  end;
  select to_jsonb(s) into v_new from public.organization_settings s where s.org_id = p_org;
  select coalesce(array_agg(x), '{}') into v_changed
    from unnest(v_allowed) x where v_old -> x is distinct from v_new -> x;
  if array_length(v_changed, 1) > 0 then
    perform public.org_audit(p_org, 'organization.settings_changed', 'organization_settings', p_org::text,
                             jsonb_build_object('changed', v_changed));
  end if;
  return public.company_get_settings(p_org);
end $$;

-- ---------------------------------------------------------------------------
-- Notification preferences
-- ---------------------------------------------------------------------------
create or replace function public.notification_category(p_kind public.notification_kind)
returns text language sql immutable set search_path = public as $$
  select case p_kind::text
    when 'application_received' then 'applications'
    when 'application_status_changed' then 'applications'
    when 'interview_scheduled' then 'interviews'
    when 'interview_rescheduled' then 'interviews'
    when 'interview_cancelled' then 'interviews'
    when 'interview_response' then 'interviews'
    when 'evaluation_submitted' then 'interviews'
    when 'message_received' then 'messages'
    when 'organization_verified' then 'verification'
    when 'organization_rejected' then 'verification'
    when 'team_invitation' then 'team'
    when 'job_submitted' then 'jobs'
    when 'job_approved' then 'jobs'
    when 'job_rejected' then 'jobs'
    when 'job_expiring' then 'jobs'
    when 'job_expired' then 'jobs'
    when 'job_closed' then 'jobs'
    when 'security_alert' then 'security'
    when 'account_request' then 'account'
    else 'other'
  end
$$;

create table if not exists public.notification_preferences (
  user_id    uuid not null references public.profiles (id) on delete cascade,
  category   text not null check (category in ('applications','interviews','messages','verification','team','jobs','other')),
  in_app     boolean not null default true,
  email      boolean not null default true,
  updated_at timestamptz not null default now(),
  primary key (user_id, category)
);
alter table public.notification_preferences enable row level security;
drop policy if exists notification_prefs_own on public.notification_preferences;
create policy notification_prefs_own on public.notification_preferences for select using (user_id = auth.uid());
grant select on public.notification_preferences to authenticated;
revoke insert, update, delete on public.notification_preferences from anon, authenticated;

-- Internal: does this person want this kind on this channel? Security and account notices always go.
create or replace function public.wants_notification(p_user uuid, p_kind public.notification_kind, p_channel text)
returns boolean language sql stable security definer set search_path = public as $$
  select case
    when public.notification_category(p_kind) in ('security', 'account') then true
    else coalesce((select case p_channel when 'email' then np.email else np.in_app end
                     from public.notification_preferences np
                    where np.user_id = p_user and np.category = public.notification_category(p_kind)), true)
  end
$$;

create or replace function public.push_notification(
  p_user uuid, p_kind public.notification_kind, p_title text, p_body text,
  p_link text, p_entity_type text, p_entity_id text, p_org uuid
) returns void language plpgsql security definer set search_path = public as $$
begin
  if p_user is null then return; end if;
  if not public.wants_notification(p_user, p_kind, 'in_app') then return; end if;
  insert into public.notifications (user_id, kind, title, body, link, entity_type, entity_id, org_id)
  values (p_user, p_kind, left(p_title, 200), left(p_body, 1000), left(p_link, 300), p_entity_type, p_entity_id, p_org);
end $$;

create or replace function public.my_notification_preferences()
returns table (category text, in_app boolean, email boolean, locked boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select c.category,
           coalesce(np.in_app, true), coalesce(np.email, true), c.category in ('security', 'account')
      from unnest(array['applications','interviews','messages','jobs','team','verification','other','security','account'])
             with ordinality as c(category, n)
      left join public.notification_preferences np on np.user_id = auth.uid() and np.category = c.category
     order by c.n;
end $$;

create or replace function public.set_my_notification_preference(p_category text, p_in_app boolean, p_email boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_category in ('security', 'account') then
    raise exception 'Security and account notices cannot be switched off.' using errcode = 'GZ001';
  end if;
  if p_category is null or p_category not in ('applications','interviews','messages','verification','team','jobs','other') then
    raise exception 'Unknown notification category.' using errcode = 'GZ001';
  end if;
  if p_in_app is null or p_email is null then
    raise exception 'Choose on or off for each channel.' using errcode = 'GZ001';
  end if;
  insert into public.notification_preferences (user_id, category, in_app, email)
  values (auth.uid(), p_category, p_in_app, p_email)
  on conflict (user_id, category) do update
    set in_app = excluded.in_app, email = excluded.email, updated_at = now();
end $$;

-- ---------------------------------------------------------------------------
-- Account requests
-- ---------------------------------------------------------------------------
create table if not exists public.account_requests (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid references public.organizations (id) on delete set null,
  requested_by uuid not null references public.profiles (id) on delete cascade,
  kind         text not null check (kind in ('delete_organization', 'change_legal_name', 'data_export',
                                              'ownership_recovery', 'close_my_account', 'other')),
  details      text not null check (char_length(btrim(details)) between 10 and 2000),
  status       text not null default 'open' check (status in ('open', 'in_progress', 'resolved', 'declined', 'cancelled')),
  admin_note   text check (admin_note is null or char_length(admin_note) <= 2000),
  handled_by   uuid references public.profiles (id),
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  closed_at    timestamptz
);
create unique index if not exists account_requests_one_open
  on public.account_requests (requested_by, coalesce(org_id, '00000000-0000-0000-0000-000000000000'::uuid), kind)
  where status in ('open', 'in_progress');
create index if not exists account_requests_org on public.account_requests (org_id, created_at desc);
alter table public.account_requests enable row level security;
drop policy if exists account_requests_select on public.account_requests;
create policy account_requests_select on public.account_requests for select
  using (requested_by = auth.uid() or public.is_admin()
         or (org_id is not null and public.org_can(org_id, 'org.settings')));
grant select on public.account_requests to authenticated;
revoke insert, update, delete on public.account_requests from anon, authenticated;

create or replace function public.account_request_label(p_kind text)
returns text language sql immutable set search_path = public as $$
  select case p_kind
    when 'delete_organization' then 'Delete the organization'
    when 'change_legal_name' then 'Correct the verified legal name'
    when 'data_export' then 'Export the organization''s data'
    when 'ownership_recovery' then 'Recover ownership'
    when 'close_my_account' then 'Close my account'
    else 'Other request' end
$$;

create or replace function public.company_create_account_request(p_org uuid, p_kind text, p_details text)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_details text := btrim(coalesce(p_details, ''));
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if public.org_role_of(p_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_kind is null or p_kind not in ('delete_organization', 'change_legal_name', 'data_export',
                                      'ownership_recovery', 'close_my_account', 'other') then
    raise exception 'Choose what you are asking for.' using errcode = 'GZ001';
  end if;
  if p_kind = 'delete_organization' then
    perform public.require_org_capability(p_org, 'org.delete');
  elsif p_kind in ('change_legal_name', 'data_export') then
    perform public.require_org_capability(p_org, 'org.settings');
  elsif p_kind = 'ownership_recovery' and public.org_role_of(p_org) = 'owner' then
    raise exception 'You are already the owner.' using errcode = 'GZ001';
  end if;
  if char_length(v_details) < 10 then
    raise exception 'Describe the request in a sentence or two.' using errcode = 'GZ001';
  end if;
  if exists (select 1 from public.account_requests
              where requested_by = auth.uid() and org_id = p_org and kind = p_kind and status in ('open', 'in_progress')) then
    raise exception 'You already have an open request of that kind.' using errcode = 'GZ001';
  end if;
  insert into public.account_requests (org_id, requested_by, kind, details)
  values (p_org, auth.uid(), p_kind, left(v_details, 2000))
  returning id into v_id;
  perform public.notify_admins('account_request', 'Account request: ' || public.account_request_label(p_kind),
    (select name from public.organizations where id = p_org), '/admin/companies', 'account_requests', v_id::text);
  perform public.org_audit(p_org, 'organization.account_request_created', 'account_requests', v_id::text,
                           jsonb_build_object('kind', p_kind));
  return v_id;
end $$;

create or replace function public.company_cancel_account_request(p_request uuid)
returns void language plpgsql security definer set search_path = public as $$
declare r public.account_requests;
begin
  select * into r from public.account_requests where id = p_request for update;
  if not found or r.requested_by is distinct from auth.uid() then
    raise exception 'That request does not exist.' using errcode = 'GZ001';
  end if;
  if r.status not in ('open', 'in_progress') then
    raise exception 'That request is already closed.' using errcode = 'GZ001';
  end if;
  update public.account_requests set status = 'cancelled', updated_at = now(), closed_at = now() where id = p_request;
  perform public.org_audit(r.org_id, 'organization.account_request_cancelled', 'account_requests', p_request::text, '{}'::jsonb);
end $$;

create or replace function public.company_list_account_requests(p_org uuid)
returns table (request_id uuid, kind text, label text, details text, status text, admin_note text,
               requested_by_name text, mine boolean, created_at timestamptz, updated_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if public.org_role_of(p_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select r.id, r.kind, public.account_request_label(r.kind), r.details, r.status, r.admin_note,
           p.full_name, r.requested_by = auth.uid(), r.created_at, r.updated_at
      from public.account_requests r
      join public.profiles p on p.id = r.requested_by
     where r.org_id = p_org
       and (r.requested_by = auth.uid() or public.org_can(p_org, 'org.settings'))
     order by r.created_at desc
     limit 100;
end $$;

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
           r.admin_note, p.full_name, p.email,
           (select m.role from public.organization_members m where m.org_id = r.org_id and m.user_id = r.requested_by),
           r.created_at, r.updated_at
      from public.account_requests r
      join public.profiles p on p.id = r.requested_by
      left join public.organizations o on o.id = r.org_id
     where (p_status is null and r.status in ('open', 'in_progress')) or r.status = p_status
     order by r.created_at;
end $$;

create or replace function public.admin_update_account_request(p_request uuid, p_status text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare r public.account_requests; v_note text := left(nullif(btrim(coalesce(p_note, '')), ''), 2000);
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select * into r from public.account_requests where id = p_request for update;
  if not found then
    raise exception 'That request does not exist.' using errcode = 'GZ001';
  end if;
  if r.status not in ('open', 'in_progress') then
    raise exception 'That request is already closed.' using errcode = 'GZ001';
  end if;
  if p_status is null or p_status not in ('in_progress', 'resolved', 'declined') then
    raise exception 'Choose in progress, resolved or declined.' using errcode = 'GZ001';
  end if;
  if p_status in ('resolved', 'declined') and v_note is null then
    raise exception 'Add a note for the company.' using errcode = 'GZ001';
  end if;
  update public.account_requests
     set status = p_status, admin_note = coalesce(v_note, admin_note), handled_by = auth.uid(), updated_at = now(),
         closed_at = case when p_status in ('resolved', 'declined') then now() end
   where id = p_request;
  perform public.push_notification(r.requested_by, 'account_request',
    public.account_request_label(r.kind) || ': ' || replace(p_status, '_', ' '),
    coalesce(v_note, 'Hiriza is working on your request.'), '/company/settings', 'account_requests', p_request::text, r.org_id);
  perform public.org_audit(r.org_id, 'admin.account_request_' || p_status, 'account_requests', p_request::text,
                           jsonb_build_object('kind', r.kind));
end $$;

-- ---------------------------------------------------------------------------
-- The signed-in person's own account
-- ---------------------------------------------------------------------------
create or replace function public.my_account_overview()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return (
    select jsonb_build_object(
      'full_name', p.full_name, 'email', p.email, 'phone', p.phone, 'designation', p.designation,
      'account_status', p.account_status, 'account_kind', p.account_kind, 'created_at', p.created_at,
      'email_confirmed', u.email_confirmed_at is not null, 'last_sign_in_at', u.last_sign_in_at,
      'memberships', coalesce((
        select jsonb_agg(jsonb_build_object('org_id', o.id, 'name', o.name, 'role', m.role, 'status', m.status,
                                            'joined_at', m.created_at) order by m.created_at)
          from public.organization_members m join public.organizations o on o.id = m.org_id
         where m.user_id = p.id and m.status in ('active', 'suspended')), '[]'::jsonb))
      from public.profiles p
      left join auth.users u on u.id = p.id
     where p.id = auth.uid());
end $$;

-- ---------------------------------------------------------------------------
-- Candidate vacancy page: privacy controls and Phase 5 fields
-- ---------------------------------------------------------------------------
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
               'kind', q.kind, 'options', q.options, 'is_required', q.is_required)
             order by q.position)
        from public.job_screening_questions q where q.job_id = p_job), '[]'::jsonb),
    'my_application', v_app,
    'is_team_member', v_is_member
  );
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.wants_notification(uuid, public.notification_kind, text),
  public.push_notification(uuid, public.notification_kind, text, text, text, text, text, uuid),
  public.company_get_settings(uuid), public.company_update_settings(uuid, jsonb),
  public.my_notification_preferences(), public.set_my_notification_preference(text, boolean, boolean),
  public.company_create_account_request(uuid, text, text), public.company_cancel_account_request(uuid),
  public.company_list_account_requests(uuid), public.admin_list_account_requests(text),
  public.admin_update_account_request(uuid, text, text), public.my_account_overview()
  from public, anon, authenticated;
grant execute on function
  public.company_get_settings(uuid), public.company_update_settings(uuid, jsonb),
  public.my_notification_preferences(), public.set_my_notification_preference(text, boolean, boolean),
  public.company_create_account_request(uuid, text, text), public.company_cancel_account_request(uuid),
  public.company_list_account_requests(uuid), public.admin_list_account_requests(text),
  public.admin_update_account_request(uuid, text, text), public.my_account_overview()
  to authenticated;
grant execute on function public.notification_category(public.notification_kind),
  public.account_request_label(text) to authenticated;
