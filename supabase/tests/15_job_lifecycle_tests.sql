-- Phase 6: moderation and lifecycle. Runs after 14.
\set ON_ERROR_STOP on
reset role;
create temp table p6 (k text primary key, v uuid);
insert into p6 select 'job', id from public.test_jobs() where title = 'Field Service Technician';
insert into p6 select 'acme', id from public.organizations where slug = 'acme-robotics';
grant select, insert on p6 to authenticated;

-- Helper for the candidate's view: is this vacancy in search results?
create or replace function pg_temp.in_search(p_title text) returns boolean language sql as $$
  select exists (select 1 from public.search_jobs(p_title, null, null, null, null, null, 50, 0) where title = p_title)
$$;

-- T240: a draft is private, and submitting puts it in the queue without exposing it.
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert not pg_temp.in_search('Field Service Technician'), 'T240 FAILED: a draft is searchable';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000004';
do $$ begin
  begin
    perform public.company_submit_job((select v from p6 where k = 'job'));
    raise exception 'T240 FAILED: an analyst submitted a vacancy';
  exception when others then
    if sqlerrm like 'T240 FAILED%' then raise; end if;
    assert sqlerrm like '%does not allow%', 'T240 wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_job uuid := (select v from p6 where k = 'job');
begin
  -- Since 0028 a phone number is refused outright, so give the advert a warning-level
  -- item (an email address) to check that warnings travel into the moderation queue.
  perform public.company_upsert_job((select org_id from public.test_jobs() where id = v_job), v_job,
    '{"working_conditions": "Questions about the site? Write to sitelead@acme-robotics.test."}'::jsonb);
  perform public.company_submit_job(v_job);
  assert (select status from public.test_jobs() where id = v_job) = 'pending_review', 'T240 pending';
  begin
    perform public.company_submit_job(v_job);
    raise exception 'T240 FAILED: submitted twice';
  exception when others then
    if sqlerrm like 'T240 FAILED%' then raise; end if;
    assert sqlerrm like '%already waiting%', 'T240 wrong twice error: ' || sqlerrm;
  end;
  -- Publishing directly is impossible from every state a company controls.
  begin
    perform public.company_set_job_status(v_job, 'published');
    raise exception 'T240 FAILED: published a pending vacancy';
  exception when others then if sqlerrm like 'T240 FAILED%' then raise; end if;
  end;
end $$;

set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert not pg_temp.in_search('Field Service Technician'), 'T240 FAILED: a pending vacancy is searchable';
  begin
    perform 1 from public.jobs where title = 'Field Service Technician';
    raise exception 'T240 FAILED: a pending vacancy row is readable by a candidate';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.get_job((select v from p6 where k = 'job'));
    raise exception 'T240 FAILED: a pending advert opened';
  exception when others then if sqlerrm like 'T240 FAILED%' then raise; end if;
  end;
end $$;

-- T241: the moderator's queue, flags first; a rejection needs a reason and reaches the team.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$
declare
  v_job uuid := (select v from p6 where k = 'job');
  r record;
  d jsonb;
begin
  select * into r from public.admin_list_jobs_for_review('pending_review') where job_id = v_job;
  assert r.job_id is not null, 'T241 in the queue';
  assert jsonb_array_length(r.risk_flags) = 1, 'T241 the email-address warning travels with it';
  assert not r.previously_approved, 'T241 a new vacancy';
  d := public.admin_get_job_for_review(v_job);
  assert (d -> 'job' ->> 'title') = 'Field Service Technician', 'T241 detail';
  assert not (d -> 'job' ? 'approved_content_hash'), 'T241 internal hash not exposed';
  begin
    perform public.admin_review_job(v_job, false, '  ');
    raise exception 'T241 FAILED: rejected without a reason';
  exception when others then if sqlerrm like 'T241 FAILED%' then raise; end if;
  end;
  perform public.admin_review_job(v_job, false, 'Remove the email address; candidates apply through Hiriza.');
  assert (select status from public.test_jobs() where id = v_job) = 'rejected', 'T241 rejected';
end $$;

reset role;
do $$
declare v_job uuid := (select v from p6 where k = 'job');
begin
  assert (select count(*) from public.notifications where kind = 'job_submitted') >= 1, 'T241 admins notified of submission';
  assert (select count(*) from public.notifications where kind = 'job_rejected' and entity_id = v_job::text) >= 1,
    'T241 team notified of rejection';
  assert (select count(*) from public.audit_logs where action = 'job.rejected' and entity_id = v_job::text) = 1, 'T241 audited';
end $$;

-- T242: the company sees the reason, fixes the advert, withdraws, and resubmits.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select v from p6 where k = 'acme');
  v_job uuid := (select v from p6 where k = 'job');
  r record;
begin
  select * into r from public.company_list_jobs(v_org, null) where job_id = v_job;
  assert r.status = 'rejected' and r.review_note like 'Remove the email address%', 'T242 reason visible';
  perform public.company_upsert_job(v_org, v_job, '{"working_conditions": "Outdoor work in fields; safety equipment provided."}'::jsonb);
  assert (select jsonb_array_length(risk_flags) from public.test_job_row(v_job)) = 0, 'T242 flag cleared by the fix';
  assert (select status from public.test_jobs() where id = v_job) = 'rejected', 'T242 editing does not resubmit by itself';
  perform public.company_submit_job(v_job);
  perform public.company_withdraw_job(v_job);
  assert (select status from public.test_jobs() where id = v_job) = 'draft', 'T242 withdrawn to draft';
  perform public.company_submit_job(v_job);
  assert (select status from public.test_jobs() where id = v_job) = 'pending_review', 'T242 resubmitted';
end $$;

-- T243: approval publishes it for 45 days, and candidates can now find it.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$ begin perform public.admin_review_job((select v from p6 where k = 'job'), true, 'Looks good.'); end $$;
reset role;
do $$
declare j public.jobs;
begin
  select * into j from public.test_job_row((select v from p6 where k = 'job'));
  assert j.status = 'published', 'T243 published';
  assert j.expires_at between now() + interval '44 days 23 hours' and now() + interval '45 days 1 minute', 'T243 45 days';
  assert j.approved_content_hash = public.job_content_hash(j), 'T243 fingerprint stored';
end $$;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert pg_temp.in_search('Field Service Technician'), 'T243 searchable once approved';
end $$;

-- T244: a small edit keeps it live; a material edit takes it offline for review again.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_org uuid := (select v from p6 where k = 'acme'); v_job uuid := (select v from p6 where k = 'job');
begin
  perform public.company_upsert_job(v_org, v_job,
    jsonb_build_object('openings', 4, 'application_deadline', (current_date + 40)::text, 'salary_is_public', false));
  assert (select status from public.test_jobs() where id = v_job) = 'published', 'T244 small edit stays live';
  perform public.company_upsert_job(v_org, v_job, '{"salary_max": 520000}'::jsonb);
  assert (select status from public.test_jobs() where id = v_job) = 'pending_review', 'T244 pay change goes back to review';
end $$;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert not pg_temp.in_search('Field Service Technician'), 'T244 FAILED: an unreviewed edit is public';
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$
declare r record;
begin
  select * into r from public.admin_list_jobs_for_review('pending_review') where job_id = (select v from p6 where k = 'job');
  assert r.previously_approved, 'T244 the moderator sees it was live before';
  assert (public.admin_get_job_for_review((select v from p6 where k = 'job')) ->> 'changed_since_approval')::boolean,
    'T244 changed since approval';
  perform public.admin_review_job((select v from p6 where k = 'job'), true, null);
end $$;

-- T245: pause hides it, resume restores it, close is final.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_job uuid := (select v from p6 where k = 'job');
begin
  perform public.company_set_job_status(v_job, 'paused');
end $$;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin assert not pg_temp.in_search('Field Service Technician'), 'T245 paused is hidden'; end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_job uuid := (select v from p6 where k = 'job');
begin
  perform public.company_set_job_status(v_job, 'published');
  assert (select status from public.test_jobs() where id = v_job) = 'published', 'T245 resumed without review';
end $$;

-- T246: the clock. Day 35 sends one reminder; day 45 expires, even before the sweep runs.
reset role;
update public.jobs set expires_at = now() + interval '9 days' where id = (select v from p6 where k = 'job');
do $$
declare r jsonb;
begin
  r := public.process_job_lifecycle();
  assert (r ->> 'reminded')::int >= 1, 'T246 reminder sent';
  r := public.process_job_lifecycle();
  assert (r ->> 'reminded')::int = 0, 'T246 FAILED: reminder sent twice';
  assert (select count(*) from public.notifications where kind = 'job_expiring'
           and entity_id = (select v from p6 where k = 'job')::text) >= 1, 'T246 reminder notification';
end $$;

-- Early renewal is offered inside the last 10 days.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_until timestamptz;
begin
  v_until := public.company_renew_job((select v from p6 where k = 'job'));
  assert v_until > now() + interval '44 days', 'T246 renewed early';
  begin
    perform public.company_renew_job((select v from p6 where k = 'job'));
    raise exception 'T246 FAILED: renewed with 45 days left';
  exception when others then
    if sqlerrm like 'T246 FAILED%' then raise; end if;
    assert sqlerrm like '%last 10 days%', 'T246 wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
update public.jobs set expires_at = now() - interval '1 minute' where id = (select v from p6 where k = 'job');
-- Before any sweep: still 'published' in the table, but no longer exposed.
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert not pg_temp.in_search('Field Service Technician'), 'T246 FAILED: an expired vacancy is searchable before the sweep';
  begin
    perform public.get_job((select v from p6 where k = 'job'));
    raise exception 'T246 FAILED: an expired advert opened';
  exception when others then if sqlerrm like 'T246 FAILED%' then raise; end if;
  end;
end $$;
reset role;
do $$
declare r jsonb;
begin
  r := public.process_job_lifecycle();
  assert (r ->> 'expired')::int = 1, 'T246 expired by the sweep';
  assert (select status from public.test_jobs() where id = (select v from p6 where k = 'job')) = 'expired', 'T246 status';
  assert (select count(*) from public.job_status_history where job_id = (select v from p6 where k = 'job')
           and to_status = 'expired' and actor_side = 'system') = 1, 'T246 history says the system did it';
end $$;

-- T247: renewal after expiry; a material edit to an expired vacancy goes to review instead.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_job uuid := (select v from p6 where k = 'job');
begin
  perform public.company_renew_job(v_job);
  assert (select status from public.test_jobs() where id = v_job) = 'published', 'T247 renewed back to live';
  assert (select renewal_count from public.test_job_row(v_job)) = 2, 'T247 renewal counted';
end $$;
reset role;
update public.jobs set expires_at = now() - interval '1 minute' where id = (select v from p6 where k = 'job');
select public.process_job_lifecycle();
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_org uuid := (select v from p6 where k = 'acme'); v_job uuid := (select v from p6 where k = 'job');
begin
  perform public.company_upsert_job(v_org, v_job, '{"title": "Senior Field Service Technician"}'::jsonb);
  assert (select status from public.test_jobs() where id = v_job) = 'pending_review', 'T247 edited expired job goes to review';
  begin
    perform public.company_renew_job(v_job);
    raise exception 'T247 FAILED: renewed a changed vacancy';
  exception when others then if sqlerrm like 'T247 FAILED%' then raise; end if;
  end;
end $$;

-- T248: screening questions are approved content.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$ begin perform public.admin_review_job((select v from p6 where k = 'job'), true, null); end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_job uuid := (select v from p6 where k = 'job');
begin
  perform public.company_set_screening_questions(v_job, jsonb_build_array(
    jsonb_build_object('prompt', 'Do you hold a two-wheeler licence?', 'kind', 'yes_no')));
  assert (select status from public.test_jobs() where id = v_job) = 'pending_review', 'T248 new questions need review';
end $$;

-- T248b: application deadline automatically closes a published vacancy (independent fixture).
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select v from p6 where k = 'acme');
  v_job uuid;
begin
  v_job := public.company_upsert_job(v_org, null, jsonb_build_object(
    'title', 'MVP deadline closure check',
    'description', 'A test vacancy to verify automatic closure after the application deadline.',
    'category', 'manufacturing', 'employment_type', 'full_time', 'work_arrangement', 'on_site',
    'experience_level', 'entry', 'location_city', 'Nashik', 'location_state', 'Maharashtra',
    'location_country', 'India', 'openings', 1,
    'application_deadline', (current_date + 1)::text,
    'working_conditions', 'Automated lifecycle regression test.'));
  insert into p6 values ('deadline_job', v_job);
  perform public.company_submit_job(v_job);
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$ begin perform public.admin_review_job((select v from p6 where k = 'deadline_job'), true, 'Approved for lifecycle test.'); end $$;
reset role;
update public.jobs set application_deadline = current_date - 1
 where id = (select v from p6 where k = 'deadline_job');
do $$
declare r jsonb; v_job uuid := (select v from p6 where k = 'deadline_job');
begin
  r := public.process_job_lifecycle();
  assert (r ->> 'deadline_closed')::int >= 1, 'T248b deadline closure counter';
  assert (select status from public.test_jobs() where id = v_job) = 'closed', 'T248b deadline passed closes the job';
  assert (select closed_at is not null from public.test_jobs() where id = v_job), 'T248b closed timestamp set';
  assert (select count(*) from public.job_status_history where job_id = v_job and to_status = 'closed' and actor_side = 'system') = 1,
    'T248b closure recorded as system action';
  assert (select count(*) from public.notifications where kind = 'job_closed' and entity_id = v_job::text) >= 1,
    'T248b company notified';
  assert (select count(*) from public.audit_logs where action = 'job.deadline_closed' and entity_id = v_job::text) = 1,
    'T248b closure audited';
  r := public.process_job_lifecycle();
  assert (r ->> 'deadline_closed')::int = 0, 'T248b repeated sweep is idempotent';
end $$;

-- T249: close is final, history is private, moderation is admin-only, the sweep is not a client call.
-- (T248b above ran with the administrator's identity; act as Acme's recruiter again.)
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_job uuid := (select v from p6 where k = 'job');
begin
  perform public.company_set_job_status(v_job, 'closed');
  begin
    perform public.company_set_job_status(v_job, 'published');
    raise exception 'T249 FAILED: reopened a closed vacancy';
  exception when others then
    if sqlerrm like 'T249 FAILED%' then raise; end if;
    assert sqlerrm like '%Duplicate it instead%', 'T249 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.company_upsert_job((select v from p6 where k = 'acme'), v_job, '{"openings": 1}'::jsonb);
    raise exception 'T249 FAILED: edited a closed vacancy';
  exception when others then if sqlerrm like 'T249 FAILED%' then raise; end if;
  end;
  assert (select count(*) from public.company_job_history(v_job) where actor_name = 'Hiriza moderator') >= 3,
    'T249 the moderator appears as Hiriza, not by name';
  begin
    perform public.admin_review_job(v_job, true, null);
    raise exception 'T249 FAILED: a company used moderation';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T249 FAILED%' then raise; end if;
  end;
  begin
    perform public.process_job_lifecycle();
    raise exception 'T249 FAILED: a client ran the sweep';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T249 FAILED%' then raise; end if;
  end;
end $$;

-- Duplicating keeps every Phase 5 field and none of the review state.
do $$
declare v_new uuid; j public.jobs;
begin
  v_new := public.company_duplicate_job((select v from p6 where k = 'job'));
  select * into j from public.test_job_row(v_new);
  assert j.status = 'draft' and j.category = 'manufacturing' and j.education_level = 'diploma', 'T249 copy keeps fields';
  assert j.approved_at is null and j.expires_at is null and j.renewal_count = 0, 'T249 copy has no review state';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$ begin
  assert (select count(*) from public.job_status_history
           where job_id = (select v from p6 where k = 'job')) = 0, 'T249 FAILED: another company read the history';
  begin
    perform public.company_job_history((select v from p6 where k = 'job'));
    raise exception 'T249 FAILED: history function served another company';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T249 FAILED%' then raise; end if;
  end;
end $$;

reset role;
\echo 'ALL JOB LIFECYCLE TESTS PASSED'
