-- Hiriza foundation (Phase 1)
-- Roles, profiles, career tracks, student profile data, employer-visibility consent,
-- platform settings, audit log, Row Level Security, private resume storage.
-- Apply with: supabase db push   (or run in the Supabase SQL editor)

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------
create type public.app_role as enum ('student', 'interviewer', 'company', 'startup', 'admin');
create type public.account_status as enum ('active', 'pending', 'suspended', 'deactivated');

-- ---------------------------------------------------------------------------
-- Shared helpers
-- ---------------------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Identity: profiles + trusted role assignment
-- ---------------------------------------------------------------------------
create table public.profiles (
  id             uuid primary key references auth.users (id) on delete cascade,
  full_name      text check (full_name is null or char_length(full_name) between 1 and 120),
  email          text,
  phone          text,
  account_status public.account_status not null default 'active',
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now()
);
create trigger profiles_updated_at before update on public.profiles
  for each row execute function public.set_updated_at();

-- One role per account. Written only by trusted server-side code (never by clients).
create table public.user_roles (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  role       public.app_role not null,
  granted_by uuid references auth.users (id),
  created_at timestamptz not null default now()
);

-- Role helpers. SECURITY DEFINER so RLS policies can call them without recursion.
create or replace function public.current_app_role()
returns public.app_role language sql stable security definer set search_path = public as $$
  select r.role
  from public.user_roles r
  join public.profiles p on p.id = r.user_id
  where r.user_id = auth.uid() and p.account_status = 'active'
$$;

create or replace function public.is_admin()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.current_app_role() = 'admin', false)
$$;

create or replace function public.is_active_student()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.current_app_role() = 'student', false)
$$;

-- Every new auth user becomes a STUDENT. The role is never read from client-supplied metadata.
-- Interviewer / company / startup / admin roles are granted only by trusted server-side code.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, phone)
  values (new.id, new.email, new.phone);
  insert into public.user_roles (user_id, role) values (new.id, 'student');
  return new;
end $$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- Career tracks (data-driven; add/edit/deactivate without code changes)
-- ---------------------------------------------------------------------------
create table public.career_tracks (
  id               uuid primary key default gen_random_uuid(),
  slug             text not null unique check (slug ~ '^[a-z0-9-]+$'),
  name             text not null,
  description      text not null,
  example_skills   text[] not null default '{}',
  is_active        boolean not null default true,
  sort_order       int not null default 0,
  interview_config jsonb not null default '{}'::jsonb,
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);
create trigger career_tracks_updated_at before update on public.career_tracks
  for each row execute function public.set_updated_at();

insert into public.career_tracks (slug, name, description, example_skills, sort_order) values
  ('ai-ml-engineer', 'AI/ML Engineer',
   'Builds and evaluates machine learning systems, from data preparation to model deployment.',
   array['Python','Machine learning fundamentals','Model evaluation','Data preprocessing','Neural networks','AI concepts'], 1),
  ('software-development-engineer', 'Software Development Engineer',
   'Designs, builds, and debugs software, from algorithms to APIs and full projects.',
   array['Programming fundamentals','Data structures and algorithms','Software design','APIs','Debugging','Project development'], 2),
  ('data-science', 'Data Science',
   'Turns data into decisions through statistics, analysis, experimentation, and predictive models.',
   array['Python','Statistics','Data analysis','SQL','Data visualization','Experimentation','Predictive modelling'], 3),
  ('vlsi-engineer', 'VLSI Engineer',
   'Designs and verifies digital chips, from CMOS fundamentals to RTL in Verilog or SystemVerilog.',
   array['Digital electronics','CMOS fundamentals','Verilog/SystemVerilog','Digital design','Semiconductor concepts','Verification fundamentals'], 4),
  ('cybersecurity-engineer', 'Cybersecurity Engineer',
   'Protects systems and networks by finding weaknesses, writing secure code, and responding to incidents.',
   array['Networking','Operating-system fundamentals','Security concepts','Vulnerability assessment','Secure coding','Incident-response fundamentals'], 5);

-- ---------------------------------------------------------------------------
-- Student profile data (owned by the student)
-- Note: scores, eligibility, and verification are NOT stored here. They live in
-- backend-only tables introduced in later phases, so a student cannot edit them.
-- ---------------------------------------------------------------------------
create table public.student_profiles (
  user_id         uuid primary key references public.profiles (id) on delete cascade,
  college         text check (college is null or char_length(college) <= 160),
  degree          text check (degree is null or char_length(degree) <= 120),
  branch          text check (branch is null or char_length(branch) <= 120),
  graduation_year int  check (graduation_year is null or graduation_year between 2000 and 2040),
  career_track_id uuid references public.career_tracks (id),
  location        text check (location is null or char_length(location) <= 120),
  bio             text check (bio is null or char_length(bio) <= 1000),
  github_url      text check (github_url    is null or github_url    ~* '^https?://' and char_length(github_url)    <= 300),
  linkedin_url    text check (linkedin_url  is null or linkedin_url  ~* '^https?://' and char_length(linkedin_url)  <= 300),
  portfolio_url   text check (portfolio_url is null or portfolio_url ~* '^https?://' and char_length(portfolio_url) <= 300),
  -- Path inside the private "resumes" bucket; must live under the student's own folder.
  resume_path     text check (resume_path is null or resume_path like user_id::text || '/%'),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);
create trigger student_profiles_updated_at before update on public.student_profiles
  for each row execute function public.set_updated_at();

create table public.student_skills (
  id         uuid primary key default gen_random_uuid(),
  student_id uuid not null references public.student_profiles (user_id) on delete cascade,
  skill      text not null check (char_length(skill) between 1 and 60),
  created_at timestamptz not null default now()
);
create unique index student_skills_unique on public.student_skills (student_id, lower(skill));

create table public.student_projects (
  id          uuid primary key default gen_random_uuid(),
  student_id  uuid not null references public.student_profiles (user_id) on delete cascade,
  title       text not null check (char_length(title) between 1 and 120),
  description text check (description is null or char_length(description) <= 1000),
  url         text check (url is null or url ~* '^https?://' and char_length(url) <= 300),
  created_at  timestamptz not null default now()
);
create index student_projects_student on public.student_projects (student_id);

create table public.student_experiences (
  id           uuid primary key default gen_random_uuid(),
  student_id   uuid not null references public.student_profiles (user_id) on delete cascade,
  organization text not null check (char_length(organization) between 1 and 120),
  role_title   text not null check (char_length(role_title) between 1 and 120),
  start_date   date,
  end_date     date,
  description  text check (description is null or char_length(description) <= 1000),
  created_at   timestamptz not null default now(),
  check (end_date is null or start_date is null or end_date >= start_date)
);
create index student_experiences_student on public.student_experiences (student_id);

-- ---------------------------------------------------------------------------
-- Employer-visibility consent: append-only history. The latest row is the current choice.
-- Consent alone never makes a student visible; verification (later phases) is also required.
-- ---------------------------------------------------------------------------
create table public.employer_visibility_consents (
  id                uuid primary key default gen_random_uuid(),
  student_id        uuid not null references public.profiles (id) on delete cascade,
  granted           boolean not null,
  statement_version text not null default 'v1',
  created_at        timestamptz not null default now()
);
create index consents_student_time on public.employer_visibility_consents (student_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Platform settings and audit log (written only through audited, admin-checked functions)
-- ---------------------------------------------------------------------------
create table public.platform_settings (
  key         text primary key,
  value       jsonb not null,
  description text,
  updated_by  uuid references auth.users (id),
  updated_at  timestamptz not null default now()
);

-- DEVELOPMENT DEFAULT. Administrators should set the real threshold before the pilot.
insert into public.platform_settings (key, value, description) values
  ('ai_eligibility_threshold', '70'::jsonb,
   'Minimum AI interview score (0-100) required to request a human interview. Development default.');

create table public.audit_logs (
  id          bigint generated always as identity primary key,
  actor_id    uuid references auth.users (id) on delete set null,
  action      text not null,
  entity_type text,
  entity_id   text,
  details     jsonb not null default '{}'::jsonb,
  created_at  timestamptz not null default now()
);
create index audit_logs_time on public.audit_logs (created_at desc);

-- Admin: change a setting. Validates input and writes an audit record in the same transaction.
create or replace function public.admin_set_setting(p_key text, p_value jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  old_value jsonb;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  if p_key = 'ai_eligibility_threshold' then
    if jsonb_typeof(p_value) <> 'number' or (p_value #>> '{}')::numeric < 0 or (p_value #>> '{}')::numeric > 100 then
      raise exception 'ai_eligibility_threshold must be a number between 0 and 100' using errcode = '22023';
    end if;
  else
    raise exception 'unknown setting' using errcode = '22023';
  end if;

  select value into old_value from public.platform_settings where key = p_key;

  insert into public.platform_settings (key, value, updated_by, updated_at)
  values (p_key, p_value, auth.uid(), now())
  on conflict (key) do update
    set value = excluded.value, updated_by = excluded.updated_by, updated_at = excluded.updated_at;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'setting.updated', 'platform_settings', p_key,
          jsonb_build_object('old', old_value, 'new', p_value));
end $$;

-- Admin: real counts from real records.
create or replace function public.admin_overview()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'students',     (select count(*) from public.user_roles where role = 'student'),
    'interviewers', (select count(*) from public.user_roles where role = 'interviewer'),
    'companies',    (select count(*) from public.user_roles where role = 'company'),
    'startups',     (select count(*) from public.user_roles where role = 'startup'),
    'students_with_track', (select count(*) from public.student_profiles where career_track_id is not null)
  );
end $$;

-- ---------------------------------------------------------------------------
-- Privileges (defence in depth on top of RLS)
-- ---------------------------------------------------------------------------
revoke all on public.user_roles, public.audit_logs, public.platform_settings from anon, authenticated;
grant select on public.user_roles to authenticated;               -- own row only (RLS)
grant select on public.audit_logs, public.platform_settings to authenticated; -- admin only (RLS)

-- Users may change only their display name. Status, email and phone are not client-writable.
revoke update on public.profiles from authenticated;
grant select on public.profiles to authenticated;                 -- own row only (RLS)
grant update (full_name) on public.profiles to authenticated;

revoke execute on function public.admin_set_setting(text, jsonb) from public, anon;
revoke execute on function public.admin_overview() from public, anon;
grant execute on function public.admin_set_setting(text, jsonb) to authenticated;
grant execute on function public.admin_overview() to authenticated;

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------
alter table public.profiles                      enable row level security;
alter table public.user_roles                    enable row level security;
alter table public.career_tracks                 enable row level security;
alter table public.student_profiles              enable row level security;
alter table public.student_skills                enable row level security;
alter table public.student_projects              enable row level security;
alter table public.student_experiences           enable row level security;
alter table public.employer_visibility_consents  enable row level security;
alter table public.platform_settings             enable row level security;
alter table public.audit_logs                    enable row level security;

-- profiles
create policy profiles_select_own   on public.profiles for select using (id = auth.uid());
create policy profiles_select_admin on public.profiles for select using (public.is_admin());
create policy profiles_update_own   on public.profiles for update using (id = auth.uid()) with check (id = auth.uid());

-- user_roles: read-only for clients; no insert/update/delete policies exist.
create policy user_roles_select_own   on public.user_roles for select using (user_id = auth.uid());
create policy user_roles_select_admin on public.user_roles for select using (public.is_admin());

-- career_tracks: anyone signed in or not can read active tracks; admins manage all.
create policy tracks_select_active on public.career_tracks for select using (is_active or public.is_admin());
create policy tracks_admin_write   on public.career_tracks for all
  using (public.is_admin()) with check (public.is_admin());
grant select on public.career_tracks to anon, authenticated;
grant insert, update, delete on public.career_tracks to authenticated; -- gated by the admin policy above

-- student_profiles and children: owner only, and only while the account is an active student.
create policy sp_select_own on public.student_profiles for select using (user_id = auth.uid());
create policy sp_insert_own on public.student_profiles for insert
  with check (user_id = auth.uid() and public.is_active_student());
create policy sp_update_own on public.student_profiles for update
  using (user_id = auth.uid() and public.is_active_student())
  with check (user_id = auth.uid() and public.is_active_student());
grant select, insert, update on public.student_profiles to authenticated;

create policy skills_own on public.student_skills for all
  using (student_id = auth.uid() and public.is_active_student())
  with check (student_id = auth.uid() and public.is_active_student());
create policy projects_own on public.student_projects for all
  using (student_id = auth.uid() and public.is_active_student())
  with check (student_id = auth.uid() and public.is_active_student());
create policy experiences_own on public.student_experiences for all
  using (student_id = auth.uid() and public.is_active_student())
  with check (student_id = auth.uid() and public.is_active_student());
grant select, insert, update, delete on public.student_skills, public.student_projects, public.student_experiences to authenticated;

-- consent: append-only. Students can add rows and read their own; nobody edits or deletes history.
create policy consent_select_own   on public.employer_visibility_consents for select using (student_id = auth.uid());
create policy consent_select_admin on public.employer_visibility_consents for select using (public.is_admin());
create policy consent_insert_own   on public.employer_visibility_consents for insert
  with check (student_id = auth.uid() and public.is_active_student());
grant select, insert on public.employer_visibility_consents to authenticated;

-- settings and audit: admin read only; writes happen through admin_set_setting().
create policy settings_select_admin on public.platform_settings for select using (public.is_admin());
create policy audit_select_admin    on public.audit_logs        for select using (public.is_admin());

-- ---------------------------------------------------------------------------
-- Private resume storage (Supabase Storage)
-- Files live at resumes/<user_id>/<filename>. Bucket is private; 5 MB; PDF only.
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('resumes', 'resumes', false, 5242880, array['application/pdf'])
on conflict (id) do nothing;

create policy resumes_select_own on storage.objects for select
  using (bucket_id = 'resumes' and (storage.foldername(name))[1] = auth.uid()::text);
create policy resumes_insert_own on storage.objects for insert
  with check (bucket_id = 'resumes' and (storage.foldername(name))[1] = auth.uid()::text and public.is_active_student());
create policy resumes_update_own on storage.objects for update
  using (bucket_id = 'resumes' and (storage.foldername(name))[1] = auth.uid()::text and public.is_active_student());
create policy resumes_delete_own on storage.objects for delete
  using (bucket_id = 'resumes' and (storage.foldername(name))[1] = auth.uid()::text);
