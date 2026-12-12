-- Migrations 0024-0027: small fixes, suggested interview times, automatic rejection,
-- team-chat webhooks. Runs last, under Supabase's default grants.
\set ON_ERROR_STOP on
reset role;

create temp table n (k text primary key, v text);
grant select, insert on n to anon, authenticated, service_role;
insert into n select 'kiran', id::text from public.organizations where slug = 'kiran-bakes';
insert into n select 'acme', id::text from public.organizations where slug = 'acme-robotics';

-- W1: webhook destinations are validated and their URLs never leave the database.
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select v::uuid from n where k = 'kiran'); r jsonb; bad text;
begin
  foreach bad in array array[
    'http://hooks.slack.com/services/T0/B0/xyz',            -- not https
    'https://hooks.slack.com.evil.test/services/T0/B0/x',   -- look-alike host
    'https://hooks.slack.com/triggers/T0/123/abc',          -- workflow trigger, other payload
    'https://hooks.slack.com:8443/services/T0/B0/x'] loop   -- odd port
    begin
      perform public.company_save_webhook(v_org, null, 'slack', 'Bad', bad, array['application_received']);
      raise exception 'W1 FAILED: accepted %', bad;
    exception when others then if sqlerrm like 'W1 FAILED%' then raise; end if;
    end;
  end loop;
  foreach bad in array array['https://10.0.0.5/hook', 'https://localhost/hook', 'https://intranet/hook',
                             'https://metadata.internal/x', 'https://abc.supabase.co/functions/v1/x'] loop
    begin
      perform public.company_save_webhook(v_org, null, 'generic', 'Bad', bad, array['job_closed']);
      raise exception 'W1 FAILED: accepted %', bad;
    exception when others then if sqlerrm like 'W1 FAILED%' then raise; end if;
    end;
  end loop;
  begin
    perform public.company_save_webhook(v_org, null, 'teams', 'Bad', 'https://evil.test/webhook', array['job_closed']);
    raise exception 'W1 FAILED: teams on another host';
  exception when others then if sqlerrm like 'W1 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_save_webhook(v_org, null, 'slack', 'Bad',
      'https://hooks.slack.com/services/T0/B0/x', array['everything']);
    raise exception 'W1 FAILED: unknown event';
  exception when others then if sqlerrm like 'W1 FAILED%' then raise; end if;
  end;

  r := public.company_save_webhook(v_org, null, 'slack', 'Hiring channel',
         'https://hooks.slack.com/services/T000/B000/SECRETTOKEN1234', public.webhook_events());
  insert into n values ('slack', r ->> 'webhook_id');
  assert r ->> 'secret' is null, 'W1 slack has no signing secret';
  r := public.company_save_webhook(v_org, null, 'teams', 'Teams',
         'https://prod-12.westeurope.logic.azure.com:443/workflows/abc/triggers/manual/paths/invoke?sig=XYZ',
         array['interview_response']);
  insert into n values ('teams', r ->> 'webhook_id');
  r := public.company_save_webhook(v_org, null, 'generic', 'ATS bridge', 'https://hooks.example.com/hiriza',
         array['application_received', 'job_closed']);
  insert into n values ('generic', r ->> 'webhook_id');
  assert r ->> 'secret' like 'whsec_%' and char_length(r ->> 'secret') = 70, 'W1 generic secret shown once';
  assert (select count(*) from public.company_list_webhooks(v_org)) = 3, 'W1 listed';
  assert not exists (select 1 from public.company_list_webhooks(v_org) where url_hint like '%SECRETTOKEN%'),
    'W1 FAILED: list shows the Slack token';
  begin
    perform url from public.organization_webhooks limit 1;
    raise exception 'W1 FAILED: table readable';
  exception when insufficient_privilege then null;
  end;
end $$;

-- W2: other organizations, narrower roles and candidates cannot see or change them.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$ begin
  begin
    perform public.company_list_webhooks((select v::uuid from n where k = 'kiran'));
    raise exception 'W2 FAILED: another company listed';
  exception when others then if sqlerrm like 'W2 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_delete_webhook((select v::uuid from n where k = 'slack'));
    raise exception 'W2 FAILED: another company deleted';
  exception when others then if sqlerrm like 'W2 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_list_webhooks((select v::uuid from n where k = 'acme'));
  exception when others then raise exception 'W2 owner of Acme should list its own: %', sqlerrm;
  end;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000004';
do $$ begin
  begin
    perform public.company_list_webhooks((select v::uuid from n where k = 'acme'));
    raise exception 'W2 FAILED: analyst listed destinations';
  exception when others then if sqlerrm like 'W2 FAILED%' then raise; end if;
  end;
end $$;

-- Fixture: two live Kiran vacancies. A rejects clearly ineligible applicants automatically; B does not.
reset role;
do $$
declare v_org uuid := (select v::uuid from n where k = 'kiran'); v_a uuid; v_b uuid;
begin
  perform public.set_job_actor('admin', 'test fixture');
  insert into public.jobs (org_id, title, description, employment_type, work_arrangement, location_city,
                           location_country, min_experience_years, education_level, status, category,
                           published_at, approved_at, expires_at, auto_reject_ineligible)
  values (v_org, 'Head Baker', 'Lead the early shift, plan production and train two junior bakers.',
          'full_time', 'on_site', 'Pune', 'India', 5, 'masters', 'published', 'hospitality',
          now(), now(), now() + interval '30 days', true)
  returning id into v_a;
  insert into public.job_screening_questions (job_id, position, prompt, kind, is_required)
  values (v_a, 1, 'How many years have you baked professionally?', 'number', true);
  -- Adding a question to a live vacancy sends it back to review (0017); approve it again.
  update public.jobs set status = 'published', approved_at = now() where id = v_a;
  insert into public.jobs (org_id, title, description, employment_type, work_arrangement, location_city,
                           location_country, min_experience_years, education_level, status, category,
                           published_at, approved_at, expires_at)
  values (v_org, 'Bakery Assistant', 'Help prepare dough, keep the kitchen clean and serve customers.',
          'part_time', 'on_site', 'Pune', 'India', 5, 'masters', 'published', 'hospitality',
          now(), now(), now() + interval '30 days')
  returning id into v_b;
  insert into n values ('job_a', v_a), ('job_b', v_b);
end $$;

-- B1: a malformed answer gets a plain message instead of a raw cast error.
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$
declare v_q uuid := (select (q ->> 'id')::uuid
                       from jsonb_array_elements(public.get_job((select v::uuid from n where k = 'job_a')) -> 'screening_questions') q);
begin
  begin
    perform public.apply_to_job((select v::uuid from n where k = 'job_a'), null,
      jsonb_build_array(jsonb_build_object('question_id', v_q, 'answer_number', 'about ten')));
    raise exception 'B1 FAILED: malformed number accepted';
  exception when others then
    if sqlerrm like 'B1 FAILED%' then raise; end if;
    assert sqlerrm like '%not in the right format%', 'B1 wrong message: ' || sqlerrm;
  end;
  assert not exists (select 1 from public.applications where job_id = (select v::uuid from n where k = 'job_a')),
    'B1 FAILED: half-made application left behind';
end $$;

-- A1: automatic rejection on a definite experience/education gap, with an explanation.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$
declare v_app uuid; r record;
  v_q uuid := (select (q ->> 'id')::uuid
                 from jsonb_array_elements(public.get_job((select v::uuid from n where k = 'job_a')) -> 'screening_questions') q);
begin
  v_app := public.apply_to_job((select v::uuid from n where k = 'job_a'), null,
    jsonb_build_array(jsonb_build_object('question_id', v_q, 'answer_number', '2')));
  select * into r from public.my_applications() where application_id = v_app;
  assert r.status = 'rejected', 'A1 FAILED: not rejected: ' || r.status;
  assert r.candidate_message like '%minimum education and experience requirement%', 'A1 candidate told why: ' || coalesce(r.candidate_message, '');
  insert into n values ('app_a', v_app);
  -- Same profile, vacancy without the switch: an ordinary application.
  v_app := public.apply_to_job((select v::uuid from n where k = 'job_b'), null, '[]'::jsonb);
  assert (select status from public.my_applications() where application_id = v_app) = 'submitted', 'A1 switch off: submitted';
  insert into n values ('app_b', v_app);
end $$;

-- A2: the team sees the reason; "not stated" never rejects.
reset role;
do $$ begin
  assert (select rejection_reason from public.applications where id = (select v::uuid from n where k = 'app_a'))
         = 'Automatic: did not meet the minimum education and experience.', 'A2 reason';
  assert exists (select 1 from public.application_status_history where application_id = (select v::uuid from n where k = 'app_a')
                  and actor_side = 'system' and to_status = 'rejected'), 'A2 history';
  -- Rohit has no stated experience rows and a readable degree; remove the degree and allow undated roles.
  update public.student_profiles set degree = null where user_id = 'aaaaaaaa-0000-0000-0000-000000000003';
  insert into public.student_experiences (student_id, organization, role_title) values
    ('aaaaaaaa-0000-0000-0000-000000000003', 'Family bakery', 'Baker');
end $$;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$
declare v_app uuid;
  v_q uuid := (select (q ->> 'id')::uuid
                 from jsonb_array_elements(public.get_job((select v::uuid from n where k = 'job_a')) -> 'screening_questions') q);
begin
  v_app := public.apply_to_job((select v::uuid from n where k = 'job_a'), null,
    jsonb_build_array(jsonb_build_object('question_id', v_q, 'answer_number', '6')));
  assert (select status from public.my_applications() where application_id = v_app) = 'submitted',
    'A2 FAILED: rejected on unstated details';
end $$;

-- A3: the switch is saved through the editor RPC and returned only to the team.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$
declare v_job uuid := (select v::uuid from n where k = 'job_b');
begin
  perform public.company_upsert_job((select v::uuid from n where k = 'kiran'), v_job, '{"auto_reject_ineligible": true}');
  assert (public.get_job(v_job) -> 'team' ->> 'auto_reject_ineligible')::boolean, 'A3 saved';
  assert (select status from public.test_jobs() where id = v_job) = 'published', 'A3 switch is not a material edit';
  perform public.company_upsert_job((select v::uuid from n where k = 'kiran'), v_job, '{"auto_reject_ineligible": false}');
end $$;

-- S1: candidate suggests times when asking for another slot.
do $$
declare v_iv uuid;
begin
  perform public.company_set_application_status((select v::uuid from n where k = 'app_b'), 'shortlisted', null, null);
  v_iv := public.company_schedule_interview((select v::uuid from n where k = 'app_b'), now() + interval '5 days',
            'Trial shift', 'on_site', 120, null, 'Kiran Bakes, FC Road', null, null, null);
  insert into n values ('iv', v_iv);
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$
declare v_iv uuid := (select v::uuid from n where k = 'iv'); r record;
  t1 timestamptz := date_trunc('minute', now() + interval '7 days');
  t2 timestamptz := date_trunc('minute', now() + interval '8 days');
begin
  begin
    perform public.candidate_respond_interview(v_iv, 'reschedule_requested', null,
      array[t1, t2, t1 + interval '3 days', t2 + interval '4 days']);
    raise exception 'S1 FAILED: four times accepted';
  exception when others then
    if sqlerrm like 'S1 FAILED%' then raise; end if;
    assert sqlerrm like '%at most three%', 'S1 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.candidate_respond_interview(v_iv, 'reschedule_requested', null, array[now() + interval '10 minutes']);
    raise exception 'S1 FAILED: time too soon';
  exception when others then if sqlerrm like 'S1 FAILED%' then raise; end if;
  end;
  begin
    perform public.candidate_respond_interview(v_iv, 'reschedule_requested', null, array[now() + interval '70 days']);
    raise exception 'S1 FAILED: time too far ahead';
  exception when others then if sqlerrm like 'S1 FAILED%' then raise; end if;
  end;
  begin
    perform public.candidate_respond_interview(v_iv, 'reschedule_requested', null, null);
    raise exception 'S1 FAILED: nothing suggested';
  exception when others then
    if sqlerrm like 'S1 FAILED%' then raise; end if;
    assert sqlerrm like '%Suggest at least one time%', 'S1 wrong error: ' || sqlerrm;
  end;
  -- Duplicates collapse, order is chronological, and no note is needed when times are given.
  perform public.candidate_respond_interview(v_iv, 'reschedule_requested', null, array[t2, t1, t2]);
  select * into r from public.my_interviews() where interview_id = v_iv;
  assert r.candidate_suggested_slots = array[t1, t2], 'S1 stored: ' || r.candidate_suggested_slots::text;
  insert into n values ('t1', extract(epoch from t1)::bigint::text);
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$
declare v_iv uuid := (select v::uuid from n where k = 'iv'); r record;
  t1 timestamptz := to_timestamp((select v::bigint from n where k = 't1'));
begin
  select * into r from public.company_list_interviews((select v::uuid from n where k = 'kiran'), null, null, null)
   where interview_id = v_iv;
  assert cardinality(r.candidate_suggested_slots) = 2, 'S2 team sees the times';
  assert exists (select 1 from public.my_notifications() where kind = 'interview_response'
                  and body like '%Suggested times:%'), 'S2 notified with the times';
  -- The team picks the first suggestion; the request is cleared.
  perform public.company_reschedule_interview(v_iv, t1, null);
  select * into r from public.company_list_interviews((select v::uuid from n where k = 'kiran'), null, null, null)
   where interview_id = v_iv;
  assert r.scheduled_at = t1 and r.candidate_response = 'pending' and cardinality(r.candidate_suggested_slots) = 0,
    'S2 rescheduled to the suggestion and cleared';
end $$;

-- A declined interview still needs a reason.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  begin
    perform public.candidate_respond_interview((select v::uuid from n where k = 'iv'), 'declined', null, null);
    raise exception 'S3 FAILED: declined without a reason';
  exception when others then if sqlerrm like 'S3 FAILED%' then raise; end if;
  end;
  perform public.candidate_respond_interview((select v::uuid from n where k = 'iv'), 'accepted');
end $$;

-- W3: events were queued for the right destinations, without candidate details.
reset role;
do $$
declare v_org uuid := (select v::uuid from n where k = 'kiran');
begin
  assert (select count(*) from public.webhook_deliveries d where d.webhook_id = (select v::uuid from n where k = 'slack')
           and d.event = 'application_received') = 3, 'W3 slack got the 3 applications';
  assert exists (select 1 from public.webhook_deliveries where webhook_id = (select v::uuid from n where k = 'teams')
                  and event = 'interview_response' and payload ->> 'text' like '%suggested 2 other time(s)%'), 'W3 teams reply';
  assert not exists (select 1 from public.webhook_deliveries where webhook_id = (select v::uuid from n where k = 'teams')
                      and event = 'application_received'), 'W3 FAILED: unsubscribed event sent';
  assert not exists (select 1 from public.webhook_deliveries where org_id = v_org
                      and (payload::text ilike '%Priya%' or payload::text ilike '%Rohit%' or payload::text ilike '%@%')),
    'W3 FAILED: candidate details in a chat message';
  assert not exists (select 1 from public.webhook_deliveries
                      where org_id <> v_org and webhook_id in (select id from public.organization_webhooks where org_id = v_org)),
    'W3 FAILED: cross-organization delivery';
end $$;

-- W4: test messages are rate limited.
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$ begin
  perform public.company_test_webhook((select v::uuid from n where k = 'generic'));
  begin
    perform public.company_test_webhook((select v::uuid from n where k = 'generic'));
    raise exception 'W4 FAILED: second test at once';
  exception when others then
    if sqlerrm like 'W4 FAILED%' then raise; end if;
    assert sqlerrm like '%Wait a minute%', 'W4 wrong error: ' || sqlerrm;
  end;
  assert public.company_rotate_webhook_secret((select v::uuid from n where k = 'generic')) like 'whsec_%', 'W4 rotate';
  begin
    perform public.company_rotate_webhook_secret((select v::uuid from n where k = 'slack'));
    raise exception 'W4 FAILED: rotated a Slack destination';
  exception when others then if sqlerrm like 'W4 FAILED%' then raise; end if;
  end;
end $$;

-- W5: the worker cycle, and automatic pausing after ten dead deliveries in a row.
reset role;
update public.webhook_deliveries set status = 'sent' where org_id <> (select v::uuid from n where k = 'kiran');
set role service_role;
do $$
declare r record; v_n int := 0;
begin
  for r in select * from public.webhook_claim_batch(100) loop
    v_n := v_n + 1;
    assert r.url like 'https://%', 'W5 worker gets the URL';
    if r.channel = 'generic' then assert r.secret like 'whsec_%', 'W5 worker gets the secret'; end if;
    perform public.webhook_mark_sent(r.id);
  end loop;
  assert v_n >= 5, 'W5 claimed ' || v_n;
  assert (select count(*) from public.webhook_claim_batch(100)) = 0, 'W5 nothing left';
end $$;
reset role;
update public.organization_webhooks set consecutive_failures = 9 where id = (select v::uuid from n where k = 'slack');
insert into public.webhook_deliveries (webhook_id, org_id, event, payload)
values ((select v::uuid from n where k = 'slack'), (select v::uuid from n where k = 'kiran'), 'job_closed', '{"title":"x"}');
set role service_role;
do $$
declare r record;
begin
  select * into r from public.webhook_claim_batch(10);
  assert public.webhook_mark_failed(r.id, 'HTTP 404: no_service', false) = 'dead', 'W5 dead';
end $$;
reset role;
do $$ begin
  assert not (select active from public.organization_webhooks where id = (select v::uuid from n where k = 'slack')),
    'W5 FAILED: not paused after ten failures';
end $$;

-- W6: re-enabling resets the failure count; deleting removes queued deliveries.
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$
declare r record;
begin
  select * into r from public.company_list_webhooks((select v::uuid from n where k = 'kiran'))
   where webhook_id = (select v::uuid from n where k = 'slack');
  perform public.company_save_webhook((select v::uuid from n where k = 'kiran'), r.webhook_id, 'slack', r.label,
                                      null, r.events, true);
  assert (select consecutive_failures from public.company_list_webhooks((select v::uuid from n where k = 'kiran'))
           where webhook_id = r.webhook_id) = 0, 'W6 reset';
  perform public.company_delete_webhook((select v::uuid from n where k = 'generic'));
end $$;
reset role;
do $$ begin
  assert not exists (select 1 from public.webhook_deliveries where webhook_id = (select v::uuid from n where k = 'generic')),
    'W6 deliveries removed with the destination';
  assert exists (select 1 from public.audit_logs where action = 'organization.webhook_created'), 'W6 audited';
  assert not exists (select 1 from public.audit_logs where action like 'organization.webhook%'
                      and details::text like '%SECRETTOKEN%'), 'W6 FAILED: URL secret in the audit log';
end $$;

-- B2: a row stuck in "sending" with no attempts left is not reclaimed forever.
insert into public.email_outbox (to_email, template, subject, body_text, status, attempts, max_attempts, locked_at)
values ('stuck@test.dev', 'notification', 'Stuck', 'Body', 'sending', 6, 6, now() - interval '11 minutes');
set role service_role;
do $$ begin
  assert not exists (select 1 from public.email_claim_batch(100) c where c.to_email = 'stuck@test.dev'),
    'B2 FAILED: exhausted row reclaimed';
end $$;
reset role;
do $$ begin
  assert (select status from public.email_outbox where to_email = 'stuck@test.dev') = 'dead', 'B2 moved to dead letters';
end $$;

\echo 'ALL NEW FEATURE TESTS PASSED'
