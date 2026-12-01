-- Executable tests for migration 0002. Runs after 01_rls_tests.sql (reuses its users).
\set ON_ERROR_STOP on

-- Fixture: an interviewer created the way the Edge Function does it (trigger makes a student, then role is replaced).
insert into auth.users (id, email) values ('33333333-3333-3333-3333-333333333333', 'interviewer@test.dev');
update public.user_roles set role = 'interviewer' where user_id = '33333333-3333-3333-3333-333333333333';
update public.profiles set full_name = 'Test Interviewer' where id = '33333333-3333-3333-3333-333333333333';

-- T15: students and professionals cannot list or change accounts.
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';
do $$ begin
  begin perform * from public.admin_list_accounts(); raise exception 'T15 FAILED: student listed accounts';
  exception when insufficient_privilege then null; end;
  begin perform public.admin_set_account_status('33333333-3333-3333-3333-333333333333', 'suspended');
    raise exception 'T15 FAILED: student suspended an account';
  exception when insufficient_privilege then null; end;
end $$;
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
do $$ begin
  begin perform public.admin_set_account_status('11111111-1111-1111-1111-111111111111', 'suspended');
    raise exception 'T15 FAILED: interviewer suspended a student';
  exception when insufficient_privilege then null; end;
end $$;

-- T16: admin lists only professional accounts.
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ declare n int; begin
  select count(*) into n from public.admin_list_accounts();
  -- the admin themself and the interviewer are non-students; students A and B are excluded
  assert n = 2, 'T16 expected 2 non-student accounts, got ' || n;
  assert (select role from public.admin_list_accounts() where email = 'interviewer@test.dev') = 'interviewer', 'T16 role';
end $$;

-- T17: admin can suspend; it is audited; the suspended user loses their role access.
select public.admin_set_account_status('33333333-3333-3333-3333-333333333333', 'suspended');
do $$ begin
  -- the admin reads professional accounts only through the approved function, not the raw profiles table
  assert (select account_status from public.admin_list_accounts() where email = 'interviewer@test.dev') = 'suspended', 'T17 status';
  assert (select count(*) from public.audit_logs where action = 'account.status_changed') = 1, 'T17 audit';
end $$;
set request.jwt.claim.sub = '33333333-3333-3333-3333-333333333333';
do $$ begin
  assert public.current_app_role() is null, 'T17 suspended user still has a role';
end $$;

-- T18: guard rails. No self-change, no changing another admin, unknown account rejected.
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ begin
  begin perform public.admin_set_account_status('99999999-9999-9999-9999-999999999999', 'suspended');
    raise exception 'T18 FAILED: admin changed own status';
  exception when invalid_parameter_value then null; end;
  begin perform public.admin_set_account_status('00000000-0000-0000-0000-000000000000', 'active');
    raise exception 'T18 FAILED: unknown account accepted';
  exception when invalid_parameter_value then null; end;
end $$;
reset role;
insert into auth.users (id, email) values ('88888888-8888-8888-8888-888888888888', 'admin2@test.dev');
update public.user_roles set role = 'admin' where user_id = '88888888-8888-8888-8888-888888888888';
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';
do $$ begin
  begin perform public.admin_set_account_status('88888888-8888-8888-8888-888888888888', 'suspended');
    raise exception 'T18 FAILED: admin changed another admin';
  exception when invalid_parameter_value then null; end;
end $$;

-- T19: admin can reactivate.
select public.admin_set_account_status('33333333-3333-3333-3333-333333333333', 'active');
reset role;
do $$ begin
  assert (select account_status from public.profiles where id = '33333333-3333-3333-3333-333333333333') = 'active', 'T19 reactivate';
end $$;

\echo 'ALL ADMIN ACCOUNT TESTS PASSED'
