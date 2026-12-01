-- Phase 7: eligibility, restricted contact and interview responses. Runs after 15.
\set ON_ERROR_STOP on
reset role;

-- Fixture: a live Acme vacancy with requirements, and candidate s1 (Arjun) with a profile to match.
create temp table p7 (k text primary key, v uuid);
insert into p7 select 'acme', id from public.organizations where slug = 'acme-robotics';
insert into p7 select 'rival', id from public.organizations where slug <> 'acme-robotics'
  and id in (select org_id from public.organization_members where user_id = 'bbbbbbbb-0000-0000-0000-000000000003') limit 1;

do $$
declare v_job uuid; v_org uuid := (select v from p7 where k = 'acme');
begin
  perform public.set_job_actor('admin', 'test fixture');
  insert into public.jobs (org_id, title, description, employment_type, work_arrangement, location_city,
                           location_country, min_experience_years, skills, status, category, education_level,
                           career_track_id, published_at, approved_at, expires_at)
  values (v_org, 'Data Platform Engineer',
          'Build and run the data platform that our robots report into. You will own ingestion and storage.',
          'full_time', 'on_site', 'Pune', 'India', 2, array['Python', 'Docker'], 'published', 'engineering',
          'bachelors',
          (select career_track_id from public.student_profiles where user_id = 'aaaaaaaa-0000-0000-0000-000000000002'),
          now(), now(), now() + interval '30 days')
  returning id into v_job;
  insert into p7 values ('job', v_job);

  update public.student_profiles
     set degree = 'M.Sc Physics', graduation_year = 2023, location = 'Pune, Maharashtra'
   where user_id = 'aaaaaaaa-0000-0000-0000-000000000001';
  insert into public.student_skills (student_id, skill) values ('aaaaaaaa-0000-0000-0000-000000000001', 'python');
  insert into public.student_experiences (student_id, organization, role_title, start_date, end_date)
  values ('aaaaaaaa-0000-0000-0000-000000000001', 'Sensor Co', 'Data intern', date '2021-01-01', date '2023-07-01');

  insert into public.applications (job_id, org_id, candidate_id)
  values (v_job, v_org, 'aaaaaaaa-0000-0000-0000-000000000001')
  returning id into v_job;
  insert into p7 values ('app', v_job);
end $$;
grant select, insert on p7 to authenticated;

-- T250: degree spellings map to levels; unknown text stays unknown.
do $$ begin
  assert public.degree_level('B.Tech CSE') = 'bachelors', 'T250 btech';
  assert public.degree_level('BE Mechanical') = 'bachelors', 'T250 be';
  assert public.degree_level('MSc Physics') = 'masters', 'T250 msc';
  assert public.degree_level('M.Sc Physics') = 'masters', 'T250 m.sc';
  assert public.degree_level('MBA') = 'masters', 'T250 mba';
  assert public.degree_level('PhD Chemistry') = 'doctorate', 'T250 phd';
  assert public.degree_level('Diploma in Mechanical') = 'diploma', 'T250 diploma';
  assert public.degree_level('Class XII') = 'higher_secondary', 'T250 xii';
  assert public.degree_level('Basket weaving') is null, 'T250 unknown';
  assert public.degree_level(null) is null, 'T250 null';
end $$;

-- T251: the recruiter sees an advisory eligibility summary, and no contact details before the shortlist.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  d jsonb;
  c jsonb;
  r record;
  v_app uuid := (select v from p7 where k = 'app');
  v_org uuid := (select v from p7 where k = 'acme');
begin
  d := public.company_get_application(v_app);
  select jsonb_object_agg(x ->> 'key', x ->> 'status') into c from jsonb_array_elements(d -> 'eligibility' -> 'checks') x;
  assert c ->> 'experience' = 'met', 'T251 experience: ' || (c ->> 'experience');
  assert c ->> 'education' = 'met', 'T251 education: ' || (c ->> 'education');
  assert c ->> 'skills' = 'partial', 'T251 skills: ' || (c ->> 'skills');
  assert c ->> 'location' = 'met', 'T251 location: ' || (c ->> 'location');
  assert c ->> 'track' in ('partial', 'unknown', 'met'), 'T251 track';
  assert c ->> 'screening' = 'not_required' and c ->> 'deadline' = 'not_required', 'T251 screening/deadline';
  assert d -> 'eligibility' ->> 'overall' = 'review', 'T251 overall: ' || (d -> 'eligibility' ->> 'overall');
  assert exists (select 1 from jsonb_array_elements(d -> 'eligibility' -> 'checks') x
                  where x ->> 'key' = 'skills' and x ->> 'detail' like '%Missing: Docker%'), 'T251 missing skill named';

  assert (d -> 'candidate' ->> 'email') is null and (d -> 'candidate' ->> 'phone') is null, 'T251 FAILED: contact before shortlist';
  assert not (d -> 'candidate' ->> 'contact_released')::boolean, 'T251 contact flag';
  select * into r from public.company_list_applications(v_org, (select v from p7 where k = 'job'), null, null, 50, 0);
  assert r.candidate_email is null, 'T251 FAILED: list leaked email';
  -- The email cannot be probed through search either.
  assert not exists (select 1 from public.company_list_applications(v_org, (select v from p7 where k = 'job'), null, 's1@', 50, 0)),
    'T251 FAILED: email searchable before release';
  assert public.company_get_candidate(v_org, 'aaaaaaaa-0000-0000-0000-000000000001') ->> 'email' is null, 'T251 FAILED: candidate view leaked email';

  begin
    perform public.application_eligibility(v_app);
    raise exception 'T251 FAILED: eligibility callable directly';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.candidate_contact_released(v_org, 'aaaaaaaa-0000-0000-0000-000000000001');
    raise exception 'T251 FAILED: contact helper callable directly';
  exception when insufficient_privilege then null;
  end;
end $$;

-- T252: shortlisting releases contact in every view.
do $$
declare
  v_app uuid := (select v from p7 where k = 'app');
  v_org uuid := (select v from p7 where k = 'acme');
  r record;
begin
  perform public.company_set_application_status(v_app, 'shortlisted', 'Strong data background.', null);
  assert (public.company_get_application(v_app) -> 'candidate' ->> 'email') is not null, 'T252 detail email';
  assert (public.company_get_application(v_app) -> 'candidate' ->> 'contact_released')::boolean, 'T252 flag';
  select * into r from public.company_list_applications(v_org, (select v from p7 where k = 'job'), null, null, 50, 0);
  assert r.candidate_email is not null, 'T252 list email';
  assert public.company_get_candidate(v_org, 'aaaaaaaa-0000-0000-0000-000000000001') ->> 'email' is not null, 'T252 candidate email';
end $$;

-- T253: other companies and roles without applicant access get nothing.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000003';
do $$ begin
  begin
    perform public.company_get_application((select v from p7 where k = 'app'));
    raise exception 'T253 FAILED: another company read the application';
  exception when others then
    if sqlerrm like 'T253 FAILED%' then raise; end if;
  end;
  assert not exists (select 1 from public.applications where id = (select v from p7 where k = 'app')),
    'T253 FAILED: another company sees the row';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000004';
do $$ begin
  begin
    perform public.company_get_application((select v from p7 where k = 'app'));
    raise exception 'T253 FAILED: analyst read the application';
  exception when others then
    if sqlerrm like 'T253 FAILED%' then raise; end if;
    assert sqlerrm like '%does not allow%', 'T253 analyst wrong error: ' || sqlerrm;
  end;
end $$;

-- T254: an interview request is answered inside HIRIZA.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare v_id uuid;
begin
  v_id := public.company_schedule_interview((select v from p7 where k = 'app'), now() + interval '3 days',
            'Technical round', 'video', 60, 'https://meet.example.com/abc', null, 'Bring a laptop.', null, null);
  insert into p7 values ('iv', v_id);
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000002';
do $$ begin
  begin
    perform public.candidate_respond_interview((select v from p7 where k = 'iv'), 'accepted', null);
    raise exception 'T254 FAILED: another candidate answered';
  exception when others then
    if sqlerrm like 'T254 FAILED%' then raise; end if;
    assert sqlerrm like '%does not exist%', 'T254 wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$
declare r record; v_iv uuid := (select v from p7 where k = 'iv');
begin
  select * into r from public.my_interviews() where interview_id = v_iv;
  assert r.can_respond and r.candidate_response = 'pending', 'T254 pending and open';
  begin
    perform public.candidate_respond_interview(v_iv, 'declined', null);
    raise exception 'T254 FAILED: declined without a note';
  exception when others then
    if sqlerrm like 'T254 FAILED%' then raise; end if;
    assert sqlerrm like '%short note%', 'T254 note error: ' || sqlerrm;
  end;
  begin
    perform public.candidate_respond_interview(v_iv, 'maybe', null);
    raise exception 'T254 FAILED: invalid response';
  exception when others then if sqlerrm like 'T254 FAILED%' then raise; end if;
  end;
  perform public.candidate_respond_interview(v_iv, 'reschedule_requested', 'Any afternoon next week works.');
  select * into r from public.my_interviews() where interview_id = v_iv;
  assert r.candidate_response = 'reschedule_requested' and r.candidate_responded_at is not null, 'T254 stored';
  -- Writing the table directly is still impossible.
  begin
    update public.company_interviews set candidate_response = 'accepted' where id = v_iv;
    raise exception 'T254 FAILED: direct write';
  exception when insufficient_privilege then null;
  end;
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare r record; v_iv uuid := (select v from p7 where k = 'iv');
begin
  assert exists (select 1 from public.my_notifications() where kind = 'interview_response'), 'T254 recruiter notified';
  select * into r from public.company_list_interviews((select v from p7 where k = 'acme'), null, null, null)
   where interview_id = v_iv;
  assert r.candidate_response = 'reschedule_requested' and r.candidate_response_note like 'Any afternoon%', 'T254 team list';
  assert exists (select 1 from jsonb_array_elements(public.company_get_application((select v from p7 where k = 'app')) -> 'interviews') x
                  where x ->> 'candidate_response' = 'reschedule_requested'), 'T254 detail';

  -- T255: a new time resets the answer.
  perform public.company_reschedule_interview(v_iv, now() + interval '8 days', null);
  assert (select candidate_response from public.company_list_interviews((select v from p7 where k = 'acme'), null, null, null)
           where interview_id = v_iv) = 'pending', 'T255 reset after reschedule';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  perform public.candidate_respond_interview((select v from p7 where k = 'iv'), 'accepted', null);
  assert (select candidate_response from public.my_interviews() where interview_id = (select v from p7 where k = 'iv')) = 'accepted', 'T255 accepted';
end $$;

-- T256: a cancelled interview can no longer be answered; rejection withholds contact again.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$ begin
  perform public.company_set_interview_status((select v from p7 where k = 'iv'), 'cancelled', 'Role filled internally.');
  perform public.company_set_application_status((select v from p7 where k = 'app'), 'rejected', 'Role filled internally.', null);
  assert (public.company_get_application((select v from p7 where k = 'app')) -> 'candidate' ->> 'email') is null,
    'T256 FAILED: contact still released after rejection';
end $$;

reset role;
set role authenticated;
set request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000001';
do $$ begin
  assert not (select can_respond from public.my_interviews() where interview_id = (select v from p7 where k = 'iv')), 'T256 closed';
  begin
    perform public.candidate_respond_interview((select v from p7 where k = 'iv'), 'declined', 'No longer needed.');
    raise exception 'T256 FAILED: answered a cancelled interview';
  exception when others then
    if sqlerrm like 'T256 FAILED%' then raise; end if;
    assert sqlerrm like '%no longer open%', 'T256 wrong error: ' || sqlerrm;
  end;
end $$;

reset role;
\echo 'ALL APPLICANT WORKFLOW TESTS PASSED'
