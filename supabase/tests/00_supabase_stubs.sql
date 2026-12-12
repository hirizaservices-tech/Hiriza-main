-- TEST-ONLY stand-ins for objects that Supabase provides (auth, storage, roles).
-- Used so the migration can be exercised on a plain PostgreSQL server. Never run on Supabase.
do $$ begin
  if not exists (select 1 from pg_roles where rolname = 'anon') then create role anon nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'authenticated') then create role authenticated nologin; end if;
  if not exists (select 1 from pg_roles where rolname = 'service_role') then create role service_role nologin bypassrls; end if;
end $$;

create schema if not exists auth;
-- raw_user_meta_data mirrors the real auth.users column. The signup trigger reads only the
-- account_kind and full_name keys from it, and never a role.
create table auth.users (
  id uuid primary key default gen_random_uuid(),
  email text,
  phone text,
  raw_user_meta_data jsonb not null default '{}'::jsonb,
  -- Mirrors the real columns. Defaults to "confirmed" so fixtures that predate
  -- email-confirmation enforcement keep working; tests that need an unconfirmed
  -- account set it to null explicitly.
  email_confirmed_at timestamptz default now(),
  phone_confirmed_at timestamptz,
  encrypted_password text,
  last_sign_in_at timestamptz
);
create or replace function auth.uid() returns uuid language sql stable as
  $$ select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
grant usage on schema auth to anon, authenticated;
grant execute on function auth.uid() to anon, authenticated;

create schema if not exists storage;
create table storage.buckets (id text primary key, name text, public boolean, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects (id uuid primary key default gen_random_uuid(), bucket_id text, name text);
alter table storage.objects enable row level security;
create or replace function storage.foldername(name text) returns text[] language sql immutable as
  $$ select (string_to_array(name, '/'))[1:array_length(string_to_array(name, '/'), 1) - 1] $$;
grant usage on schema storage to anon, authenticated;
grant select, insert, update, delete on storage.objects to authenticated;
grant usage on schema public to anon, authenticated;

grant usage on schema public to service_role;
grant all on all tables in schema public to service_role;

-- Stand-in for Supabase Vault (encryption is not simulated; only the interface is).
create schema if not exists vault;
create table vault.secrets (id uuid primary key default gen_random_uuid(), name text unique, description text, secret text not null, created_at timestamptz default now(), updated_at timestamptz default now());
create view vault.decrypted_secrets as select id, name, secret as decrypted_secret from vault.secrets;
create or replace function vault.create_secret(new_secret text, new_name text default null, new_description text default '', new_key_id uuid default null)
  returns uuid language sql as $$ insert into vault.secrets (secret, name, description) values (new_secret, new_name, new_description) returning id $$;
create or replace function vault.update_secret(secret_id uuid, new_secret text default null, new_name text default null, new_description text default null, new_key_id uuid default null)
  returns void language sql as $$ update vault.secrets set secret = coalesce(new_secret, secret), updated_at = now() where id = secret_id $$;

-- Supabase gives its service role access to tables created later; mirror that so tests can use it.
-- pg_cron and pg_net stand-ins (Supabase provides the real extensions). Only the parts
-- HIRIZA calls: cron.schedule/unschedule, cron.job, cron.job_run_details, net.http_post.
create schema if not exists cron;
create table cron.job (jobid bigserial primary key, jobname text unique, schedule text not null,
  command text not null, active boolean not null default true, username text not null default current_user);
create table cron.job_run_details (runid bigserial primary key, jobid bigint, status text, return_message text,
  start_time timestamptz, end_time timestamptz);
create or replace function cron.schedule(job_name text, schedule text, command text) returns bigint
  language sql as $$ insert into cron.job (jobname, schedule, command) values ($1, $2, $3)
    on conflict (jobname) do update set schedule = excluded.schedule, command = excluded.command returning jobid $$;
create or replace function cron.unschedule(job_name text) returns boolean
  language sql as $$ with d as (delete from cron.job where jobname = $1 returning 1) select exists (select 1 from d) $$;
create schema if not exists net;
create table net.http_request_queue (id bigserial primary key, method text default 'POST', url text not null,
  headers jsonb, body jsonb, timeout_milliseconds int, created timestamptz default now());
create or replace function net.http_post(url text, body jsonb default '{}'::jsonb, params jsonb default '{}'::jsonb,
  headers jsonb default '{"Content-Type": "application/json"}'::jsonb, timeout_milliseconds int default 5000) returns bigint
  language sql as $$ insert into net.http_request_queue (url, headers, body, timeout_milliseconds)
    values ($1, $4, $2, $5) returning id $$;

alter default privileges in schema public grant all on tables to service_role;

-- Supabase's own defaults for objects created later in "public" (see the Supabase
-- docs on API roles): anon and authenticated get every privilege on new tables,
-- sequences and functions. RLS and explicit REVOKEs are the only guard, so the
-- tests must run under the same defaults or a missing REVOKE would go unnoticed.
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant all on functions to anon, authenticated, service_role;
