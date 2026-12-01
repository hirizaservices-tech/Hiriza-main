-- Phase 9: company settings. Runs after 17.
\set ON_ERROR_STOP on
reset role;
create temp table p9 (k text primary key, v text);
insert into p9 select 'acme', id::text from public.organizations where slug = 'acme-robotics';
insert into p9 select 'job', id::text from public.test_jobs() where title = 'Data Platform Engineer';
update public.organizations set company_size = '51-200' where slug = 'acme-robotics' and company_size is null;
grant select, insert on p9 to authenticated;

-- T270: an owner edits settings; bad input is refused with a clear message.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select v::uuid from p9 where k = 'acme'); s jsonb;
begin
  s := public.company_get_settings(v_org);
  assert s ->> 'timezone' = 'Asia/Kolkata' and (s ->> 'can_edit')::boolean, 'T270 defaults';
  s := public.company_update_settings(v_org, '{"timezone":"Europe/London","default_salary_currency":" usd ","default_interview_minutes":60}');
  assert s ->> 'timezone' = 'Europe/London' and s ->> 'default_salary_currency' = 'USD'
     and (s ->> 'default_interview_minutes')::int = 60, 'T270 saved';
  begin
    perform public.company_update_settings(v_org, '{"timezone":"Mars/Olympus"}');
    raise exception 'T270 FAILED: bad timezone';
  exception when others then
    if sqlerrm like 'T270 FAILED%' then raise; end if;
    assert sqlerrm like '%time zone%', 'T270 tz error: ' || sqlerrm;
  end;
  begin
    perform public.company_update_settings(v_org, '{"plan":"premium"}');
    raise exception 'T270 FAILED: unknown key';
  exception when others then
    if sqlerrm like 'T270 FAILED%' then raise; end if;
    assert sqlerrm like '%cannot be changed here%', 'T270 key error: ' || sqlerrm;
  end;
  begin
    perform public.company_update_settings(v_org, '{"show_website":"maybe"}');
    raise exception 'T270 FAILED: non-boolean';
  exception when others then if sqlerrm like 'T270 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_update_settings(v_org, '{"default_interview_minutes":5}');
    raise exception 'T270 FAILED: out of range';
  exception when others then
    if sqlerrm like 'T270 FAILED%' then raise; end if;
    assert sqlerrm like '%not valid%', 'T270 range error: ' || sqlerrm;
  end;
end $$;

-- T271: a recruiter reads but cannot edit; another company can do neither.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_org uuid := (select v::uuid from p9 where k = 'acme');
begin
  assert not (public.company_get_settings(v_org) ->> 'can_edit')::boolean, 'T271 recruiter cannot edit';
  begin
    perform public.company_update_settings(v_org, '{"timezone":"UTC"}');
    raise exception 'T271 FAILED: recruiter edited settings';
  exception when others then if sqlerrm like 'T271 FAILED%' then raise; end if;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$
declare v_org uuid := (select v::uuid from p9 where k = 'acme');
begin
  assert not exists (select 1 from public.organization_settings where org_id = v_org), 'T271 FAILED: rival reads row';
  begin
    perform public.company_get_settings(v_org);
    raise exception 'T271 FAILED: rival read settings';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.company_update_settings(v_org, '{"timezone":"UTC"}');
    raise exception 'T271 FAILED: rival edited settings';
  exception when others then if sqlerrm like 'T271 FAILED%' then raise; end if;
  end;
end $$;

reset role;
do $$ begin
  assert (select timezone from public.organization_settings
           where org_id = (select v::uuid from p9 where k = 'acme')) = 'Europe/London', 'T271 value unchanged by others';
  assert exists (select 1 from public.audit_logs where action = 'organization.settings_changed'), 'T271 audited';
end $$;

-- T272: privacy controls change what candidates see on a vacancy page, not what the team sees.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
select public.company_update_settings((select v::uuid from p9 where k = 'acme'),
  '{"show_company_size":false,"show_office_locations":false,"show_website":false}');

reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000003';
do $$
declare g jsonb;
begin
  g := public.get_job((select v::uuid from p9 where k = 'job'));
  assert g -> 'organization' ->> 'company_size' is null, 'T272 FAILED: size shown';
  assert g -> 'organization' ->> 'website_url' is null, 'T272 FAILED: website shown';
  assert g -> 'organization' -> 'locations' = '[]'::jsonb, 'T272 FAILED: locations shown';
  assert g -> 'job' ->> 'category' = 'engineering' and g -> 'job' ->> 'education_level' = 'bachelors', 'T272 phase 5 fields';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$ begin
  assert public.get_job((select v::uuid from p9 where k = 'job')) -> 'organization' ->> 'company_size' = '51-200', 'T272 team still sees size';
end $$;

-- T273: notification preferences are personal; security notices cannot be silenced.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert (select count(*) from public.my_notification_preferences()) = 9, 'T273 nine categories';
  assert (select locked from public.my_notification_preferences() where category = 'security'), 'T273 security locked';
  perform public.set_my_notification_preference('interviews', false, true);
  begin
    perform public.set_my_notification_preference('security', false, false);
    raise exception 'T273 FAILED: security silenced';
  exception when others then
    if sqlerrm like 'T273 FAILED%' then raise; end if;
    assert sqlerrm like '%cannot be switched off%', 'T273 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.push_notification(auth.uid(), 'security_alert', 'x', 'y', null, null, null, null);
    raise exception 'T273 FAILED: client pushed a notification';
  exception when insufficient_privilege then null;
  end;
end $$;

reset role;
do $$
declare v_before int; v_uid uuid := 'aaaaaaaa-0000-0000-0000-000000000001';
begin
  select count(*) into v_before from public.notifications where user_id = v_uid;
  perform public.push_notification(v_uid, 'interview_scheduled', 'Muted', 'Muted', null, null, null, null);
  assert (select count(*) from public.notifications where user_id = v_uid) = v_before, 'T273 FAILED: muted category delivered';
  perform public.push_notification(v_uid, 'security_alert', 'Password changed', 'x', null, null, null, null);
  assert (select count(*) from public.notifications where user_id = v_uid) = v_before + 1, 'T273 security still delivered';
  -- Someone else's preference is not affected.
  assert not exists (select 1 from public.notification_preferences where user_id <> v_uid and category = 'interviews' and not in_app),
    'T273 FAILED: preference leaked to another user';
end $$;

-- T274: account requests.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_org uuid := (select v::uuid from p9 where k = 'acme'); v_id uuid;
begin
  begin
    perform public.company_create_account_request(v_org, 'delete_organization', 'Please delete the whole organization.');
    raise exception 'T274 FAILED: recruiter asked to delete the organization';
  exception when others then
    if sqlerrm like 'T274 FAILED%' then raise; end if;
    assert sqlerrm like '%does not allow%', 'T274 wrong error: ' || sqlerrm;
  end;
  begin
    perform public.company_create_account_request(v_org, 'other', 'short');
    raise exception 'T274 FAILED: too short';
  exception when others then if sqlerrm like 'T274 FAILED%' then raise; end if;
  end;
  v_id := public.company_create_account_request(v_org, 'close_my_account', 'I am leaving the company and want my account closed.');
  insert into p9 values ('req', v_id::text);
  begin
    perform public.company_create_account_request(v_org, 'close_my_account', 'Asking a second time for the same thing.');
    raise exception 'T274 FAILED: duplicate open request';
  exception when others then
    if sqlerrm like 'T274 FAILED%' then raise; end if;
    assert sqlerrm like '%already have an open request%', 'T274 dup error: ' || sqlerrm;
  end;
  assert (select count(*) from public.company_list_account_requests(v_org)) = 1, 'T274 requester sees own';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare v_org uuid := (select v::uuid from p9 where k = 'acme'); v_id uuid;
begin
  assert exists (select 1 from public.company_list_account_requests(v_org) where not mine), 'T274 owner sees team requests';
  v_id := public.company_create_account_request(v_org, 'delete_organization', 'We are winding down and want to delete Acme.');
  perform public.company_cancel_account_request(v_id);
  begin
    perform public.company_cancel_account_request((select v::uuid from p9 where k = 'req'));
    raise exception 'T274 FAILED: cancelled someone else''s request';
  exception when others then if sqlerrm like 'T274 FAILED%' then raise; end if;
  end;
  begin
    perform public.admin_list_account_requests(null);
    raise exception 'T274 FAILED: company listed all requests';
  exception when insufficient_privilege then null;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$ begin
  assert not exists (select 1 from public.account_requests), 'T274 FAILED: rival reads requests';
  begin
    perform public.company_list_account_requests((select v::uuid from p9 where k = 'acme'));
    raise exception 'T274 FAILED: rival listed';
  exception when insufficient_privilege then null;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000009';
do $$
declare v_req uuid := (select v::uuid from p9 where k = 'req');
begin
  assert exists (select 1 from public.admin_list_account_requests(null) where request_id = v_req), 'T274 admin sees it';
  begin
    perform public.admin_update_account_request(v_req, 'resolved', null);
    raise exception 'T274 FAILED: resolved without a note';
  exception when others then if sqlerrm like 'T274 FAILED%' then raise; end if;
  end;
  perform public.admin_update_account_request(v_req, 'resolved', 'Your account has been closed.');
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$ begin
  assert exists (select 1 from public.my_notifications() where kind = 'account_request'), 'T274 requester told';
  assert (select status from public.company_list_account_requests((select v::uuid from p9 where k = 'acme'))
           where request_id = (select v::uuid from p9 where k = 'req')) = 'resolved', 'T274 status visible';
  -- T275: the person's own account overview.
  assert public.my_account_overview() ->> 'email' = 'c2@acme.test', 'T275 email';
  assert jsonb_array_length(public.my_account_overview() -> 'memberships') = 1, 'T275 memberships';
end $$;

reset role;
\echo 'ALL COMPANY SETTINGS TESTS PASSED'
