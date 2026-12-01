-- Phases 4 and 5: dashboard scoping and figures, job fields, fraud screening. Runs after 13.
\set ON_ERROR_STOP on
-- Since 0022 the team reads internal job columns through RPCs, not the table.
-- Tests inspect the whole row through this test-only wrapper.
reset role;
create or replace function public.test_job_row(p uuid) returns setof public.jobs
  language sql security definer set search_path = public as $t$ select * from public.jobs where id = p $t$;
grant execute on function public.test_job_row(uuid) to authenticated;
reset role;
create temp table p4 (k text primary key, v uuid);
insert into p4 select 'acme', id from public.organizations where slug = 'acme-robotics';
insert into p4 select 'nova', id from public.organizations where slug = 'nova-labs';
grant select, insert on p4 to authenticated;

-- T230: the analyst gets figures but no candidate names anywhere in the dashboard.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000004';
do $$
declare d jsonb := public.company_dashboard((select v from p4 where k = 'acme'));
begin
  assert (d ->> 'my_role') = 'analyst', 'T230 fixture';
  assert (d ->> 'can_see_candidates')::boolean = false, 'T230 flag';
  assert (d -> 'applications' ->> 'total')::int = 2, 'T230 figures still present';
  assert jsonb_array_length(d -> 'recent_applications') = 0, 'T230 FAILED: analyst received recent applications';
  assert jsonb_array_length(d -> 'upcoming_interviews') = 0, 'T230 FAILED: analyst received interview names';
  assert position('Priya' in d::text) = 0 and position('Rohit' in d::text) = 0,
    'T230 FAILED: a candidate name reached an analyst';
  assert jsonb_array_length(d -> 'recent_activity') = 0, 'T230 analyst has no audit access';
end $$;

-- T231: the interviewer sees only their own interviews and no pipeline figures.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000005';
do $$
declare d jsonb := public.company_dashboard((select v from p4 where k = 'acme'));
begin
  assert (d ->> 'my_role') = 'interviewer', 'T231 fixture';
  assert d -> 'applications' is null, 'T231 FAILED: interviewer received application figures';
  assert d -> 'candidates' is null, 'T231 FAILED: interviewer received candidate figures';
  assert jsonb_array_length(d -> 'recent_applications') = 0, 'T231 no recent applications';
end $$;

-- T232: the owner sees everything, and the new figures are correct, counted as distinct people.
reset role;
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000001';
do $$
declare d jsonb := public.company_dashboard((select v from p4 where k = 'acme'));
begin
  -- Priya withdrew, Rohit was hired: one interested candidate (withdrawn excluded).
  assert (d -> 'candidates' ->> 'interested')::int = 1, 'T232 interested ' || (d -> 'candidates' ->> 'interested');
  -- Rohit reached shortlist and beyond.
  assert (d -> 'candidates' ->> 'shortlisted')::int = 1, 'T232 shortlisted';
  -- Rohit had one scheduled interview.
  assert (d -> 'candidates' ->> 'interview_takers')::int = 1, 'T232 interview takers';
  assert (d -> 'candidates' ->> 'saved')::int = 1, 'T232 saved';
  assert (d -> 'jobs' ->> 'total')::int = 2, 'T232 total jobs';
  assert (d -> 'jobs' ->> 'published')::int = 1, 'T232 published';
  assert (d -> 'jobs') ? 'paused' and (d -> 'jobs') ? 'closed', 'T232 every status present';
  assert jsonb_array_length(d -> 'recent_applications') = 2, 'T232 owner sees applications';
  -- The figures are company-specific: Nova's dashboard is unreachable for Acme.
  begin
    perform public.company_dashboard((select v from p4 where k = 'nova'));
    raise exception 'T232 FAILED: read another organization''s dashboard';
  exception when insufficient_privilege then null;
    when others then if sqlerrm like 'T232 FAILED%' then raise; end if;
  end;
end $$;

-- T233: the screen itself.
reset role;
do $$
declare
  r public.jobs;
  v jsonb;
begin
  r.title := 'Data entry operator';
  r.description := 'Simple work from home role. A refundable security deposit of Rs 2000 is required before joining.';
  v := public.job_fraud_screen(r);
  assert jsonb_array_length(v -> 'blocking') = 1, 'T233 deposit blocked';

  r.description := 'Please share your OTP with our HR team to complete onboarding for this position quickly.';
  v := public.job_fraud_screen(r);
  assert jsonb_array_length(v -> 'blocking') = 1, 'T233 OTP blocked';

  r.description := 'Contact us on WhatsApp: +91 98765 43210 or hr.jobs@gmail.com. Guaranteed income, earn 5000 per day!';
  v := public.job_fraud_screen(r);
  assert jsonb_array_length(v -> 'blocking') >= 1, 'T233 personal phone now blocked';
  assert jsonb_array_length(v -> 'warnings') >= 3, 'T233 additional warnings: ' || (v -> 'warnings')::text;

  r.description := 'Apply at https://wa.me/919876543210 for this job.';
  v := public.job_fraud_screen(r);
  assert jsonb_array_length(v -> 'blocking') >= 2, 'T233 WhatsApp URL and number are blocked';

  r.description := 'Build the control plane for our robots with a small, friendly platform team in Pune.';
  r.experience_level := 'entry'; r.salary_period := 'year'; r.salary_min := 600000; r.salary_max := 900000;
  v := public.job_fraud_screen(r);
  assert jsonb_array_length(v -> 'blocking') = 0 and jsonb_array_length(v -> 'warnings') = 0,
    'T233 FAILED: an ordinary advert was flagged: ' || v::text;

  r.salary_min := 100000; r.salary_max := 9000000;
  v := public.job_fraud_screen(r);
  assert jsonb_array_length(v -> 'warnings') = 2, 'T233 wide and implausible pay: ' || (v -> 'warnings')::text;
end $$;

-- T234: a complete draft with every new field saves and reloads; a blocked advert is refused.
set role authenticated;
set request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000002';
do $$
declare
  v_org uuid := (select v from p4 where k = 'acme');
  v_job uuid;
  j public.jobs;
begin
  v_job := public.company_upsert_job(v_org, null, jsonb_build_object(
    'title', 'Field Service Technician',
    'description', 'Keep our farm robots running across Maharashtra. You will diagnose, repair and train.',
    'category', 'manufacturing', 'employment_type', 'full_time', 'work_arrangement', 'on_site',
    'experience_level', 'mid', 'location_city', 'Nashik', 'location_state', 'Maharashtra',
    'location_area', 'Gangapur Road', 'additional_locations', jsonb_build_array(
      jsonb_build_object('city','Pune','state','Maharashtra','area','Hinjawadi','country','India')),
    'location_country', 'India', 'openings', 2, 'min_experience_years', 2,
    'max_experience_years', 5, 'hiring_rounds', 3, 'working_days', 'Monday to Saturday',
    'joining_urgency', 'Within 30 days',
    'education_level', 'diploma', 'education_details', 'Diploma in mechanical or electrical engineering.',
    'working_hours', '9:00 to 18:00, Monday to Saturday', 'shift_type', 'day', 'travel_required', true,
    'working_conditions', 'Outdoor work in fields; safety equipment provided.',
    'salary_min', 360000, 'salary_max', 480000, 'salary_currency', 'inr', 'salary_period', 'year',
    'skills', jsonb_build_array('Electronics', 'electronics', 'Hydraulics', ' '),
    'application_deadline', (current_date + 30)::text,
    'hiring_manager_id', 'bbbbbbbb-0000-0000-0000-000000000001'));
  select * into j from public.test_job_row(v_job);
  assert j.status = 'draft', 'T234 draft';
  assert j.category = 'manufacturing' and j.education_level = 'diploma', 'T234 category and education';
  assert j.location_state = 'Maharashtra' and j.location_area = 'Gangapur Road', 'T234 primary location details';
  assert jsonb_array_length(j.additional_locations) = 1 and j.additional_locations -> 0 ->> 'city' = 'Pune', 'T234 additional location';
  assert j.max_experience_years = 5 and j.hiring_rounds = 3, 'T234 experience and hiring rounds';
  assert j.working_days = 'Monday to Saturday' and j.joining_urgency = 'Within 30 days', 'T234 working days and urgency';
  assert j.shift_type = 'day' and j.travel_required, 'T234 working conditions';
  assert j.salary_currency = 'INR', 'T234 currency upper-cased';
  assert j.skills = array['Electronics', 'Hydraulics'], 'T234 skills de-duplicated ignoring case: ' || j.skills::text;
  assert jsonb_array_length(j.risk_flags) = 0, 'T234 clean advert has no flags';

  -- Raw HTML is stripped on the server, including for direct RPC callers.
  perform public.company_upsert_job(v_org, v_job, jsonb_build_object(
    'responsibilities', '<script>alert(1)</script><b>Diagnose and repair equipment</b>'));
  select * into j from public.test_job_row(v_job);
  assert position('<' in j.responsibilities) = 0 and position('>' in j.responsibilities) = 0,
    'T234 raw HTML tags stripped from stored job copy';
  assert position('Diagnose and repair equipment' in j.responsibilities) > 0,
    'T234 HTML stripping preserves readable job copy';

  -- A partial edit leaves everything else alone; empty string clears.
  perform public.company_upsert_job(v_org, v_job, '{"openings": 3, "education_details": ""}'::jsonb);
  select * into j from public.test_job_row(v_job);
  assert j.openings = 3 and j.education_details is null and j.category = 'manufacturing', 'T234 partial edit';

  -- Refused: a fee.
  begin
    perform public.company_upsert_job(v_org, v_job, jsonb_build_object(
      'benefits', 'Training provided after paying a one-time training fee of 1500.'));
    raise exception 'T234 FAILED: a fee was accepted';
  exception when others then
    if sqlerrm like 'T234 FAILED%' then raise; end if;
    assert sqlerrm like '%pay a fee or deposit%', 'T234 wrong error: ' || sqlerrm;
  end;
  select * into j from public.test_job_row(v_job);
  assert j.benefits is null, 'T234 refused edit left nothing behind';

  -- A personal phone number is refused at the database boundary.
  begin
    perform public.company_upsert_job(v_org, v_job, '{"working_conditions": "Call the site lead on 98765 43210 for directions."}'::jsonb);
    raise exception 'T234 FAILED: personal phone number was saved';
  exception when others then
    if sqlerrm like 'T234 FAILED%' then raise; end if;
    assert sqlerrm like '%personal mobile number%', 'T234 wrong phone blocking error: ' || sqlerrm;
  end;
  insert into p4 values ('fieldjob', v_job);
end $$;

-- T235: validation of the new and old fields, with readable errors.
do $$
declare v_org uuid := (select v from p4 where k = 'acme'); v_job uuid := (select v from p4 where k = 'fieldjob');
begin
  begin
    perform public.company_upsert_job(v_org, v_job, '{"category": "astrology"}'::jsonb);
    raise exception 'T235 FAILED: unknown category';
  exception when others then
    if sqlerrm like 'T235 FAILED%' then raise; end if;
    assert sqlerrm like '%not valid (category)%', 'T235 wrong category error: ' || sqlerrm;
  end;
  begin
    perform public.company_upsert_job(v_org, v_job, '{"salary_min": "lots"}'::jsonb);
    raise exception 'T235 FAILED: non-numeric salary';
  exception when others then
    if sqlerrm like 'T235 FAILED%' then raise; end if;
    assert sqlerrm like '%wrong format%', 'T235 wrong number error: ' || sqlerrm;
  end;
  begin
    perform public.company_upsert_job(v_org, v_job, '{"status": "published"}'::jsonb);
    raise exception 'T235 FAILED: status written through the editor';
  exception when others then
    if sqlerrm like 'T235 FAILED%' then raise; end if;
    assert sqlerrm like '%cannot be set here%', 'T235 wrong status error: ' || sqlerrm;
  end;
  begin
    perform public.company_upsert_job(v_org, v_job, '{"risk_flags": []}'::jsonb);
    raise exception 'T235 FAILED: risk flags written by a client';
  exception when others then if sqlerrm like 'T235 FAILED%' then raise; end if;
  end;
  -- The hiring manager must be on the team (an outsider is refused).
  begin
    perform public.company_upsert_job(v_org, v_job,
      '{"hiring_manager_id": "bbbbbbbb-0000-0000-0000-000000000003"}'::jsonb);
    raise exception 'T235 FAILED: outsider set as hiring manager';
  exception when others then
    if sqlerrm like 'T235 FAILED%' then raise; end if;
    assert sqlerrm like '%your own team%', 'T235 wrong manager error: ' || sqlerrm;
  end;
  begin
    perform public.company_upsert_job(v_org, v_job, '{"salary_min": 500000, "salary_max": 100000}'::jsonb);
    raise exception 'T235 FAILED: inverted salary range';
  exception when others then if sqlerrm like 'T235 FAILED%' then raise; end if;
  end;
  begin
    perform public.company_upsert_job(v_org, v_job, '{"min_experience_years": 5, "max_experience_years": 2}'::jsonb);
    raise exception 'T235 FAILED: inverted experience range accepted';
  exception when others then
    if sqlerrm like 'T235 FAILED%' then raise; end if;
    assert sqlerrm like '%Maximum experience cannot be below minimum%', 'T235 wrong experience-range error: ' || sqlerrm;
  end;
  begin
    perform public.company_upsert_job(v_org, v_job, jsonb_build_object(
      'additional_locations', (select jsonb_agg(jsonb_build_object('city', 'City ' || n, 'country', 'India')) from generate_series(1, 11) n)));
    raise exception 'T235 FAILED: more than ten additional locations accepted';
  exception when others then
    if sqlerrm like 'T235 FAILED%' then raise; end if;
    assert sqlerrm like '%up to 10 additional locations%', 'T235 wrong additional-location limit: ' || sqlerrm;
  end;
  begin
    perform public.company_set_screening_questions(v_job, jsonb_build_array(
      '{"prompt":"Question one","kind":"short_text"}'::jsonb,
      '{"prompt":"Question two","kind":"short_text"}'::jsonb,
      '{"prompt":"Question three","kind":"short_text"}'::jsonb,
      '{"prompt":"Question four","kind":"short_text"}'::jsonb,
      '{"prompt":"Question five","kind":"short_text"}'::jsonb,
      '{"prompt":"Question six","kind":"short_text"}'::jsonb));
    raise exception 'T235 FAILED: six screening questions accepted';
  exception when others then
    if sqlerrm like 'T235 FAILED%' then raise; end if;
    assert sqlerrm like '%up to 5%', 'T235 wrong screening question limit: ' || sqlerrm;
  end;
end $$;

-- T236: the pre-save check matches the trigger.
do $$
declare v jsonb;
begin
  v := public.company_check_job_text('{"title": "Job", "description": "Pay a small fee to apply for this exciting role today."}'::jsonb);
  assert jsonb_array_length(v -> 'blocking') = 1, 'T236 preview blocks';
end $$;

reset role;
\echo 'ALL DASHBOARD AND JOB FIELD TESTS PASSED'
