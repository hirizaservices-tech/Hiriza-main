-- Executable security tests for migration 0008 (organizations, membership, verification).
-- Each block raises an exception on failure, so the file either runs to the end or fails loudly.
\set ON_ERROR_STOP on

\set s1  '''aaaaaaaa-0000-0000-0000-000000000001'''
\set c1  '''bbbbbbbb-0000-0000-0000-000000000001'''
\set c2  '''bbbbbbbb-0000-0000-0000-000000000002'''
\set c3  '''bbbbbbbb-0000-0000-0000-000000000003'''
\set c4  '''bbbbbbbb-0000-0000-0000-000000000004'''
\set adm '''cccccccc-0000-0000-0000-000000000009'''

-- Fixtures. c1..c4 are work accounts; s1 is an ordinary job seeker; adm is an administrator.
insert into auth.users (id, email, email_confirmed_at, phone, phone_confirmed_at, raw_user_meta_data) values
  (:s1,  's1@test.dev',  now(), null, null, '{}'::jsonb),
  (:c1,  'c1@acme.test', now(), '+919876500001', now(), '{"account_kind":"work","full_name":"Ava Owner"}'::jsonb),
  (:c2,  'c2@acme.test', now(), '+919876500002', now(), '{"account_kind":"work","full_name":"Ben Recruiter"}'::jsonb),
  (:c3,  'c3@rival.test', now(), '+919876500003', now(), '{"account_kind":"work","full_name":"Cara Rival"}'::jsonb),
  (:c4,  'c4@acme.test', now(), '+919876500004', now(), '{"account_kind":"work","full_name":"Dan Viewer"}'::jsonb),
  (:adm, 'admin2@test.dev', now(), null, null, '{}'::jsonb);
update public.user_roles set role = 'admin' where user_id = :adm;
update public.profiles set account_status = 'active' where id = :adm;

-- T80: registration splits personal from work. A work signup gets the company role and a PENDING
-- status; a personal signup is an active student. Neither can ask for any other role.
do $$ begin
  assert (select role from public.user_roles where user_id = 'aaaaaaaa-0000-0000-0000-000000000001') = 'student',
    'T80 personal signup should be a student';
  assert (select account_status from public.profiles where id = 'aaaaaaaa-0000-0000-0000-000000000001') = 'active',
    'T80 personal signup should be active';
  assert (select role from public.user_roles where user_id = 'bbbbbbbb-0000-0000-0000-000000000001') = 'company',
    'T80 work signup should be a company account';
  assert (select account_status from public.profiles where id = 'bbbbbbbb-0000-0000-0000-000000000001') = 'pending',
    'T80 work signup must start pending, so email confirmation alone grants nothing';
  assert (select account_kind from public.profiles where id = 'bbbbbbbb-0000-0000-0000-000000000001') = 'work',
    'T80 account_kind recorded';
  assert (select full_name from public.profiles where id = 'bbbbbbbb-0000-0000-0000-000000000001') = 'Ava Owner',
    'T80 full_name taken from signup metadata';
end $$;

-- T81: a role cannot be requested through signup metadata. Even an explicit "admin" claim is
-- ignored, because handle_new_user never reads a role from the client.
insert into auth.users (id, email, raw_user_meta_data)
values ('dddddddd-0000-0000-0000-00000000000f', 'sneaky@test.dev',
        '{"account_kind":"work","role":"admin","app_role":"admin"}'::jsonb);
do $$ begin
  assert (select role from public.user_roles where user_id = 'dddddddd-0000-0000-0000-00000000000f') = 'company',
    'T81 FAILED: a client-supplied role was honoured';
  assert not public.is_admin(), 'T81 no admin leak';
end $$;

-- ===== Ava (c1) creates Acme =====
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';

do $$
declare v_org uuid;
begin
  perform public.company_accept_employer_terms('2026-11-28-v1');
  v_org := public.company_create_organization(
    'Acme Robotics', 'https://acme.test', 'Manufacturing', '51-200',
    'talent@acme.test', 'REG-12345', 'TAX-9', 'Pune', 'India');
  -- T82: the creator becomes the owner, and the organization starts UNVERIFIED.
  assert (select verification_status from public.organizations where id = v_org) = 'unverified',
    'T82 new organization must start unverified';
  assert (select role from public.organization_members
           where org_id = v_org and user_id = auth.uid()) = 'owner', 'T82 creator is owner';
  assert (select count(*) from public.organization_locations where org_id = v_org) = 1, 'T82 HQ recorded';
  assert public.is_org_member(v_org), 'T82 membership helper';
  assert not public.is_org_verified(v_org), 'T82 not verified yet';
end $$;

-- T83: a pending work account is still pending. Verification, not signup, activates it.
do $$ begin
  assert (select account_status from public.profiles where id = auth.uid()) = 'pending',
    'T83 FAILED: creating an organization must not activate the account';
  assert (public.my_company_onboarding() ->> 'state') = 'needs_verification', 'T83 onboarding state';
end $$;

-- T84: one work account cannot own two organizations through this route.
do $$ begin
  begin
    perform public.company_create_organization('Acme Second', null, null, null, null, null, null, null, null);
    raise exception 'T84 FAILED: a second organization was created';
  exception when others then
    if sqlerrm like 'T84 FAILED%' then raise; end if;
    assert sqlerrm like '%already owns%', 'T84 wrong error: ' || sqlerrm;
  end;
end $$;

-- T85: supporting documents are optional for MVP; business identity and website are the submission minimum.
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  perform public.company_update_organization(v_org, jsonb_build_object(
    'founded_year', '2020', 'linkedin_url', 'https://www.linkedin.com/company/acme-robotics',
    'business_id_type', 'cin', 'registered_address_line1', '12 Innovation Road',
    'registered_city', 'Pune', 'registered_state', 'Maharashtra',
    'registered_postal_code', '411001', 'registered_country', 'India'));
  perform public.company_submit_verification(v_org);
  assert (select count(*) from public.organization_documents where org_id = v_org) = 0,
    'T85 supporting documents remain optional';
  assert (select verification_status from public.organizations where id = v_org) = 'pending',
    'T85 verification should now be pending';
  assert (public.my_company_onboarding() ->> 'state') = 'awaiting_review', 'T85 onboarding state';
end $$;

-- T86: a document path outside the organization's own folder is refused.
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  begin
    perform public.company_add_document(v_org, 'other', 'bbbbbbbb-0000-0000-0000-000000000003/stolen.pdf', 'x.pdf');
    raise exception 'T86 FAILED: a foreign path was accepted';
  exception when others then
    if sqlerrm like 'T86 FAILED%' then raise; end if;
  end;
end $$;

-- T87: an unverified organization cannot be made verified from the browser. There is no update
-- policy on organizations at all, so a direct write fails.
do $$ begin
  begin
    update public.organizations set verification_status = 'verified' where slug = 'acme-robotics';
    if (select verification_status from public.organizations where slug = 'acme-robotics') = 'verified' then
      raise exception 'T87 FAILED: a company verified itself';
    end if;
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T87 FAILED%' then raise; end if;
  end;
  assert (select verification_status from public.organizations where slug = 'acme-robotics') <> 'verified',
    'T87 FAILED: organization is verified';
end $$;

-- T88: a work account cannot promote itself on the platform.
do $$ begin
  begin
    update public.user_roles set role = 'admin' where user_id = auth.uid();
    raise exception 'T88 FAILED: role escalation succeeded';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T88 FAILED%' then raise; end if;
  end;
end $$;

-- ===== Administrator approves Acme =====
reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';

-- T89: a rejection must carry a reason, and approval is audited.
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  begin
    perform public.admin_review_organization(v_org, 'rejected', '   ');
    raise exception 'T89 FAILED: rejected with no reason';
  exception when others then
    if sqlerrm like 'T89 FAILED%' then raise; end if;
  end;

  perform public.admin_review_organization(v_org, 'verified', 'Registration certificate checked.');
  assert (select verification_status from public.organizations where id = v_org) = 'verified', 'T89 verified';
  assert (select count(*) from public.audit_logs where action = 'organization.reviewed') >= 1, 'T89 audited';
end $$;

-- T89b: an administrator reviews a BUSINESS, not a person. Migration 0004 removed the admin's
-- read access to profile rows on purpose, and approving an organization must not restore it.
do $$ begin
  assert (select count(*) from public.profiles
           where id = 'bbbbbbbb-0000-0000-0000-000000000001') = 0,
    'T89b FAILED: an administrator can read a work account''s profile row';
  assert (select count(*) from public.profiles) = 1,
    'T89b FAILED: an administrator sees more than their own profile row';
end $$;

-- T89c: the approval really did activate the team and write the notifications. Checked outside any
-- client role, because no client is allowed to see this.
reset role;
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  assert (select account_status from public.profiles
           where id = 'bbbbbbbb-0000-0000-0000-000000000001') = 'active',
    'T89c approval should activate the owner account';
  -- Members of OTHER organizations are untouched by this approval.
  assert (select account_status from public.profiles
           where id = 'bbbbbbbb-0000-0000-0000-000000000003') = 'pending',
    'T89c FAILED: approval activated an unrelated account';
  -- The notification comes from a trigger on the row that actually changed.
  assert (select count(*) from public.notifications
           where kind = 'organization_verified'
             and user_id = 'bbbbbbbb-0000-0000-0000-000000000001') = 1, 'T89c notification written';
  assert (select count(*) from public.notifications where org_id = v_org) = 1, 'T89c one recipient';
end $$;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';

-- T90: only an administrator may review a business.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  begin
    perform public.admin_review_organization(v_org, 'verified', 'self approved');
    raise exception 'T90 FAILED: a company approved itself';
  exception when insufficient_privilege then null;
    when others then
      if sqlerrm like 'T90 FAILED%' then raise; end if;
      assert sqlerrm like '%not authorized%', 'T90 wrong error: ' || sqlerrm;
  end;
end $$;

-- ===== Team management =====
-- T91: invite a recruiter and an analyst; ownership can never be invited.
do $$
declare
  v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  perform public.org_invite_member(v_org, 'c2@acme.test', 'recruiter', 'Talent Partner');
  perform public.org_invite_member(v_org, 'c4@acme.test', 'analyst', null);
  begin
    perform public.org_invite_member(v_org, 'someone@acme.test', 'owner', null);
    raise exception 'T91 FAILED: owner role was invited';
  exception when others then
    if sqlerrm like 'T91 FAILED%' then raise; end if;
  end;
  assert (select count(*) from public.organization_invitations where org_id = v_org) = 2, 'T91 two invitations';
end $$;

-- T92a: an outsider cannot even READ an invitation row, so a token does not leak through the API.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$ begin
  assert (select count(*) from public.organization_invitations) = 0,
    'T92a FAILED: an outsider read an invitation row';
  assert (select token from public.organization_invitations where email = 'c2@acme.test') is null,
    'T92a FAILED: an outsider read an invitation token';
end $$;

-- T92b: even a token that leaked some other way is bound to the email it was sent to. Read it
-- outside any client role (the way a leak would happen), then try to redeem it as the wrong person.
reset role;
-- Preserve Acme's ID before switching to a caller who cannot read the organization directory.
-- This shared session-local fixture is used by T92b and the later cross-organization tests.
create temp table p_cross_org (org_id uuid primary key);
insert into pg_temp.p_cross_org select id from public.organizations where slug = 'acme-robotics';
grant select on pg_temp.p_cross_org to authenticated;

-- A session-local temp table stands in for "the token leaked out of band". It is not covered by
-- RLS, so the test can hand the token to the wrong account the way an attacker would.
create temp table leaked (token text);
insert into leaked select token from public.organization_invitations where email = 'c2@acme.test';
grant select on leaked to authenticated;

set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare v_token text := (select token from leaked);
begin
  assert v_token is not null, 'T92b fixture: no token staged';
  begin
    perform public.org_accept_invitation(v_token);
    raise exception 'T92b FAILED: a leaked invitation was redeemed by the wrong account';
  exception when others then
    if sqlerrm like 'T92b FAILED%' then raise; end if;
    assert sqlerrm like '%different email%', 'T92b wrong error: ' || sqlerrm;
  end;
  -- Cara did not become a member of Acme.
  assert public.org_role_of((select org_id from pg_temp.p_cross_org)) is null,
    'T92b FAILED: outsider joined the organization';
end $$;

-- T93: the right person redeems it and lands in the correct role, and joining a VERIFIED
-- organization activates their account.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_token text;
  v_org uuid;
  v_count int;
begin
  -- An invitee cannot read the invitations table directly...
  assert (select count(*) from public.organization_invitations) = 0,
    'T93 FAILED: an invitee read the invitations table directly';
  -- ...but my_invitations() returns the ones addressed to their own email, with the token.
  select count(*) into v_count from public.my_invitations();
  assert v_count = 1, 'T93 expected exactly one invitation, got ' || v_count;
  select token into v_token from public.my_invitations();
  assert v_token is not null, 'T93 token returned';
  v_org := public.org_accept_invitation(v_token);
  assert (select role from public.organization_members
           where org_id = v_org and user_id = auth.uid()) = 'recruiter', 'T93 role from invitation';
  assert (select account_status from public.profiles where id = auth.uid()) = 'active',
    'T93 joining a verified organization activates the account';
  -- T93b: a token is single use.
  begin
    perform public.org_accept_invitation(v_token);
    raise exception 'T93 FAILED: token reused';
  exception when others then
    if sqlerrm like 'T93 FAILED%' then raise; end if;
    assert sqlerrm like '%already been used%', 'T93b wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000004';
do $$
declare v_token text;
begin
  select token into v_token from public.my_invitations();
  perform public.org_accept_invitation(v_token);
end $$;

-- T93c: my_invitations() shows only invitations addressed to the signed-in account, never
-- somebody else's.
do $$ begin
  assert (select count(*) from public.my_invitations()) = 0,
    'T93c FAILED: a redeemed or foreign invitation is still listed';
end $$;

-- T94: the capability matrix is exactly what the specification says, for every role.
do $$ begin
  -- Only owner and company_admin manage the team and the organization profile.
  assert      public.org_role_can('owner',         'org.members');
  assert      public.org_role_can('company_admin', 'org.members');
  assert not  public.org_role_can('recruiter',     'org.members');
  assert not  public.org_role_can('hiring_manager','org.members');
  assert not  public.org_role_can('interviewer',   'org.members');
  assert not  public.org_role_can('analyst',       'org.members');
  -- Only the owner can delete the organization or transfer ownership.
  assert      public.org_role_can('owner',         'org.delete');
  assert not  public.org_role_can('company_admin', 'org.delete');
  -- Recruiters write vacancies; hiring managers and below do not.
  assert      public.org_role_can('recruiter',      'job.write');
  assert not  public.org_role_can('hiring_manager', 'job.write');
  assert not  public.org_role_can('analyst',        'job.write');
  assert not  public.org_role_can('interviewer',    'job.write');
  -- An analyst reads numbers and nothing about a person.
  assert      public.org_role_can('analyst',     'analytics.view');
  assert not  public.org_role_can('analyst',     'applicant.view');
  assert not  public.org_role_can('analyst',     'candidate.search');
  assert not  public.org_role_can('analyst',     'message.send');
  -- An interviewer evaluates, and sees no pipeline and no other evaluations.
  assert      public.org_role_can('interviewer', 'interview.evaluate');
  assert not  public.org_role_can('interviewer', 'applicant.view');
  assert not  public.org_role_can('interviewer', 'interview.manage');
  assert not  public.org_role_can('interviewer', 'evaluation.read.all');
  assert not  public.org_role_can('interviewer', 'analytics.view');
  -- Candidate search is for senior recruiting roles only.
  assert      public.org_role_can('recruiter',      'candidate.search');
  assert not  public.org_role_can('hiring_manager', 'candidate.search');
  -- An unknown capability is never granted.
  assert not  public.org_role_can('owner', 'totally.made.up');
end $$;

-- T95: a recruiter cannot invite, re-role or remove anybody.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  assert public.org_role_of(v_org) = 'recruiter', 'T95 fixture: expected recruiter';
  begin
    perform public.org_invite_member(v_org, 'x@acme.test', 'recruiter', null);
    raise exception 'T95 FAILED: a recruiter invited someone';
  exception when others then
    if sqlerrm like 'T95 FAILED%' then raise; end if;
    assert sqlerrm like '%does not allow%', 'T95 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.org_set_member_role(v_org, 'bbbbbbbb-0000-0000-0000-000000000004', 'company_admin');
    raise exception 'T95 FAILED: a recruiter changed a role';
  exception when others then
    if sqlerrm like 'T95 FAILED%' then raise; end if;
  end;
end $$;

-- T96: an owner cannot be demoted or removed while they are the only owner, and nobody can change
-- their own role.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  begin
    perform public.org_set_member_role(v_org, auth.uid(), 'recruiter');
    raise exception 'T96 FAILED: changed own role';
  exception when others then
    if sqlerrm like 'T96 FAILED%' then raise; end if;
    assert sqlerrm like '%your own role%', 'T96 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.org_set_member_status(v_org, auth.uid(), 'removed');
    raise exception 'T96 FAILED: removed self';
  exception when others then
    if sqlerrm like 'T96 FAILED%' then raise; end if;
  end;
  -- Promoting a member to owner has to go through the transfer action.
  begin
    perform public.org_set_member_role(v_org, 'bbbbbbbb-0000-0000-0000-000000000002', 'owner');
    raise exception 'T96 FAILED: owner assigned directly';
  exception when others then
    if sqlerrm like 'T96 FAILED%' then raise; end if;
    assert sqlerrm like '%transfer%', 'T96 wrong transfer error: ' || sqlerrm;
  end;
end $$;

-- T97: ownership transfer swaps the two roles and leaves exactly one owner.
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  perform public.org_transfer_ownership(v_org, 'bbbbbbbb-0000-0000-0000-000000000002');
  assert (select role from public.organization_members
           where org_id = v_org and user_id = 'bbbbbbbb-0000-0000-0000-000000000002') = 'owner', 'T97 new owner';
  assert (select role from public.organization_members
           where org_id = v_org and user_id = 'bbbbbbbb-0000-0000-0000-000000000001') = 'company_admin',
    'T97 old owner becomes company admin';
  assert (select count(*) from public.organization_members
           where org_id = v_org and role = 'owner' and status = 'active') = 1, 'T97 exactly one owner';
  -- Put it back so later files start from a predictable state.
  perform public.org_transfer_ownership(v_org, 'bbbbbbbb-0000-0000-0000-000000000001');
exception when others then
  -- The transfer back is run by the new owner, so do it in a second step below if needed.
  if sqlerrm like 'T97%' then raise; end if;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_org uuid := (select id from public.organizations where slug = 'acme-robotics');
begin
  if public.org_role_of(v_org) = 'owner' then
    perform public.org_transfer_ownership(v_org, 'bbbbbbbb-0000-0000-0000-000000000001');
  end if;
  assert (select role from public.organization_members
           where org_id = v_org and user_id = 'bbbbbbbb-0000-0000-0000-000000000001') = 'owner',
    'T97b ownership restored';
end $$;

-- ===== Cross-organization isolation =====
-- Reuse pg_temp.p_cross_org, created before T92b while running as the database test owner.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';

-- T98: Cara builds a rival organization and can see nothing of Acme's private records.
do $$
declare v_org uuid;
begin
  perform public.company_accept_employer_terms('2026-11-28-v1');
  v_org := public.company_create_organization('Rival Dynamics', 'https://rival.test', 'Software',
                                              '11-50', 'jobs@rival.test', 'REG-99', null, 'Surat', 'India');
  assert not public.is_org_member((select org_id from pg_temp.p_cross_org)),
    'T98 not a member of Acme';
  assert public.org_role_of((select org_id from pg_temp.p_cross_org)) is null,
    'T98 no role in Acme';
  -- The verified employer directory is not public; scoped company/admin RPCs supply
  -- only the data their caller is entitled to see. Private records remain inaccessible.
  assert (select count(*) from public.organization_documents
           where org_id = (select org_id from pg_temp.p_cross_org)) = 0,
    'T98 FAILED: read another organization''s verification documents';
  assert (select count(*) from public.organization_members
           where org_id = (select org_id from pg_temp.p_cross_org)) = 0,
    'T98 FAILED: read another organization''s roster';
  assert (select count(*) from public.organization_invitations
           where org_id = (select org_id from pg_temp.p_cross_org)) = 0,
    'T98 FAILED: read another organization''s invitations';
end $$;

-- T99: Cara cannot act on Acme through any of the write functions.
do $$
declare v_acme uuid := (select org_id from pg_temp.p_cross_org);
begin
  begin
    perform public.company_update_organization(v_acme, '{"name":"Hijacked"}'::jsonb);
    raise exception 'T99 FAILED: edited another organization';
  exception when others then
    if sqlerrm like 'T99 FAILED%' then raise; end if;
    assert sqlerrm like '%not a member%', 'T99 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.org_invite_member(v_acme, 'me@rival.test', 'company_admin', null);
    raise exception 'T99 FAILED: invited self into another organization';
  exception when others then
    if sqlerrm like 'T99 FAILED%' then raise; end if;
  end;
  begin
    perform public.org_list_members(v_acme);
    raise exception 'T99 FAILED: listed another organization''s members';
  exception when others then
    if sqlerrm like 'T99 FAILED%' then raise; end if;
  end;
  assert not public.is_org_member(v_acme), 'T99 caller remains outside Acme';
end $$;

-- T100: a work account cannot touch the Candidate Side's own tables.
do $$ begin
  assert not public.is_active_student(), 'T100 a work account is not a student';
  begin
    insert into public.student_profiles (user_id, college) values (auth.uid(), 'Nowhere');
    raise exception 'T100 FAILED: a company account created a student profile';
  exception when others then
    if sqlerrm like 'T100 FAILED%' then raise; end if;
  end;
end $$;

-- T101: the ordinary job seeker is unaffected by any of this and still owns their own data.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert public.is_active_student(), 'T101 student still active';
  assert not public.is_work_account(), 'T101 student is not a work account';
  insert into public.student_profiles (user_id, college) values (auth.uid(), 'IIT Bombay');
  assert (select count(id) from public.organizations) = 0, 'T101 cannot query the public employer directory directly';
  -- A candidate never sees an employer's verification paperwork.
  assert (select count(*) from public.organization_documents) = 0,
    'T101 FAILED: a candidate read verification documents';
end $$;

reset role;
\echo 'ALL ORGANIZATION TESTS PASSED'
