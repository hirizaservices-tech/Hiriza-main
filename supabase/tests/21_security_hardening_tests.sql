-- Security hardening (migration 0022). Runs last, under Supabase's default grants
-- (see 00_supabase_stubs.sql), against the state the earlier suites left behind.
\set ON_ERROR_STOP on
reset role;

-- S1: no table in public is writable by the anonymous role, and internal helpers are not callable.
do $$
declare r record;
begin
  for r in select table_name, privilege_type from information_schema.role_table_grants
            where table_schema = 'public' and grantee = 'anon' and privilege_type in ('INSERT','UPDATE','DELETE','TRUNCATE') loop
    raise exception 'S1 FAILED: anon has % on %', r.privilege_type, r.table_name;
  end loop;
  assert not has_function_privilege('authenticated', 'public.org_audit(uuid, text, text, text, jsonb)', 'execute'),
    'S1 FAILED: org_audit callable';
  assert not has_function_privilege('authenticated', 'public.push_notification(uuid, public.notification_kind, text, text, text, text, text, uuid)', 'execute'),
    'S1 FAILED: push_notification callable';
  assert not has_function_privilege('authenticated', 'public.enqueue_email(uuid, text, text, text, text, text, text, uuid, public.notification_kind, text)', 'execute'),
    'S1 FAILED: enqueue_email callable';
end $$;

create temp table s (k text primary key, v text);
insert into s select 'acme', id::text from public.organizations where slug = 'acme-robotics';
insert into s select 'kiran', id::text from public.organizations where slug = 'kiran-bakes';
insert into s select 'lee', id::text from public.organizations where slug = 'lee-logistics';
insert into s select 'conv', id::text from public.conversations
 where candidate_id = 'aaaaaaaa-0000-0000-0000-000000000002'
   and org_id = (select id from public.organizations where slug = 'acme-robotics') limit 1;
insert into s select 'hidden_job', id::text from public.test_jobs() where title = 'Data Platform Engineer';
update public.jobs set salary_min = 1500000, salary_max = 2500000, salary_is_public = false,
                       risk_flags = '["test flag"]'::jsonb, review_note = 'Internal moderator note'
 where id = (select v::uuid from s where k = 'hidden_job');
update public.organizations set contact_email = 'ceo-private@acme.test', tax_id = 'TAX-SECRET',
                                verification_note = 'Reviewer said: looks fine'
 where slug = 'acme-robotics';
grant select, insert on s to anon, authenticated;

-- S2: an anonymous visitor reads public vacancy and employer fields only.
set role anon;
do $$
declare v_job uuid := (select v::uuid from s where k = 'hidden_job');
begin
  -- Since 0031 even the public columns are refused through the table API (employer
  -- identity stays hidden); visitors read vacancies through get_job()/search_jobs() only.
  begin
    perform title from public.jobs where id = v_job;
    raise exception 'S2 FAILED: job table readable directly';
  exception when insufficient_privilege then null;
  end;
  assert public.get_job(v_job) -> 'job' ->> 'title' = 'Data Platform Engineer', 'S2 advert served by get_job';
  begin
    perform salary_min from public.jobs where id = v_job;
    raise exception 'S2 FAILED: hidden salary readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform risk_flags from public.jobs where id = v_job;
    raise exception 'S2 FAILED: moderation flags readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform review_note from public.jobs limit 1;
    raise exception 'S2 FAILED: moderator note readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform * from public.jobs limit 1;
    raise exception 'S2 FAILED: whole job row readable';
  exception when insufficient_privilege then null;
  end;
  assert not has_table_privilege('anon', 'public.organizations', 'SELECT')
     and not has_column_privilege('anon', 'public.organizations', 'name', 'SELECT'),
    'S2 employer identity is not available through the public REST table API';
  begin
    perform contact_email from public.organizations limit 1;
    raise exception 'S2 FAILED: organization contact readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform tax_id from public.organizations limit 1;
    raise exception 'S2 FAILED: tax id readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform verification_note from public.organizations limit 1;
    raise exception 'S2 FAILED: verification note readable';
  exception when insufficient_privilege then null;
  end;
  begin
    perform 1 from public.job_screening_questions limit 1;
    raise exception 'S2 FAILED: screening table readable by anon';
  exception when insufficient_privilege then null;
  end;
  -- The RPC still serves the advert, without hidden salary or identifying employer fields.
  assert public.get_job(v_job) -> 'job' ->> 'salary_min' is null, 'S2 FAILED: get_job leaked hidden salary';
  assert public.get_job(v_job) -> 'organization' ->> 'name' = 'Confidential employer',
    'S2 FAILED: get_job disclosed employer name';
  assert public.get_job(v_job) -> 'organization' ->> 'id' is null,
    'S2 FAILED: get_job disclosed employer id';
  assert public.get_job(v_job) -> 'organization' ->> 'slug' is null,
    'S2 FAILED: get_job disclosed employer slug';
  assert public.get_job(v_job) -> 'organization' ->> 'website_url' is null,
    'S2 FAILED: get_job disclosed employer website';
  assert public.get_job(v_job) -> 'organization' ->> 'logo_path' is null,
    'S2 FAILED: get_job disclosed employer logo';
end $$;

-- S3: a candidate cannot read the team's notes on their interview.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  assert exists (select 1 from public.company_interviews), 'S3 own interviews still readable';
  begin
    perform internal_note from public.company_interviews limit 1;
    raise exception 'S3 FAILED: candidate read internal_note';
  exception when insufficient_privilege then null;
  end;
  begin
    perform signals from public.verification_submissions limit 1;
    raise exception 'S3 FAILED: signals readable';
  exception when insufficient_privilege then null;
  end;
end $$;

-- S4: writes go through RPCs only.
do $$ begin
  begin
    update public.organizations set verification_status = 'verified';
    raise exception 'S4 FAILED: organization update allowed';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.organization_members (org_id, user_id, role, status)
    values ((select v::uuid from s where k = 'acme'), auth.uid(), 'owner', 'active');
    raise exception 'S4 FAILED: self-added to a team';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.applications (job_id, org_id, candidate_id)
    values ((select v::uuid from s where k = 'hidden_job'), (select v::uuid from s where k = 'acme'), auth.uid());
    raise exception 'S4 FAILED: application inserted directly';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.profiles set account_status = 'active' where id = auth.uid();
    raise exception 'S4 FAILED: own account status changed';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.org_audit((select v::uuid from s where k = 'acme'), 'admin.organization_verified', 'organizations', 'x', '{}');
    raise exception 'S4 FAILED: forged an audit entry';
  exception when insufficient_privilege then null;
  end;
end $$;

-- S5: a consent row's time is the server's.
do $$
declare v_ts timestamptz;
begin
  insert into public.employer_visibility_consents (student_id, granted, created_at)
  values (auth.uid(), true, now() + interval '10 years');
  select max(created_at) into v_ts from public.employer_visibility_consents where student_id = auth.uid();
  assert v_ts < now() + interval '1 minute', 'S5 FAILED: future-dated consent accepted';
end $$;

-- S6: message flood control.
reset role;
insert into public.messages (conversation_id, sender_id, sender_side, body)
select (select v::uuid from s where k = 'conv'), 'aaaaaaaa-0000-0000-0000-000000000002', 'candidate', 'flood ' || g
  from generate_series(1, 20) g;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  begin
    perform public.send_message((select v::uuid from s where k = 'conv'), 'one more');
    raise exception 'S6 FAILED: no rate limit';
  exception when others then
    if sqlerrm like 'S6 FAILED%' then raise; end if;
    assert sqlerrm like '%too quickly%', 'S6 wrong error: ' || sqlerrm;
  end;
end $$;

-- S7: an unverified organization cannot reach discoverable candidates it has no application from.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$ begin
  begin
    perform public.company_open_conversation(
      (select org_id from public.organization_members where user_id = auth.uid() limit 1),
      'aaaaaaaa-0000-0000-0000-000000000002', null, 'Hello');
    raise exception 'S7 FAILED: unverified organization messaged a candidate';
  exception when others then
    if sqlerrm like 'S7 FAILED%' then raise; end if;
  end;
end $$;

-- S8: a withdrawn candidate becomes a placeholder on another company's shortlist.
reset role;
insert into public.talent_pools (org_id, name, created_by)
values ((select v::uuid from s where k = 'kiran'), 'S8 pool', 'ffffffff-0000-0000-0000-000000000001');
insert into s select 'pool', id::text from public.talent_pools where name = 'S8 pool';
insert into public.talent_pool_members (pool_id, org_id, candidate_id, added_by)
values ((select v::uuid from s where k = 'pool'), (select v::uuid from s where k = 'kiran'),
        'aaaaaaaa-0000-0000-0000-000000000002', 'ffffffff-0000-0000-0000-000000000001');
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$ begin
  assert (select full_name from public.company_list_pool_candidates((select v::uuid from s where k = 'pool'))) is not null,
    'S8 discoverable candidate shown';
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
insert into public.employer_visibility_consents (student_id, granted) values (auth.uid(), false);
reset role;
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000001';
do $$
declare r record;
begin
  select * into r from public.company_list_pool_candidates((select v::uuid from s where k = 'pool'));
  assert r.full_name is null and r.college is null and r.skills = '{}' and r.best_ai_score is null,
    'S8 FAILED: withdrawn candidate still shown: ' || coalesce(r.full_name, '');
  assert not r.still_discoverable, 'S8 flagged';
end $$;

-- S9: a submitted evaluation is final.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000005';
do $$
declare v_iv uuid := (select interview_id from public.interview_evaluations
                       where evaluator_id = auth.uid() and submitted_at is not null limit 1);
begin
  assert v_iv is not null, 'S9 fixture';
  begin
    perform public.company_save_evaluation(v_iv, 10, 'strong_yes', '{}'::jsonb, null, null, null, true);
    raise exception 'S9 FAILED: submitted evaluation rewritten';
  exception when others then
    if sqlerrm like 'S9 FAILED%' then raise; end if;
    assert sqlerrm like '%already submitted%', 'S9 wrong error: ' || sqlerrm;
  end;
end $$;

-- S10: someone without applicant access cannot delete notes they once wrote.
reset role;
insert into public.application_notes (application_id, author_id, body)
select a.id, 'bbbbbbbb-0000-0000-0000-000000000005', 'S10 note'
  from public.applications a where a.org_id = (select v::uuid from s where k = 'acme') limit 1;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000005';
delete from public.application_notes;
reset role;
do $$ begin
  assert exists (select 1 from public.application_notes where body = 'S10 note'), 'S10 FAILED: note deleted';
end $$;

-- S11: evidence stays while a verification review is open.
-- (Documents are optional since 0028, so the fixture adds one to protect.)
insert into public.organization_documents (org_id, kind, file_path, original_name, uploaded_by)
values ((select v::uuid from s where k = 'lee'), 'registration_certificate',
        (select v from s where k = 'lee') || '/s11-certificate.pdf', 's11-certificate.pdf',
        'ffffffff-0000-0000-0000-000000000002');
set role authenticated;
set request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000002';
delete from public.organization_documents where org_id = (select v::uuid from s where k = 'lee');
reset role;
do $$ begin
  assert exists (select 1 from public.organization_documents where org_id = (select v::uuid from s where k = 'lee')),
    'S11 FAILED: documents deleted during review';
end $$;

-- S12: a platform-suspended account loses its organization access at once.
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
select public.admin_set_account_status('bbbbbbbb-0000-0000-0000-000000000002', 'suspended');
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$ begin
  assert public.org_role_of((select v::uuid from s where k = 'acme')) is null, 'S12 FAILED: role kept';
  begin
    perform public.company_list_applications((select v::uuid from s where k = 'acme'), null, null, null, 50, 0);
    raise exception 'S12 FAILED: suspended account listed applicants';
  exception when others then if sqlerrm like 'S12 FAILED%' then raise; end if;
  end;
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
select public.admin_set_account_status('bbbbbbbb-0000-0000-0000-000000000002', 'active');

-- S13: the resume link is minted only for the candidate's own folder.
reset role;
alter table public.student_profiles drop constraint if exists student_profiles_check;  -- simulate a bad row
update public.student_profiles set resume_path = 'aaaaaaaa-0000-0000-0000-000000000002/../aaaaaaaa-0000-0000-0000-000000000003/resume.pdf'
 where user_id = 'aaaaaaaa-0000-0000-0000-000000000002';
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$ begin
  begin
    perform public.company_request_resume((select v::uuid from s where k = 'acme'), 'aaaaaaaa-0000-0000-0000-000000000002');
    raise exception 'S13 FAILED: traversal path accepted';
  exception when others then
    if sqlerrm like 'S13 FAILED%' then raise; end if;
    assert sqlerrm like '%no longer available%', 'S13 wrong error: ' || sqlerrm;
  end;
end $$;
reset role;
update public.student_profiles set resume_path = 'aaaaaaaa-0000-0000-0000-000000000002/resume.pdf'
 where user_id = 'aaaaaaaa-0000-0000-0000-000000000002';
alter table public.student_profiles add constraint student_profiles_check
  check (resume_path is null or resume_path like user_id::text || '/%');

-- S14: the team gets knockout answers and internal fields through get_job(); candidates do not.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare g jsonb := public.get_job((select id from public.test_jobs() where title = 'Graduate Software Engineer'));
begin
  assert exists (select 1 from jsonb_array_elements(g -> 'screening_questions') q
                  where q ->> 'kind' = 'yes_no' and q ->> 'knockout_expected' is not null), 'S14 team sees knockout';
  assert g ? 'team', 'S14 team block';
  assert public.get_job((select v::uuid from s where k = 'hidden_job')) -> 'team' -> 'risk_flags' is not null, 'S14 flags for team';
end $$;
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$ begin
  assert public.get_job((select v::uuid from s where k = 'hidden_job')) -> 'team' = 'null'::jsonb
      or not (public.get_job((select v::uuid from s where k = 'hidden_job')) ? 'team')
      or public.get_job((select v::uuid from s where k = 'hidden_job')) ->> 'team' is null, 'S14 FAILED: team block for candidate';
end $$;

reset role;
\echo 'ALL SECURITY HARDENING TESTS PASSED'
