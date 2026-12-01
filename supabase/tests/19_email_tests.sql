-- Phase 10: notifications and emails. Runs after 18.
\set ON_ERROR_STOP on
reset role;

-- T280: the events of the earlier suites queued the right emails, once each.
do $$ begin
  assert exists (select 1 from public.email_outbox where template = 'company_welcome' and to_email = 'hana@nova.test'), 'T280 welcome';
  assert exists (select 1 from public.email_outbox where template = 'verification_submitted'), 'T280 verification submitted';
  assert exists (select 1 from public.email_outbox where template = 'notification' and subject like '%is verified'), 'T280 verified';
  assert exists (select 1 from public.email_outbox where template = 'notification' and subject like 'Verification needs attention%'), 'T280 rejected';
  assert exists (select 1 from public.email_outbox where template = 'job_submitted'), 'T280 job submitted';
  assert exists (select 1 from public.email_outbox where subject like 'Vacancy approved:%'), 'T280 job approved';
  assert exists (select 1 from public.email_outbox where subject like 'Vacancy needs changes:%'), 'T280 job rejected';
  assert exists (select 1 from public.email_outbox where template = 'team_invitation' and to_email = 'raj@nova.test'
                  and body_text like '%earlier link no longer works%'), 'T280 resend email';
  assert exists (select 1 from public.email_outbox where template = 'team_invitation' and to_email = 'gita@nova.test'), 'T280 invite';
  -- Dedupe: the same logical email is queued once.
  perform public.enqueue_email(null, 'x@test.dev', 'notification', 'S', 'B', null, null, null, null, 'T280-dedupe');
  perform public.enqueue_email(null, 'x@test.dev', 'notification', 'S', 'B', null, null, null, null, 'T280-dedupe');
  assert (select count(*) from public.email_outbox where dedupe_key = 'T280-dedupe') = 1, 'T280 FAILED: duplicate queued';
  -- A bad address never breaks the change that triggered it.
  assert public.enqueue_email(null, 'not-an-email', 'notification', 'S', 'B') is null, 'T280 bad address skipped';
  -- Administrator notices stay in-app.
  assert not exists (select 1 from public.email_outbox o join public.user_roles r on r.user_id = o.to_user
                      where r.role = 'admin' and o.kind = 'job_submitted'), 'T280 FAILED: admins emailed every submission';
end $$;

-- T281: the email switch is honoured; security alerts ignore it.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
select public.set_my_notification_preference('jobs', true, false);
reset role;
do $$
declare v_ben uuid := 'bbbbbbbb-0000-0000-0000-000000000002';
        v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
        v_before int;
begin
  select count(*) into v_before from public.email_outbox where to_user = v_ben;
  perform public.push_notification(v_ben, 'job_closed', 'Vacancy closed: X', 'Closed.', '/company/jobs', null, null, v_org);
  assert (select count(*) from public.email_outbox where to_user = v_ben) = v_before, 'T281 FAILED: muted email sent';
  assert exists (select 1 from public.notifications where user_id = v_ben and title = 'Vacancy closed: X'), 'T281 in-app still on';
  perform public.push_notification(v_ben, 'security_alert', 'Security T281', 'x', null, null, null, v_org);
  assert (select count(*) from public.email_outbox where to_user = v_ben) = v_before + 1, 'T281 security email always sent';
end $$;

-- T282: clients cannot see or drive the outbox.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$ begin
  begin
    perform 1 from public.email_outbox limit 1;
    raise exception 'T282 FAILED: outbox readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.email_claim_batch(5);
    raise exception 'T282 FAILED: client claimed emails';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.email_mark_sent(1, 'x');
    raise exception 'T282 FAILED: client marked sent';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.enqueue_email(null, 'a@b.co', 'notification', 'S', 'B');
    raise exception 'T282 FAILED: client queued email';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_email_outbox_summary();
    raise exception 'T282 FAILED: company read the summary';
  exception when insufficient_privilege then null;
  end;
end $$;

-- T283: the worker cycle, retries and dead letters.
reset role;
update public.email_outbox set status = 'sent', sent_at = now();   -- start from a clean queue
select public.enqueue_email(null, 'w1@test.dev', 'notification', 'W1', 'B', null, null, null, null, 'T283-1');
select public.enqueue_email(null, 'w2@test.dev', 'notification', 'W2', 'B', null, null, null, null, 'T283-2');
select public.enqueue_email(null, 'w3@test.dev', 'notification', 'W3', 'B', null, null, null, null, 'T283-3');
create temp table p10 (k text primary key, v bigint);
insert into p10 select 'w' || right(dedupe_key, 1), id from public.email_outbox where dedupe_key like 'T283-%';
grant select on p10 to service_role, authenticated;

set role service_role;
do $$
declare n int;
begin
  select count(*) into n from public.email_claim_batch(10);
  assert n = 3, 'T283 claimed ' || n;
  assert (select count(*) from public.email_claim_batch(10)) = 0, 'T283 FAILED: claimed twice';
  perform public.email_mark_sent((select v from p10 where k = 'w1'), 're_123');
  assert public.email_mark_failed((select v from p10 where k = 'w2'), 'HTTP 503', true) = 'pending', 'T283 retry scheduled';
  assert public.email_mark_failed((select v from p10 where k = 'w3'), 'HTTP 422 invalid to', false) = 'dead', 'T283 permanent failure';
  assert (select count(*) from public.email_claim_batch(10)) = 0, 'T283 FAILED: retried before backoff';
end $$;

reset role;
do $$ begin
  assert (select status from public.email_outbox where id = (select v from p10 where k = 'w1')) = 'sent', 'T283 sent';
  assert (select provider_message_id from public.email_outbox where id = (select v from p10 where k = 'w1')) = 're_123', 'T283 provider id';
  assert (select next_attempt_at from public.email_outbox where id = (select v from p10 where k = 'w2'))
         between now() + interval '50 seconds' and now() + interval '70 seconds', 'T283 one-minute backoff';
  assert public.email_backoff(2) = interval '5 minutes' and public.email_backoff(9) = interval '6 hours', 'T283 backoff table';
end $$;
-- Due again; and the last allowed attempt goes to the dead letters.
update public.email_outbox set next_attempt_at = now() - interval '1 second', attempts = 5
 where id = (select v from p10 where k = 'w2');

set role service_role;
do $$ begin
  assert (select count(*) from public.email_claim_batch(10)) = 1, 'T283 due row claimed';
  assert public.email_mark_failed((select v from p10 where k = 'w2'), 'timeout', true) = 'dead', 'T283 dead after max attempts';
end $$;

-- A worker that crashed mid-send leaves a stale lock, which is reclaimed.
reset role;
select public.enqueue_email(null, 'w4@test.dev', 'notification', 'W4', 'B', null, null, null, null, 'T283-4');
insert into p10 select 'w4', id from public.email_outbox where dedupe_key = 'T283-4';
update public.email_outbox set status = 'sending', locked_at = now() - interval '11 minutes', attempts = 1
 where dedupe_key = 'T283-4';
set role service_role;
do $$ begin
  assert (select attempts from public.email_claim_batch(10) where id = (select v from p10 where k = 'w4')) = 2, 'T283 stale lock reclaimed';
end $$;

-- An administrator can see failures and requeue a dead email.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$ begin
  assert (public.admin_email_outbox_summary() -> 'counts' ->> 'dead')::int >= 2, 'T283 summary counts dead';
  perform public.admin_retry_email((select v from p10 where k = 'w3'));
  begin
    perform public.admin_retry_email((select v from p10 where k = 'w1'));
    raise exception 'T283 FAILED: requeued a sent email';
  exception when others then if sqlerrm like 'T283 FAILED%' then raise; end if;
  end;
end $$;
reset role;
do $$ begin
  assert (select status from public.email_outbox where id = (select v from p10 where k = 'w3')) = 'pending', 'T283 requeued';
end $$;

-- T284: a role change alerts the person affected, in the app and by email.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
select public.org_set_member_role((select id from public.organizations where slug = 'acme-robotics'),
                                  'bbbbbbbb-0000-0000-0000-000000000002', 'hiring_manager');
reset role;
do $$ begin
  assert exists (select 1 from public.notifications where user_id = 'bbbbbbbb-0000-0000-0000-000000000002'
                  and kind = 'security_alert' and body like '%from recruiter to hiring manager%'), 'T284 in-app alert';
  assert exists (select 1 from public.email_outbox where to_user = 'bbbbbbbb-0000-0000-0000-000000000002'
                  and template = 'security_alert' and body_text like '%from recruiter to hiring manager%'), 'T284 email alert';
end $$;

-- T285: a password change on a work account alerts; a job seeker's does not (Student Side unchanged).
do $$
declare v_before int;
begin
  update auth.users set encrypted_password = 'changed-1' where id = 'bbbbbbbb-0000-0000-0000-000000000004';
  assert exists (select 1 from public.email_outbox where to_user = 'bbbbbbbb-0000-0000-0000-000000000004'
                  and subject = 'Your Hiriza password was changed'), 'T285 work account alerted';
  select count(*) into v_before from public.email_outbox where to_user = 'aaaaaaaa-0000-0000-0000-000000000001';
  update auth.users set encrypted_password = 'changed-2' where id = 'aaaaaaaa-0000-0000-0000-000000000001';
  assert (select count(*) from public.email_outbox where to_user = 'aaaaaaaa-0000-0000-0000-000000000001') = v_before,
    'T285 FAILED: job seeker emailed';
end $$;

\echo 'ALL NOTIFICATION AND EMAIL TESTS PASSED'
