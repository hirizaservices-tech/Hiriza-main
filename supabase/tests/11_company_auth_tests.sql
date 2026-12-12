-- Phase 1: company authentication. Runs after 10.
\set ON_ERROR_STOP on
reset role;

-- A work signup with full recruiter details, and one whose email is unconfirmed.
insert into auth.users (id, email, phone, phone_confirmed_at, raw_user_meta_data, email_confirmed_at) values
  ('eeeeeeee-0000-0000-0000-000000000001', 'hana@nova.test', '+911234567890', now(),
   '{"account_kind":"work","full_name":"Hana Owner","designation":"Head of Talent","organization_name":"Nova Labs","contact_phone":"+911234567890"}'::jsonb,
   now()),
  ('eeeeeeee-0000-0000-0000-000000000002', 'ivan@nova.test', '+919876510002', now(),
   '{"account_kind":"work","full_name":"Ivan Unconfirmed","designation":"Recruiter"}'::jsonb,
   null),
  -- A personal signup that tries to smuggle work-only fields.
  ('eeeeeeee-0000-0000-0000-000000000003', 'jo@personal.test', null, null,
   '{"full_name":"Jo Seeker","designation":"CEO","organization_name":"Fake Co"}'::jsonb, now()),
  ('eeeeeeee-0000-0000-0000-000000000004', 'maya@nova.test', null, null,
   '{"account_kind":"work","full_name":"Maya No Phone","designation":"Recruiter"}'::jsonb, now()),
  ('eeeeeeee-0000-0000-0000-000000000005', 'no-terms@nova.test', '+919876510005', now(),
   '{"account_kind":"work","full_name":"No Terms Owner","designation":"Recruiter"}'::jsonb, now());

-- T200: recruiter details are captured for a work account, and ignored for a personal one.
do $$ begin
  assert (select designation from public.profiles where id = 'eeeeeeee-0000-0000-0000-000000000001') = 'Head of Talent', 'T200 designation';
  assert (select signup_org_name from public.profiles where id = 'eeeeeeee-0000-0000-0000-000000000001') = 'Nova Labs', 'T200 org name kept';
  assert (select phone from public.profiles where id = 'eeeeeeee-0000-0000-0000-000000000001') = '+911234567890', 'T200 contact phone';
  assert (select designation from public.profiles where id = 'eeeeeeee-0000-0000-0000-000000000003') is null,
    'T200 FAILED: a personal account stored work-only details';
  assert (select role from public.user_roles where user_id = 'eeeeeeee-0000-0000-0000-000000000003') = 'student', 'T200 still a student';
end $$;

-- T201: an unconfirmed email cannot create an organization.
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000002';
do $$ begin
  assert not public.my_email_confirmed(), 'T201 fixture: unconfirmed';
  assert (public.company_session() ->> 'email_confirmed') = 'false', 'T201 session reports it';
  begin
    perform public.company_create_organization('Ivan Corp', null, null, null, null, null, null, null, null);
    raise exception 'T201 FAILED: an unconfirmed account created an organization';
  exception when others then
    if sqlerrm like 'T201 FAILED%' then raise; end if;
    assert sqlerrm like '%Confirm your email%', 'T201 wrong error: ' || sqlerrm;
  end;
end $$;

-- T201b: a confirmed work email without an Auth-verified phone cannot create an organization.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000004';
do $$ begin
  assert public.my_email_confirmed(), 'T201b email fixture';
  assert not public.my_phone_confirmed(), 'T201b phone fixture';
  begin
    perform public.company_create_organization('Maya Corp', 'https://maya.test', 'Services', '1-10', null, 'REG-MAYA', null, null, null);
    raise exception 'T201b FAILED: a company without a confirmed phone created an organization';
  exception when others then
    if sqlerrm like 'T201b FAILED%' then raise; end if;
    assert sqlerrm like '%Verify the company representative mobile number%', 'T201b wrong error: ' || sqlerrm;
  end;
end $$;

-- T201c: a verified phone and email are not enough; Employer Terms acceptance is recorded server-side.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000005';
do $$ begin
  assert public.my_email_confirmed() and public.my_phone_confirmed(), 'T201c confirmation fixtures';
  begin
    perform public.company_create_organization('No Terms Corp', 'https://noterms.test', 'Services', '1-10', null, 'REG-NOTERMS', null, null, null);
    raise exception 'T201c FAILED: company created an organization without accepting Employer Terms';
  exception when others then
    if sqlerrm like 'T201c FAILED%' then raise; end if;
    assert sqlerrm like '%Accept the current Employer Terms%', 'T201c wrong error: ' || sqlerrm;
  end;
end $$;

-- T202: a confirmed work account accepts Employer Terms, creates its organization, and carries its designation into membership.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$
declare v_org uuid;
begin
  perform public.company_accept_employer_terms('2026-11-28-v1');
  v_org := public.company_create_organization('Nova Labs', 'https://nova.test', 'Software', '11-50',
                                              'jobs@nova.test', 'U12345', null, 'Pune', 'India');
  assert (select job_title from public.organization_members where org_id = v_org and user_id = auth.uid()) = 'Head of Talent',
    'T202 designation carried into membership';
  assert (public.company_session() ->> 'active_memberships')::int = 1, 'T202 session sees membership';
  perform public.org_invite_member(v_org, 'ivan@nova.test', 'recruiter', null);
end $$;

-- T203: the invitation cannot be redeemed until the invitee has confirmed that email.
-- This closes a real hole: an invitation is bound to an address, so that address must be proven.
reset role;
create temp table t203 (token text);
insert into t203 select token from public.organization_invitations where email = 'ivan@nova.test';
grant select on t203 to authenticated;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000002';
do $$
declare v_token text := (select token from t203);
begin
  begin
    perform public.org_accept_invitation(v_token);
    raise exception 'T203 FAILED: an unconfirmed email redeemed an invitation';
  exception when others then
    if sqlerrm like 'T203 FAILED%' then raise; end if;
    assert sqlerrm like '%Confirm your email%', 'T203 wrong error: ' || sqlerrm;
  end;
end $$;

-- T204: once confirmed, the same invitation works.
reset role;
update auth.users set email_confirmed_at = now() where id = 'eeeeeeee-0000-0000-0000-000000000002';
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000002';
do $$
declare v_org uuid;
begin
  v_org := public.org_accept_invitation((select token from t203));
  assert public.org_role_of(v_org) = 'recruiter', 'T204 joined as recruiter';
  -- No designation on the invitation, so the signup designation is used.
  assert (select job_title from public.organization_members where org_id = v_org and user_id = auth.uid()) = 'Recruiter',
    'T204 designation fallback';
end $$;

-- T205: the check uses the CURRENT auth email, not the stale profile copy. If the
-- auth email changes to an unconfirmed address, confirmation is lost.
reset role;
update auth.users set email = 'hana-new@nova.test', email_confirmed_at = null
 where id = 'eeeeeeee-0000-0000-0000-000000000001';
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$ begin
  assert not public.my_email_confirmed(), 'T205 an unconfirmed new email is not confirmed';
end $$;
reset role;
update auth.users set email = 'hana@nova.test', email_confirmed_at = now()
 where id = 'eeeeeeee-0000-0000-0000-000000000001';

-- T206: a client cannot write the new profile columns, nor read the helper that exposes emails.
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$ begin
  begin
    update public.profiles set designation = 'CEO' where id = auth.uid();
    raise exception 'T206 FAILED: designation written directly';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T206 FAILED%' then raise; end if;
  end;
  begin
    perform public.my_confirmed_email();
    raise exception 'T206 FAILED: helper callable by clients';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T206 FAILED%' then raise; end if;
  end;
end $$;

-- T207: role enforcement still holds for the new accounts. A personal account
-- reaches no company function, and an anonymous caller gets nothing from the session check.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000003';
do $$ begin
  assert not public.is_work_account(), 'T207 personal is not a work account';
  begin
    perform public.company_create_organization('Fake Co', null, null, null, null, null, null, null, null);
    raise exception 'T207 FAILED: personal account created an organization';
  exception when others then
    if sqlerrm like 'T207 FAILED%' then raise; end if;
    assert sqlerrm like '%Only work accounts%', 'T207 wrong error: ' || sqlerrm;
  end;
end $$;
reset role;
set role anon;
set request.jwt.claim.sub = '';
do $$ begin
  begin
    perform public.company_session();
    raise exception 'T207 FAILED: anon called company_session';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T207 FAILED%' then raise; end if;
  end;
end $$;

reset role;
\echo 'ALL COMPANY AUTH TESTS PASSED'
