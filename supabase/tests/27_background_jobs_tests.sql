-- Migration 0033: background jobs turned on from Admin > Settings, worker tokens,
-- site origin for Edge Functions, and late-backlog expiry.
\set ON_ERROR_STOP on
reset role;

-- J1: nobody but an administrator can see or change the background-job settings.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$ begin
  begin
    perform public.admin_background_jobs_status();
    raise exception 'J1 FAILED: company owner read job status';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_configure_background_jobs('https://evil.supabase.co', 'https://evil.test');
    raise exception 'J1 FAILED: company owner configured jobs';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from hiriza_private.worker_config;
    raise exception 'J1 FAILED: private schema readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.worker_token_valid('x');
    raise exception 'J1 FAILED: client checked a worker token';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.hiriza_app_settings();
    raise exception 'J1 FAILED: client read app settings';
  exception when insufficient_privilege then null;
  end;
  begin
    perform hiriza_private.run_worker('send-email');
    raise exception 'J1 FAILED: client triggered a worker';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;
set role anon;
do $$ begin
  begin
    perform public.admin_background_jobs_status();
    raise exception 'J1 FAILED: visitor read job status';
  exception when insufficient_privilege then null;
  end;
end $$;

-- J2: an administrator sees the state, and bad addresses are refused.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$
declare s jsonb;
begin
  s := public.admin_background_jobs_status();
  assert not (s ->> 'configured')::boolean, 'J2 not configured yet';
  assert (s -> 'supported' ->> 'cron')::boolean and (s -> 'supported' ->> 'net')::boolean, 'J2 extensions detected';
  begin
    perform public.admin_configure_background_jobs('http://abcd.supabase.co', 'https://hiriza.example.com');
    raise exception 'J2 FAILED: http project URL accepted';
  exception when others then if sqlerrm like 'J2 FAILED%' then raise; end if;
  end;
  begin
    perform public.admin_configure_background_jobs('https://abcd.supabase.co/functions/v1', 'https://hiriza.example.com');
    raise exception 'J2 FAILED: URL with a path accepted';
  exception when others then if sqlerrm like 'J2 FAILED%' then raise; end if;
  end;
  begin
    perform public.admin_configure_background_jobs('https://abcd.supabase.co', 'javascript:alert(1)');
    raise exception 'J2 FAILED: bad origin accepted';
  exception when others then if sqlerrm like 'J2 FAILED%' then raise; end if;
  end;
  begin
    perform public.admin_configure_background_jobs('https://abcd.supabase.co', 'http://hiriza.example.com');
    raise exception 'J2 FAILED: plain-http public origin accepted';
  exception when others then if sqlerrm like 'J2 FAILED%' then raise; end if;
  end;

  -- J3: turning the jobs on schedules all three and stores the token in Vault.
  s := public.admin_configure_background_jobs('https://AbCd1234.supabase.co/', 'https://Hiriza.Example.com/');
  assert (s ->> 'configured')::boolean and (s ->> 'enabled')::boolean, 'J3 configured';
  assert s ->> 'supabase_url' = 'https://abcd1234.supabase.co' and s ->> 'app_origin' = 'https://hiriza.example.com', 'J3 normalised';
  assert (select count(*) from jsonb_array_elements(s -> 'jobs') j
           where j ->> 'name' in ('hiriza-send-email', 'hiriza-send-webhooks', 'hiriza-job-lifecycle')) = 3,
    'J3 three jobs scheduled: ' || (s -> 'jobs')::text;
end $$;

reset role;
do $$
declare v_token text;
begin
  assert (select count(*) from vault.secrets where name = 'hiriza_worker_token') = 1, 'J3 token in Vault';
  v_token := hiriza_private.worker_token();
  assert char_length(v_token) = 64, 'J3 token is 64 characters';
  assert (select command from cron.job where jobname = 'hiriza-send-email') not like '%' || v_token || '%',
    'J3 FAILED: token written into the cron command';
  assert not exists (select 1 from public.audit_logs where details::text like '%' || v_token || '%'),
    'J3 FAILED: token in the audit log';
  assert exists (select 1 from public.audit_logs where action = 'admin.background_jobs_configured'), 'J3 audited';
  create temp table j_token as select v_token as t;
  grant select on j_token to service_role;
end $$;

-- J4: the Edge Functions (service role) can check a token and read the site origin.
set role service_role;
do $$ begin
  assert public.worker_token_valid((select t from j_token)), 'J4 right token accepted';
  assert not public.worker_token_valid((select t from j_token) || 'x'), 'J4 wrong token refused';
  assert not public.worker_token_valid(left((select t from j_token), 20)), 'J4 short token refused';
  assert not public.worker_token_valid(null), 'J4 missing token refused';
  assert public.hiriza_app_settings() ->> 'app_origin' = 'https://hiriza.example.com', 'J4 origin for CORS and links';
end $$;

-- J5: the scheduled job posts to the sender only when there is work, with the token.
reset role;
update public.email_outbox set status = 'sent', sent_at = now() where status in ('pending', 'sending');
delete from net.http_request_queue;
do $$
declare v_cmd text := (select command from cron.job where jobname = 'hiriza-send-email');
begin
  execute v_cmd;
  assert not exists (select 1 from net.http_request_queue), 'J5 FAILED: called with nothing to send';
  perform public.enqueue_email(null, 'j5@test.dev', 'notification', 'J5', 'Body', null, null, null, null, 'J5');
  execute v_cmd;
  assert (select count(*) from net.http_request_queue) = 1, 'J5 one call when an email is due';
  assert (select url from net.http_request_queue) = 'https://abcd1234.supabase.co/functions/v1/send-email', 'J5 URL';
  assert (select headers ->> 'Authorization' from net.http_request_queue) = 'Bearer ' || (select t from j_token), 'J5 bearer token';
end $$;

-- J6: rotating the token invalidates the old one.
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
select public.admin_configure_background_jobs('https://abcd1234.supabase.co', 'https://hiriza.example.com', true);
reset role;
set role service_role;
do $$ begin
  assert not public.worker_token_valid((select t from j_token)), 'J6 FAILED: old token still valid';
end $$;
reset role;
do $$ begin
  assert public.worker_token_valid(hiriza_private.worker_token()), 'J6 new token valid';
  assert (select count(*) from vault.secrets where name = 'hiriza_worker_token') = 1, 'J6 still one secret';
end $$;

-- J7: switching off removes the sender jobs, keeps the lifecycle sweep, and stops calls.
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$
declare s jsonb;
begin
  s := public.admin_disable_background_jobs();
  assert not (s ->> 'enabled')::boolean, 'J7 disabled';
  assert not exists (select 1 from jsonb_array_elements(s -> 'jobs') j where j ->> 'name' like 'hiriza-send-%'), 'J7 senders unscheduled';
  assert exists (select 1 from jsonb_array_elements(s -> 'jobs') j where j ->> 'name' = 'hiriza-job-lifecycle'), 'J7 lifecycle kept';
end $$;
reset role;
delete from net.http_request_queue;
do $$ begin
  assert hiriza_private.run_worker('send-email') is null, 'J7 no call while disabled';
  assert not exists (select 1 from net.http_request_queue), 'J7 FAILED: called while disabled';
  begin
    perform hiriza_private.run_worker('anything');
    raise exception 'J7 FAILED: unknown worker accepted';
  exception when others then if sqlerrm like 'J7 FAILED%' then raise; end if;
  end;
end $$;

-- J8: a backlog that waited too long is dropped, not sent late.
insert into public.email_outbox (to_email, template, subject, body_text, created_at, next_attempt_at)
values ('j8-old@test.dev', 'notification', 'Old', 'Body', now() - interval '8 days', now() - interval '8 days'),
       ('j8-new@test.dev', 'notification', 'New', 'Body', now() - interval '1 day', now() - interval '1 day');
set role service_role;
do $$
declare v_claimed text[];
begin
  select array_agg(to_email) into v_claimed from public.email_claim_batch(100);
  assert 'j8-new@test.dev' = any (v_claimed), 'J8 recent email still sent';
  assert not ('j8-old@test.dev' = any (v_claimed)), 'J8 FAILED: week-old email sent';
end $$;
reset role;
do $$ begin
  assert (select status from public.email_outbox where to_email = 'j8-old@test.dev') = 'dead', 'J8 old email dead';
  assert (select last_error from public.email_outbox where to_email = 'j8-old@test.dev') like '%7 days%', 'J8 reason recorded';
end $$;

-- J8b: the scheduled step expires old backlog even when the sender never claims it
-- (for example while email is not configured), so the minute job stops calling.
reset role;
update public.email_outbox set status = 'sent', sent_at = now() where status in ('pending', 'sending');
insert into public.email_outbox (to_email, template, subject, body_text, created_at, next_attempt_at)
values ('j8b-old@test.dev', 'notification', 'Old', 'Body', now() - interval '9 days', now() - interval '9 days');
update hiriza_private.worker_config set enabled = true;
delete from net.http_request_queue;
do $$ begin
  assert hiriza_private.run_worker('send-email') is null, 'J8b no call: only stale work';
  assert not exists (select 1 from net.http_request_queue), 'J8b FAILED: called for stale work';
  assert (select status from public.email_outbox where to_email = 'j8b-old@test.dev') = 'dead', 'J8b stale email expired';
end $$;
update hiriza_private.worker_config set enabled = false;

-- J9: turning the jobs back on reuses the same Vault secret.
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
select public.admin_configure_background_jobs('https://abcd1234.supabase.co', 'https://hiriza.example.com');
reset role;
do $$ begin
  assert (select count(*) from vault.secrets where name = 'hiriza_worker_token') = 1, 'J9 no duplicate secret';
  assert (select count(*) from cron.job where jobname like 'hiriza-%') = 3, 'J9 three jobs again';
end $$;

\echo 'ALL BACKGROUND JOB TESTS PASSED'
