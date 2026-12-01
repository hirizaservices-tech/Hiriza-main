-- =============================================================================
-- 0033  Background jobs without manual SQL
--
-- Three things must run on a schedule: the email sender (send-email), the team-chat
-- sender (send-webhooks) and the vacancy lifecycle sweep (process_job_lifecycle).
-- Until now nothing scheduled the two senders, and the sweep was only scheduled if
-- pg_cron happened to be enabled when migration 0017 ran.
--
-- This migration:
--   1. enables pg_cron and pg_net when the platform allows it (Supabase does);
--   2. keeps the scheduler settings in hiriza_private.worker_config, a schema the
--      Data API does not expose, and the worker token in Supabase Vault (encrypted);
--   3. adds admin RPCs so an administrator turns the jobs on from Admin > Settings.
--      The browser supplies the two addresses only it knows for certain: the
--      Supabase project URL it is configured with and the site's own origin. No
--      SQL, no copied secrets;
--   4. lets the workers check the caller's token against the database
--      (worker_token_valid, service role only), so EMAIL_WORKER_SECRET is no longer
--      required (it still works if set);
--   5. exposes the site origin to Edge Functions (hiriza_app_settings, service role
--      only) for CORS and for links in emails and chat messages;
--   6. stops a long-unsent backlog going out late: emails older than 7 days and chat
--      messages older than 2 days are moved to the dead letters with a reason.
-- A sender is only called when it has something due, so idle projects make no calls.
-- =============================================================================

-- 1. Extensions (no-op where they exist; reported, not fatal, where the platform lacks them)
do $$
begin
  begin
    create extension if not exists pg_cron with schema pg_catalog;
  exception when others then
    raise notice 'pg_cron is not available here (%). Background jobs stay off until it is.', sqlerrm;
  end;
  begin
    create extension if not exists pg_net with schema extensions;
  exception when others then
    raise notice 'pg_net is not available here (%). Background jobs stay off until it is.', sqlerrm;
  end;
end $$;

-- 2. Settings
create schema if not exists hiriza_private;
revoke all on schema hiriza_private from public, anon, authenticated;

create table if not exists hiriza_private.worker_config (
  id              boolean primary key default true check (id),
  supabase_url    text not null check (supabase_url ~ '^https://[a-z0-9.-]+$'),
  app_origin      text not null check (app_origin ~ '^(https://[a-z0-9.-]+(:[0-9]+)?|http://(localhost|127\.0\.0\.1)(:[0-9]+)?)$'),
  token_secret_id uuid,
  enabled         boolean not null default true,
  configured_by   uuid,
  configured_at   timestamptz not null default now()
);
revoke all on hiriza_private.worker_config from public, anon, authenticated;

create or replace function public.background_jobs_supported()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'cron', to_regprocedure('cron.schedule(text,text,text)') is not null,
    'net', to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is not null,
    'vault', to_regprocedure('vault.create_secret(text,text,text,uuid)') is not null)
$$;

create or replace function hiriza_private.worker_token()
returns text language sql stable security definer set search_path = public, hiriza_private as $$
  select d.decrypted_secret
    from hiriza_private.worker_config c
    join vault.decrypted_secrets d on d.id = c.token_secret_id
   where c.id
$$;
revoke all on function hiriza_private.worker_token() from public, anon, authenticated;

-- Called by pg_cron every minute. Posts to the sender only when it has work due.
create or replace function hiriza_private.run_worker(p_function text)
returns bigint language plpgsql security definer set search_path = public, hiriza_private as $$
declare c hiriza_private.worker_config; v_token text;
begin
  if p_function not in ('send-email', 'send-webhooks') then
    raise exception 'Unknown worker %', p_function;
  end if;
  select * into c from hiriza_private.worker_config where id;
  if not found or not c.enabled then return null; end if;
  -- Expire out-of-date backlog here as well as in the claim step: while email is not
  -- configured the sender refuses before claiming, so the claim-step expiry never runs.
  if p_function = 'send-email' then
    update public.email_outbox o
       set status = 'dead', locked_at = null,
           last_error = left(coalesce(o.last_error || ' | ', '') || 'Not sent within 7 days; dropped as out of date.', 1000)
     where o.status = 'pending' and o.created_at < now() - interval '7 days';
  else
    update public.webhook_deliveries d
       set status = 'dead', locked_at = null,
           last_error = left(coalesce(d.last_error || ' | ', '') || 'Not delivered within 2 days; dropped as out of date.', 1000)
     where d.status = 'pending' and d.created_at < now() - interval '2 days';
  end if;
  if p_function = 'send-email' and not exists (
       select 1 from public.email_outbox
        where (status = 'pending' and next_attempt_at <= now())
           or (status = 'sending' and locked_at < now() - interval '10 minutes')) then
    return null;
  end if;
  if p_function = 'send-webhooks' and not exists (
       select 1 from public.webhook_deliveries
        where (status = 'pending' and next_attempt_at <= now())
           or (status = 'sending' and locked_at < now() - interval '10 minutes')) then
    return null;
  end if;
  v_token := hiriza_private.worker_token();
  if v_token is null then return null; end if;
  return net.http_post(
    url := c.supabase_url || '/functions/v1/' || p_function,
    body := '{}'::jsonb,
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Bearer ' || v_token),
    timeout_milliseconds := 30000);
end $$;
revoke all on function hiriza_private.run_worker(text) from public, anon, authenticated;

-- 4. Worker authentication for the Edge Functions (service role only)
create or replace function public.worker_token_valid(p_token text)
returns boolean language sql stable security definer set search_path = public as $$
  -- Hashes are compared so the comparison time does not depend on how much of the token matches.
  select p_token is not null and char_length(p_token) >= 32
     and coalesce(sha256(convert_to(p_token, 'UTF8')) = sha256(convert_to(hiriza_private.worker_token(), 'UTF8')), false)
$$;

-- 5. Site origin for Edge Functions (service role only)
create or replace function public.hiriza_app_settings()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object('app_origin', (select app_origin from hiriza_private.worker_config where id))
$$;

-- 3. Admin RPCs
create or replace function public.admin_configure_background_jobs(p_supabase_url text, p_app_origin text, p_rotate_token boolean default false)
returns jsonb language plpgsql security definer set search_path = public, hiriza_private as $$
declare
  v_url text := lower(rtrim(btrim(coalesce(p_supabase_url, '')), '/'));
  v_origin text := lower(rtrim(btrim(coalesce(p_app_origin, '')), '/'));
  v_support jsonb := public.background_jobs_supported();
  c hiriza_private.worker_config;
  v_secret_id uuid;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if v_url !~ '^https://[a-z0-9.-]+$' then
    raise exception 'The Supabase project URL must look like https://<project>.supabase.co.' using errcode = 'GZ001';
  end if;
  if v_origin !~ '^(https://[a-z0-9.-]+(:[0-9]+)?|http://(localhost|127\.0\.0\.1)(:[0-9]+)?)$' then
    raise exception 'The site address must be an https origin, for example https://hiriza.netlify.app.' using errcode = 'GZ001';
  end if;
  if not (v_support ->> 'vault')::boolean then
    raise exception 'Supabase Vault is not available in this database.' using errcode = 'GZ001';
  end if;

  select * into c from hiriza_private.worker_config where id for update;
  v_secret_id := c.token_secret_id;
  if v_secret_id is null then
    v_secret_id := vault.create_secret(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
                                       'hiriza_worker_token', 'HIRIZA background worker token');
  elsif p_rotate_token then
    perform vault.update_secret(v_secret_id, replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''));
  end if;

  insert into hiriza_private.worker_config (id, supabase_url, app_origin, token_secret_id, enabled, configured_by, configured_at)
  values (true, v_url, v_origin, v_secret_id, true, auth.uid(), now())
  on conflict (id) do update
    set supabase_url = excluded.supabase_url, app_origin = excluded.app_origin,
        token_secret_id = excluded.token_secret_id, enabled = true,
        configured_by = excluded.configured_by, configured_at = excluded.configured_at;

  if (v_support ->> 'cron')::boolean and (v_support ->> 'net')::boolean then
    perform cron.schedule('hiriza-send-email', '* * * * *', 'select hiriza_private.run_worker(''send-email'')');
    perform cron.schedule('hiriza-send-webhooks', '* * * * *', 'select hiriza_private.run_worker(''send-webhooks'')');
  end if;
  if (v_support ->> 'cron')::boolean then
    perform cron.schedule('hiriza-job-lifecycle', '7 * * * *', 'select public.process_job_lifecycle()');
  end if;

  perform public.org_audit(null, 'admin.background_jobs_configured', 'worker_config', 'singleton',
    jsonb_build_object('supabase_url', v_url, 'app_origin', v_origin, 'token_rotated', coalesce(p_rotate_token, false)));
  return public.admin_background_jobs_status();
end $$;

create or replace function public.admin_disable_background_jobs()
returns jsonb language plpgsql security definer set search_path = public, hiriza_private as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  update hiriza_private.worker_config set enabled = false where id;
  if to_regprocedure('cron.unschedule(text)') is not null then
    if exists (select 1 from cron.job where jobname = 'hiriza-send-email') then perform cron.unschedule('hiriza-send-email'); end if;
    if exists (select 1 from cron.job where jobname = 'hiriza-send-webhooks') then perform cron.unschedule('hiriza-send-webhooks'); end if;
  end if;
  perform public.org_audit(null, 'admin.background_jobs_disabled', 'worker_config', 'singleton', '{}'::jsonb);
  return public.admin_background_jobs_status();
end $$;

create or replace function public.admin_background_jobs_status()
returns jsonb language plpgsql stable security definer set search_path = public, hiriza_private as $$
declare
  c hiriza_private.worker_config;
  v_jobs jsonb := '[]'::jsonb;
  v_support jsonb := public.background_jobs_supported();
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select * into c from hiriza_private.worker_config where id;
  if (v_support ->> 'cron')::boolean then
    execute $q$
      select coalesce(jsonb_agg(jsonb_build_object(
               'name', j.jobname, 'schedule', j.schedule, 'active', j.active,
               'last_status', r.status, 'last_run', r.start_time, 'last_message', left(r.return_message, 300))
             order by j.jobname), '[]'::jsonb)
        from cron.job j
        left join lateral (select d.status, d.start_time, d.return_message from cron.job_run_details d
                            where d.jobid = j.jobid order by d.start_time desc nulls last limit 1) r on true
       where j.jobname like 'hiriza-%'
    $q$ into v_jobs;
  end if;
  return jsonb_build_object(
    'supported', v_support,
    'configured', c.id is not null,
    'enabled', coalesce(c.enabled, false),
    'supabase_url', c.supabase_url,
    'app_origin', c.app_origin,
    'configured_at', c.configured_at,
    'jobs', v_jobs,
    'email', coalesce((select jsonb_object_agg(status, n) from (select status, count(*) n from public.email_outbox group by status) x), '{}'::jsonb),
    'webhooks', coalesce((select jsonb_object_agg(status, n) from (select status, count(*) n from public.webhook_deliveries group by status) x), '{}'::jsonb),
    'oldest_pending_email', (select min(created_at) from public.email_outbox where status in ('pending', 'sending')));
end $$;

-- 6. Late backlogs
create or replace function public.email_claim_batch(p_limit int default 20)
returns table (id bigint, to_email text, template text, subject text, body_text text,
               action_path text, action_label text, attempts int)
language plpgsql security definer set search_path = public as $$
begin
  -- Not sent within 7 days (for example while email was not configured): drop it rather
  -- than send a stale invitation or alert long after the event.
  update public.email_outbox o
     set status = 'dead', locked_at = null,
         last_error = left(coalesce(o.last_error || ' | ', '') || 'Not sent within 7 days; dropped as out of date.', 1000)
   where o.status = 'pending' and o.created_at < now() - interval '7 days';
  -- A row that was being sent when the worker stopped, and has no attempts left,
  -- goes to the dead letters instead of being reclaimed again and again.
  update public.email_outbox o
     set status = 'dead', locked_at = null,
         last_error = left(coalesce(o.last_error || ' | ', '') || 'Worker stopped while sending; no attempts left.', 1000)
   where o.status = 'sending' and o.locked_at < now() - interval '10 minutes' and o.attempts >= o.max_attempts;
  return query
    with due as (
      select o.id from public.email_outbox o
       where (o.status = 'pending' and o.next_attempt_at <= now())
          or (o.status = 'sending' and o.locked_at < now() - interval '10 minutes')
       order by o.next_attempt_at
       limit least(greatest(coalesce(p_limit, 20), 1), 100)
       for update skip locked
    )
    update public.email_outbox o
       set status = 'sending', locked_at = now(), attempts = o.attempts + 1
      from due where o.id = due.id
    returning o.id, o.to_email, o.template, o.subject, o.body_text, o.action_path, o.action_label, o.attempts;
end $$;

create or replace function public.webhook_claim_batch(p_limit int default 20)
returns table (id bigint, channel text, url text, secret text, event text, payload jsonb, attempts int)
language plpgsql security definer set search_path = public as $$
begin
  update public.webhook_deliveries d
     set status = 'dead', locked_at = null,
         last_error = left(coalesce(d.last_error || ' | ', '') || 'Not sent within 2 days; dropped as out of date.', 1000)
   where d.status = 'pending' and d.created_at < now() - interval '2 days';
  update public.webhook_deliveries d
     set status = 'dead', locked_at = null,
         last_error = left(coalesce(d.last_error || ' | ', '') || 'Worker stopped while sending; no attempts left.', 1000)
   where d.status = 'sending' and d.locked_at < now() - interval '10 minutes' and d.attempts >= d.max_attempts;
  return query
    with due as (
      select d.id from public.webhook_deliveries d
        join public.organization_webhooks w on w.id = d.webhook_id
       where ((d.status = 'pending' and d.next_attempt_at <= now())
           or (d.status = 'sending' and d.locked_at < now() - interval '10 minutes'))
         and (w.active or d.event = 'test')
       order by d.next_attempt_at
       limit least(greatest(coalesce(p_limit, 20), 1), 100)
       for update of d skip locked
    )
    update public.webhook_deliveries d
       set status = 'sending', locked_at = now(), attempts = d.attempts + 1
      from due, public.organization_webhooks w
     where d.id = due.id and w.id = d.webhook_id
    returning d.id, w.channel, w.url, w.secret, d.event, d.payload, d.attempts;
end $$;

-- The lifecycle sweep is scheduled here too when pg_cron is present, so it no longer
-- depends on what was installed when 0017 ran (same name, so this is idempotent).
do $$
begin
  if to_regprocedure('cron.schedule(text,text,text)') is not null then
    perform cron.schedule('hiriza-job-lifecycle', '7 * * * *', 'select public.process_job_lifecycle()');
  end if;
end $$;

-- Privileges
revoke execute on function
  public.background_jobs_supported(), public.worker_token_valid(text), public.hiriza_app_settings(),
  public.admin_configure_background_jobs(text, text, boolean), public.admin_disable_background_jobs(),
  public.admin_background_jobs_status()
  from public, anon, authenticated;
grant execute on function public.worker_token_valid(text), public.hiriza_app_settings() to service_role;
grant execute on function public.admin_configure_background_jobs(text, text, boolean),
  public.admin_disable_background_jobs(), public.admin_background_jobs_status() to authenticated;
