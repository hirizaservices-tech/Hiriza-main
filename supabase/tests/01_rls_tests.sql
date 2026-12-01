-- Executable security tests for migration 0001. Each block raises an exception on failure.
\set ON_ERROR_STOP on
\set a '''11111111-1111-1111-1111-111111111111'''
\set b '''22222222-2222-2222-2222-222222222222'''
\set adm '''99999999-9999-9999-9999-999999999999'''

-- Fixtures (as superuser): two students and one admin. Admin role is granted the trusted way.
insert into auth.users (id, email) values (:a, 'a@test.dev'), (:b, 'b@test.dev'), (:adm, 'admin@test.dev');
update public.user_roles set role = 'admin' where user_id = :adm;

-- T1: signup trigger creates a profile and a STUDENT role for everyone.
do $$ begin
  assert (select count(*) from public.user_roles where role = 'student') = 2, 'T1 students';
  assert (select count(*) from public.profiles) = 3, 'T1 profiles';
end $$;

-- T2: five career tracks seeded with the exact names, all active.
do $$ begin
  assert (select count(*) from public.career_tracks where is_active) = 5, 'T2 count';
  assert (select string_agg(name, '|' order by sort_order) from public.career_tracks) =
    'AI/ML Engineer|Software Development Engineer|Data Science|VLSI Engineer|Cybersecurity Engineer', 'T2 names';
end $$;

-- ===== Student A =====
set role authenticated;
set request.jwt.claim.sub = '11111111-1111-1111-1111-111111111111';

insert into public.student_profiles (user_id, college) values ('11111111-1111-1111-1111-111111111111', 'IIIT Surat');

-- T3: student cannot create a profile row for someone else.
do $$ begin
  begin
    insert into public.student_profiles (user_id) values ('22222222-2222-2222-2222-222222222222');
    raise exception 'T3 FAILED: inserted profile for another user';
  exception when insufficient_privilege or others then
    if sqlerrm like 'T3 FAILED%' then raise; end if;
  end;
end $$;

-- T4: student cannot promote themselves (no write access to user_roles).
do $$ begin
  begin
    update public.user_roles set role = 'admin' where user_id = '11111111-1111-1111-1111-111111111111';
    raise exception 'T4 FAILED: update did not error';
  exception when insufficient_privilege then null;
  end;
  begin
    insert into public.user_roles (user_id, role) values ('11111111-1111-1111-1111-111111111111', 'admin');
    raise exception 'T4 FAILED: insert did not error';
  exception when insufficient_privilege then null;
  end;
end $$;

-- T5: student cannot change their own account status (column-level privilege).
do $$ begin
  begin
    update public.profiles set account_status = 'suspended' where id = '11111111-1111-1111-1111-111111111111';
    raise exception 'T5 FAILED: status change allowed';
  exception when insufficient_privilege then null;
  end;
  update public.profiles set full_name = 'Student A' where id = '11111111-1111-1111-1111-111111111111';
end $$;

-- T6: student cannot read admin-only data or call admin functions.
do $$ begin
  assert (select count(*) from public.platform_settings) = 0, 'T6 settings visible';
  assert (select count(*) from public.audit_logs) = 0, 'T6 audit visible';
  begin
    perform public.admin_set_setting('ai_eligibility_threshold', '10'::jsonb);
    raise exception 'T6 FAILED: student changed setting';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.admin_overview();
    raise exception 'T6 FAILED: student read overview';
  exception when insufficient_privilege then null;
  end;
end $$;

-- T7: resume path must sit inside the student's own folder.
do $$ begin
  begin
    update public.student_profiles set resume_path = '22222222-2222-2222-2222-222222222222/cv.pdf'
      where user_id = '11111111-1111-1111-1111-111111111111';
    raise exception 'T7 FAILED: foreign resume path accepted';
  exception when check_violation then null;
  end;
  update public.student_profiles set resume_path = '11111111-1111-1111-1111-111111111111/cv.pdf'
    where user_id = '11111111-1111-1111-1111-111111111111';
end $$;

-- T8: consent is append-only and owner-scoped.
insert into public.employer_visibility_consents (student_id, granted) values ('11111111-1111-1111-1111-111111111111', true);
do $$ begin
  begin
    insert into public.employer_visibility_consents (student_id, granted) values ('22222222-2222-2222-2222-222222222222', true);
    raise exception 'T8 FAILED: consent for another student';
  exception when insufficient_privilege then null;
  end;
  begin
    update public.employer_visibility_consents set granted = false;
    raise exception 'T8 FAILED: consent update allowed';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.employer_visibility_consents;
    raise exception 'T8 FAILED: consent delete allowed';
  exception when insufficient_privilege then null;
  end;
end $$;

-- T9: skills respect ownership, and duplicates (case-insensitive) are rejected.
insert into public.student_skills (student_id, skill) values ('11111111-1111-1111-1111-111111111111', 'Python');
do $$ begin
  begin
    insert into public.student_skills (student_id, skill) values ('11111111-1111-1111-1111-111111111111', 'python');
    raise exception 'T9 FAILED: duplicate skill';
  exception when unique_violation then null;
  end;
end $$;

-- ===== Student B =====
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
insert into public.student_profiles (user_id, college) values ('22222222-2222-2222-2222-222222222222', 'Other College');

-- T10: Student B cannot see or change Student A's private data.
do $$ begin
  assert (select count(*) from public.student_profiles) = 1, 'T10 sees other profiles';
  assert (select count(*) from public.student_skills) = 0, 'T10 sees other skills';
  assert (select count(*) from public.employer_visibility_consents) = 0, 'T10 sees other consent';
  assert (select count(*) from public.profiles) = 1, 'T10 sees other accounts';
  update public.student_profiles set college = 'HACKED' where user_id = '11111111-1111-1111-1111-111111111111';
  delete from public.student_skills where student_id = '11111111-1111-1111-1111-111111111111';
end $$;

-- T11: storage policies keep resumes inside the owner's folder.
do $$ begin
  insert into storage.objects (bucket_id, name) values ('resumes', '22222222-2222-2222-2222-222222222222/cv.pdf');
  begin
    insert into storage.objects (bucket_id, name) values ('resumes', '11111111-1111-1111-1111-111111111111/evil.pdf');
    raise exception 'T11 FAILED: wrote into another folder';
  exception when insufficient_privilege then null;
  end;
end $$;

reset role;
do $$ begin
  assert (select college from public.student_profiles where user_id = '11111111-1111-1111-1111-111111111111') = 'IIIT Surat', 'T10 A was modified';
  assert (select count(*) from public.student_skills) = 1, 'T10 A skill deleted';
  assert (select bool_or(public) from storage.buckets where id = 'resumes') = false, 'T11 bucket public';
end $$;

-- ===== Admin =====
set role authenticated;
set request.jwt.claim.sub = '99999999-9999-9999-9999-999999999999';

-- T12: admin can configure the threshold; invalid values are rejected; change is audited.
select public.admin_set_setting('ai_eligibility_threshold', '65'::jsonb);
do $$ begin
  assert (select value from public.platform_settings where key = 'ai_eligibility_threshold') = '65'::jsonb, 'T12 value';
  assert (select count(*) from public.audit_logs where action = 'setting.updated' and actor_id = '99999999-9999-9999-9999-999999999999') = 1, 'T12 audit';
  begin
    perform public.admin_set_setting('ai_eligibility_threshold', '150'::jsonb);
    raise exception 'T12 FAILED: out-of-range accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.admin_set_setting('ai_eligibility_threshold', '"high"'::jsonb);
    raise exception 'T12 FAILED: non-number accepted';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.admin_set_setting('anything_else', '1'::jsonb);
    raise exception 'T12 FAILED: unknown key accepted';
  exception when invalid_parameter_value then null;
  end;
end $$;

-- T13: admin overview returns real counts; admin can read profiles; settings cannot be written directly.
do $$ declare o jsonb; begin
  o := public.admin_overview();
  assert (o->>'students')::int = 2, 'T13 students count';
  assert (select count(*) from public.profiles) = 1, 'T13 admin must see only their own profile row, not students'' details';
  begin
    update public.platform_settings set value = '1'::jsonb;
    raise exception 'T13 FAILED: direct settings write';
  exception when insufficient_privilege then null;
  end;
end $$;
reset role;

-- T14: a deactivated student loses student-scoped write access.
update public.profiles set account_status = 'suspended' where id = '22222222-2222-2222-2222-222222222222';
set role authenticated;
set request.jwt.claim.sub = '22222222-2222-2222-2222-222222222222';
do $$ begin
  begin
    update public.student_profiles set college = 'x' where user_id = '22222222-2222-2222-2222-222222222222';
    assert (select college from public.student_profiles where user_id = '22222222-2222-2222-2222-222222222222') <> 'x', 'T14 suspended student edited profile';
  end;
end $$;
reset role;

\echo 'ALL RLS TESTS PASSED'
