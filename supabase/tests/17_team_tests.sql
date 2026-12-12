-- Phase 8: team management. Runs after 16. Uses Nova Labs (owner Hana, recruiter Ivan).
\set ON_ERROR_STOP on
reset role;

insert into auth.users (id, email, raw_user_meta_data, email_confirmed_at) values
  ('99999999-0000-0000-0000-000000000001', 'gita@nova.test',
   '{"account_kind":"work","full_name":"Gita Admin","designation":"People Ops"}'::jsonb, now()),
  ('99999999-0000-0000-0000-000000000002', 'raj@nova.test',
   '{"account_kind":"work","full_name":"Raj Recruiter","designation":"Recruiter"}'::jsonb, now());

create temp table p8 (k text primary key, v text);
insert into p8 select 'nova', id::text from public.organizations where slug = 'nova-labs';
grant select, insert, update on p8 to authenticated;

-- T260: the owner invites a company admin; a recruiter cannot invite anyone.
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000002';
do $$ begin
  begin
    perform public.org_invite_member((select v::uuid from p8 where k = 'nova'), 'x@nova.test', 'analyst', null);
    raise exception 'T260 FAILED: recruiter invited';
  exception when others then
    if sqlerrm like 'T260 FAILED%' then raise; end if;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$
declare v_id uuid;
begin
  v_id := public.org_invite_member((select v::uuid from p8 where k = 'nova'), '  Gita@Nova.test ', 'company_admin', 'People Ops');
  insert into p8 values ('inv_gita', v_id::text);
  assert (select state from public.org_list_invitations((select v::uuid from p8 where k = 'nova'))
           where invitation_id = v_id) = 'open', 'T260 open';
end $$;

-- T261: Gita already has an account, so she is told in the app, and accepts.
reset role;
set role authenticated;
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000000001';
do $$
declare v_link text;
begin
  select link into v_link from public.my_notifications()
   where kind = 'team_invitation' order by created_at desc limit 1;
  assert v_link like '/company/join?token=%', 'T261 notified with link';
  perform public.org_accept_invitation(substr(v_link, length('/company/join?token=') + 1));
  assert public.org_role_of((select v::uuid from p8 where k = 'nova')) = 'company_admin', 'T261 joined as company admin';
end $$;

-- T262: a company admin manages everyone except company admins and the owner.
do $$
declare v_org uuid := (select v::uuid from p8 where k = 'nova'); v_id uuid;
begin
  v_id := public.org_invite_member(v_org, 'raj@nova.test', 'recruiter', null);
  insert into p8 values ('inv_raj', v_id::text);
  begin
    perform public.org_invite_member(v_org, 'boss@nova.test', 'company_admin', null);
    raise exception 'T262 FAILED: company admin invited a company admin';
  exception when others then
    if sqlerrm like 'T262 FAILED%' then raise; end if;
    assert sqlerrm like 'Only the owner%', 'T262 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.org_set_member_role(v_org, 'eeeeeeee-0000-0000-0000-000000000002', 'company_admin');
    raise exception 'T262 FAILED: company admin promoted to company admin';
  exception when others then
    if sqlerrm like 'T262 FAILED%' then raise; end if;
  end;
  begin
    perform public.org_set_member_status(v_org, 'eeeeeeee-0000-0000-0000-000000000001', 'suspended');
    raise exception 'T262 FAILED: company admin suspended the owner';
  exception when others then
    if sqlerrm like 'T262 FAILED%' then raise; end if;
  end;
  perform public.org_set_member_role(v_org, 'eeeeeeee-0000-0000-0000-000000000002', 'hiring_manager');
  perform public.org_set_member_role(v_org, 'eeeeeeee-0000-0000-0000-000000000002', 'recruiter');
end $$;

-- T263: an open invitation blocks a duplicate; resend is rate limited and rotates the link.
do $$
declare v_org uuid := (select v::uuid from p8 where k = 'nova'); v_inv uuid := (select v::uuid from p8 where k = 'inv_raj');
begin
  begin
    perform public.org_invite_member(v_org, 'RAJ@nova.test', 'analyst', null);
    raise exception 'T263 FAILED: duplicate open invitation';
  exception when others then
    if sqlerrm like 'T263 FAILED%' then raise; end if;
    assert sqlerrm like '%Resend it instead%', 'T263 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.org_resend_invitation(v_inv);
    raise exception 'T263 FAILED: resent immediately';
  exception when others then
    if sqlerrm like 'T263 FAILED%' then raise; end if;
    assert sqlerrm like '%10 minutes%', 'T263 wrong error: ' || sqlerrm;
  end;
  assert not (select can_resend from public.org_list_invitations(v_org) where invitation_id = v_inv), 'T263 can_resend false';
  insert into p8 select 'old_token', token from public.org_list_invitations(v_org) where invitation_id = v_inv;
end $$;

reset role;
update public.organization_invitations set last_sent_at = now() - interval '11 minutes'
 where id = (select v::uuid from p8 where k = 'inv_raj');

set role authenticated;
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select v::uuid from p8 where k = 'nova'); v_inv uuid := (select v::uuid from p8 where k = 'inv_raj'); r record;
begin
  perform public.org_resend_invitation(v_inv);
  select * into r from public.org_list_invitations(v_org) where invitation_id = v_inv;
  assert r.token <> (select v from p8 where k = 'old_token'), 'T263 token rotated';
  assert r.send_count = 2 and r.expires_at > now() + interval '13 days', 'T263 expiry restarted';
  insert into p8 values ('new_token', r.token);
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000000002';
do $$ begin
  begin
    perform public.org_accept_invitation((select v from p8 where k = 'old_token'));
    raise exception 'T263 FAILED: old link still works';
  exception when others then
    if sqlerrm like 'T263 FAILED%' then raise; end if;
    assert sqlerrm like '%not valid%', 'T263 wrong error: ' || sqlerrm;
  end;
end $$;

-- T264: an expired invitation hides its link, cannot be accepted, and does not block a new one.
reset role;
update public.organization_invitations set expires_at = now() - interval '1 minute'
 where id = (select v::uuid from p8 where k = 'inv_raj');

set role authenticated;
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000000002';
do $$ begin
  begin
    perform public.org_accept_invitation((select v from p8 where k = 'new_token'));
    raise exception 'T264 FAILED: accepted an expired invitation';
  exception when others then
    if sqlerrm like 'T264 FAILED%' then raise; end if;
    assert sqlerrm like '%expired%', 'T264 wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select v::uuid from p8 where k = 'nova'); r record; v_new uuid;
begin
  select * into r from public.org_list_invitations(v_org) where invitation_id = (select v::uuid from p8 where k = 'inv_raj');
  assert r.state = 'expired' and r.token is null, 'T264 expired state hides the link';
  v_new := public.org_invite_member(v_org, 'raj@nova.test', 'recruiter', null);
  assert (select state from public.org_list_invitations(v_org, true)
           where invitation_id = (select v::uuid from p8 where k = 'inv_raj')) = 'revoked', 'T264 old one withdrawn';
  update p8 set v = v_new::text where k = 'inv_raj';
end $$;

-- T265: resending stops after five.
reset role;
update public.organization_invitations set send_count = 6, last_sent_at = now() - interval '1 hour'
 where id = (select v::uuid from p8 where k = 'inv_raj');
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$ begin
  begin
    perform public.org_resend_invitation((select v::uuid from p8 where k = 'inv_raj'));
    raise exception 'T265 FAILED: resent a sixth time';
  exception when others then
    if sqlerrm like 'T265 FAILED%' then raise; end if;
    assert sqlerrm like '%5 times%', 'T265 wrong error: ' || sqlerrm;
  end;
end $$;

-- T266: another company cannot see or touch Nova's invitations.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$ begin
  assert not exists (select 1 from public.organization_invitations
                      where org_id = (select v::uuid from p8 where k = 'nova')), 'T266 FAILED: rows visible';
  begin
    perform public.org_list_invitations((select v::uuid from p8 where k = 'nova'));
    raise exception 'T266 FAILED: listed';
  exception when others then if sqlerrm like 'T266 FAILED%' then raise; end if;
  end;
  begin
    perform public.org_revoke_invitation((select v::uuid from p8 where k = 'inv_raj'));
    raise exception 'T266 FAILED: revoked';
  exception when others then if sqlerrm like 'T266 FAILED%' then raise; end if;
  end;
end $$;

-- T267: removing a member detaches them and cannot be silently undone.
reset role;
do $$
declare v_job uuid;
begin
  insert into public.jobs (org_id, title, description, employment_type, work_arrangement, hiring_manager_id)
  values ((select v::uuid from p8 where k = 'nova'), 'Lab Technician',
          'Run experiments, keep the lab in order and record results for the research team.',
          'full_time', 'on_site', 'eeeeeeee-0000-0000-0000-000000000002')
  returning id into v_job;
  insert into p8 values ('job', v_job::text);
end $$;

set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select v::uuid from p8 where k = 'nova');
begin
  perform public.org_set_member_status(v_org, 'eeeeeeee-0000-0000-0000-000000000002', 'removed');
  assert (select hiring_manager_id from public.test_job_row((select v::uuid from p8 where k = 'job'))) is null,
    'T267 hiring manager cleared';
  begin
    perform public.org_set_member_status(v_org, 'eeeeeeee-0000-0000-0000-000000000002', 'active');
    raise exception 'T267 FAILED: removed member reactivated';
  exception when others then
    if sqlerrm like 'T267 FAILED%' then raise; end if;
    assert sqlerrm like '%Invite them again%', 'T267 wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000002';
do $$ begin
  assert public.org_role_of((select v::uuid from p8 where k = 'nova')) is null, 'T267 FAILED: removed member keeps a role';
  begin
    perform public.company_list_jobs((select v::uuid from p8 where k = 'nova'), null);
    raise exception 'T267 FAILED: removed member listed jobs';
  exception when others then if sqlerrm like 'T267 FAILED%' then raise; end if;
  end;
end $$;

-- T268: leaving. The owner cannot leave without transferring; a company admin can.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000001';
do $$ begin
  begin
    perform public.org_leave_organization((select v::uuid from p8 where k = 'nova'));
    raise exception 'T268 FAILED: owner left';
  exception when others then
    if sqlerrm like 'T268 FAILED%' then raise; end if;
    assert sqlerrm like 'Transfer ownership%', 'T268 wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = '99999999-0000-0000-0000-000000000001';
do $$ begin
  perform public.org_leave_organization((select v::uuid from p8 where k = 'nova'));
  assert public.org_role_of((select v::uuid from p8 where k = 'nova')) is null, 'T268 left';
end $$;

reset role;
do $$ begin
  assert exists (select 1 from public.audit_logs where action = 'organization.invitation_resent'), 'T268 resend audited';
  assert exists (select 1 from public.audit_logs where action = 'organization.member_left'), 'T268 leave audited';
end $$;

\echo 'ALL TEAM MANAGEMENT TESTS PASSED'
