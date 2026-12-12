-- Migration 0023: one general (application-less) conversation per organization and candidate.
-- Runs after 21, against the state the earlier suites left behind. Concurrency itself is
-- exercised with two sessions in HIRIZA_FIXES_AND_VERIFICATION_REPORT.md; this suite checks
-- the guarantees that make it safe.
\set ON_ERROR_STOP on
reset role;

-- C1: the partial unique index exists (the fixtures have no duplicate general threads).
do $$ begin
  assert exists (select 1 from pg_indexes where schemaname = 'public' and indexname = 'conversations_one_general_thread'),
    'C1 FAILED: conversations_one_general_thread index missing';
end $$;

-- C2: privileges are unchanged by the redefinition.
do $$ begin
  assert has_function_privilege('authenticated', 'public.company_open_conversation(uuid, uuid, uuid, text)', 'execute'),
    'C2 FAILED: authenticated lost execute on company_open_conversation';
  assert not has_function_privilege('anon', 'public.company_open_conversation(uuid, uuid, uuid, text)', 'execute'),
    'C2 FAILED: anon can execute company_open_conversation';
end $$;

-- C3: a second general thread for the same organization and candidate is refused by the table.
do $$
declare c public.conversations;
begin
  select * into c from public.conversations where application_id is null limit 1;
  assert c.id is not null, 'C3 setup: no general conversation in the fixtures';
  begin
    insert into public.conversations (org_id, candidate_id, application_id, subject, created_by)
    values (c.org_id, c.candidate_id, null, 'duplicate', c.created_by);
    raise exception 'C3 FAILED: duplicate general conversation was inserted';
  exception when unique_violation then null;
  end;
end $$;

-- C4: threads tied to different applications are still separate, and a general thread can
-- coexist with an application thread (the index is partial).
do $$
declare
  c public.conversations;
  v_app uuid;
begin
  select * into c from public.conversations where application_id is null limit 1;
  select id into v_app from public.applications where org_id = c.org_id and candidate_id = c.candidate_id limit 1;
  if v_app is not null and not exists (select 1 from public.conversations where application_id = v_app) then
    insert into public.conversations (org_id, candidate_id, application_id, subject, created_by)
    values (c.org_id, c.candidate_id, v_app, 'application thread', c.created_by);
    delete from public.conversations where application_id = v_app and subject = 'application thread';
  end if;
end $$;

-- C5: as a team member, opening the same general thread repeatedly returns the same id
-- (behaviour from migration 0010/0022 preserved).
reset role;
create temp table c5 (org uuid, cand uuid, member uuid);
insert into c5
select c.org_id, c.candidate_id, m.user_id
  from public.conversations c
  join public.organization_members m on m.org_id = c.org_id and m.status = 'active'
 where c.application_id is null
   and public.org_role_can(m.role, 'message.send')
 limit 1;
grant select on c5 to authenticated;
select set_config('request.jwt.claim.sub', (select member::text from c5), false);
set role authenticated;
do $$
declare
  r c5;
  v1 uuid;
  v2 uuid;
begin
  select * into r from c5;
  assert r.org is not null, 'C5 setup: no member who can message';
  v1 := public.company_open_conversation(r.org, r.cand, null, null);
  v2 := public.company_open_conversation(r.org, r.cand, null, 'again');
  assert v1 = v2, 'C5 FAILED: reopening returned a different conversation';
end $$;
reset role;
reset request.jwt.claim.sub;
do $$ begin
  assert (select count(*) from public.conversations c join c5 on c.org_id = c5.org and c.candidate_id = c5.cand
           where c.application_id is null) = 1,
    'C5 FAILED: more than one general conversation exists';
end $$;

\echo 'ALL CONVERSATION UNIQUENESS TESTS PASSED'
