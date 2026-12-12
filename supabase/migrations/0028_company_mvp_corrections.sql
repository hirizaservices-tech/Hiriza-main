-- HIRIZA Company Side MVP corrections (2026-11-28)
-- Scope: P1 company authentication, P3 verification, P5 job creation.
-- Public/Student/general Admin/V2/V3 modules are intentionally untouched.

-- ---------------------------------------------------------------------------
-- P1: server-recorded Employer Terms acceptance and verified company phone
-- ---------------------------------------------------------------------------
create table public.company_employer_terms_acceptances (
  user_id uuid not null references auth.users(id) on delete cascade,
  terms_version text not null check (char_length(terms_version) between 1 and 40),
  accepted_at timestamptz not null default now(),
  primary key (user_id, terms_version)
);
alter table public.company_employer_terms_acceptances enable row level security;
revoke all on public.company_employer_terms_acceptances from public, anon, authenticated;

create or replace function public.my_phone_confirmed()
returns boolean language sql stable security definer set search_path = public, auth as $$
  select exists (
    select 1 from auth.users u
     where u.id = auth.uid() and u.phone is not null and u.phone_confirmed_at is not null
  )
$$;
revoke all on function public.my_phone_confirmed() from public, anon;
grant execute on function public.my_phone_confirmed() to authenticated;

create or replace function public.company_accept_employer_terms(p_version text)
returns timestamptz language plpgsql security definer set search_path = public as $$
declare v_accepted_at timestamptz;
begin
  if auth.uid() is null or not public.is_work_account() then
    raise exception 'Sign in with your company account to accept the Employer Terms.' using errcode = '42501';
  end if;
  if not public.my_email_confirmed() then
    raise exception 'Confirm your work email before accepting the Employer Terms.' using errcode = 'GZ001';
  end if;
  if p_version is distinct from '2026-11-28-v1' then
    raise exception 'The Employer Terms version is not current. Reload and try again.' using errcode = 'GZ001';
  end if;
  insert into public.company_employer_terms_acceptances(user_id, terms_version)
  values (auth.uid(), p_version)
  on conflict (user_id, terms_version) do nothing;
  select accepted_at into v_accepted_at
    from public.company_employer_terms_acceptances
   where user_id = auth.uid() and terms_version = p_version;
  return v_accepted_at;
end $$;
revoke all on function public.company_accept_employer_terms(text) from public, anon;
grant execute on function public.company_accept_employer_terms(text) to authenticated;

-- Supabase Auth is authoritative for phone verification. Only a confirmed phone is copied
-- to profiles.phone for company accounts; an unverified signup metadata value is not trusted.
create or replace function public.sync_verified_work_phone_profile()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update public.profiles p
     set phone = case
       when p.account_kind = 'work' and new.phone_confirmed_at is null then null
       else new.phone
     end
   where p.id = new.id;
  return new;
end $$;
revoke all on function public.sync_verified_work_phone_profile() from public, anon, authenticated;
drop trigger if exists sync_verified_work_phone_after_insert on auth.users;
drop trigger if exists sync_verified_work_phone_after_update on auth.users;
create trigger sync_verified_work_phone_after_insert after insert on auth.users
  for each row execute function public.sync_verified_work_phone_profile();
create trigger sync_verified_work_phone_after_update after update of phone, phone_confirmed_at on auth.users
  for each row execute function public.sync_verified_work_phone_profile();

create or replace function public.require_company_registration_prerequisites()
returns trigger language plpgsql security definer set search_path = public, auth as $$
begin
  if new.created_by is not null and new.created_by = auth.uid() and public.is_work_account() then
    if not public.my_email_confirmed() then
      raise exception 'Confirm your work email before creating an organization.' using errcode = 'GZ001';
    end if;
    if not public.my_phone_confirmed() then
      raise exception 'Verify the company representative mobile number before creating an organization.' using errcode = 'GZ001';
    end if;
    if not exists (
      select 1 from public.company_employer_terms_acceptances a
       where a.user_id = auth.uid() and a.terms_version = '2026-11-28-v1'
    ) then
      raise exception 'Accept the current Employer Terms before creating an organization.' using errcode = 'GZ001';
    end if;
  end if;
  return new;
end $$;
revoke all on function public.require_company_registration_prerequisites() from public, anon, authenticated;
drop trigger if exists organizations_require_company_registration_prerequisites on public.organizations;
create trigger organizations_require_company_registration_prerequisites
  before insert on public.organizations
  for each row execute function public.require_company_registration_prerequisites();

-- ---------------------------------------------------------------------------
-- P3: business documents are optional; free mailbox domains cannot be verified
-- ---------------------------------------------------------------------------


create or replace function public.company_submit_verification(p_org uuid)
returns void language plpgsql security definer set search_path = public as $$
declare o public.organizations;
begin
  perform public.require_org_capability(p_org, 'org.profile');
  if not public.my_email_confirmed() then
    raise exception 'Confirm your email address before requesting verification.' using errcode = 'GZ001';
  end if;
  if not public.my_phone_confirmed() then
    raise exception 'Verify the company representative mobile number before requesting verification.' using errcode = 'GZ001';
  end if;
  select * into o from public.organizations where id = p_org for update;

  if o.verification_status = 'verified' then
    raise exception 'This organization is already verified.' using errcode = 'GZ001';
  end if;
  if o.verification_status = 'pending' then
    raise exception 'Your verification request is already being reviewed.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registration_number), '') = '' then
    raise exception 'Add your business registration number before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.website_url), '') = '' then
    raise exception 'Add your company website before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce((public.organization_verification_signals(p_org) ->> 'free_email')::boolean, false) then
    raise exception 'Use an official company-domain email address to request verified status. You may keep using this account while unverified.' using errcode = 'GZ001';
  end if;
  -- Supporting business documents are optional for the MVP. Reviewers may request more evidence.

  update public.organizations
     set verification_status = 'pending',
         verification_submitted_at = now(),
         verification_note = null
   where id = p_org;

  perform public.org_audit(p_org, 'organization.verification_requested', 'organizations', p_org::text,
    jsonb_build_object('resubmission', o.verification_status = 'rejected'));
end $$;

create or replace function public.admin_review_organization(
  p_org uuid,
  p_decision public.org_verification_status,
  p_note text default null
) returns void language plpgsql security definer set search_path = public as $$
declare v_old public.org_verification_status;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_decision not in ('verified','rejected','unverified') then
    raise exception 'Choose approve, reject, or reset.' using errcode = 'GZ001';
  end if;
  select verification_status into v_old from public.organizations where id = p_org for update;
  if v_old is null then
    raise exception 'That organization does not exist.' using errcode = 'GZ001';
  end if;
  if p_decision = 'verified' and coalesce((public.organization_verification_signals(p_org) ->> 'free_email')::boolean, false) then
    raise exception 'A free-mail address cannot be approved as a verified company account. Ask the owner to use an official company-domain email.' using errcode = 'GZ001';
  end if;
  if p_decision = 'rejected' and coalesce(btrim(p_note), '') = '' then
    raise exception 'Give a reason so the company knows what to fix.' using errcode = 'GZ001';
  end if;

  update public.organizations set
    verification_status = p_decision,
    verification_note   = left(nullif(btrim(p_note), ''), 1000),
    verified_at         = case when p_decision = 'verified' then now() else null end,
    verified_by         = case when p_decision = 'verified' then auth.uid() else null end
  where id = p_org;

  if p_decision = 'verified' then
    update public.profiles p set account_status = 'active'
     where p.account_status = 'pending'
       and p.id in (select m.user_id from public.organization_members m
                     where m.org_id = p_org and m.status = 'active');
  end if;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'organization.reviewed', 'organizations', p_org::text,
          jsonb_build_object('old', v_old, 'new', p_decision, 'note', left(coalesce(p_note, ''), 1000)));
end $$;


-- ---------------------------------------------------------------------------
-- P5: job posting fields required by the Company Side MVP guide
-- ---------------------------------------------------------------------------
alter table public.jobs
  add column if not exists location_state text check (location_state is null or char_length(location_state) <= 120),
  add column if not exists location_area text check (location_area is null or char_length(location_area) <= 120),
  add column if not exists additional_locations jsonb not null default '[]'::jsonb,
  add column if not exists max_experience_years int check (max_experience_years is null or max_experience_years between 0 and 50),
  add column if not exists hiring_rounds int check (hiring_rounds is null or hiring_rounds between 1 and 20),
  add column if not exists working_days text check (working_days is null or char_length(working_days) <= 120),
  add column if not exists joining_urgency text check (joining_urgency is null or char_length(joining_urgency) <= 120);

alter table public.jobs drop constraint if exists jobs_additional_locations_valid;
alter table public.jobs add constraint jobs_additional_locations_valid check (
  case when jsonb_typeof(additional_locations) = 'array'
    then jsonb_array_length(additional_locations) <= 10
    else false end
);
alter table public.jobs drop constraint if exists jobs_experience_range_valid;
alter table public.jobs add constraint jobs_experience_range_valid check (
  max_experience_years is null or min_experience_years is null or max_experience_years >= min_experience_years
);



create or replace function public.job_content_hash(j public.jobs)
returns text language sql immutable set search_path = public as $$
  select md5(jsonb_build_array(
    j.title, j.description, j.responsibilities, j.requirements, j.benefits,
    j.category, j.employment_type, j.work_arrangement, j.experience_level,
    j.location_city, j.location_state, j.location_area, j.additional_locations, j.location_country,
    j.min_experience_years, j.max_experience_years, j.hiring_rounds, j.working_days, j.joining_urgency,
    j.salary_min, j.salary_max, j.salary_currency, j.salary_period,
    j.skills, j.education_level, j.education_details, j.working_hours,
    j.shift_type, j.travel_required, j.working_conditions, j.career_track_id
  )::text)
$$;

create or replace function public.job_fraud_screen(j public.jobs)
returns jsonb language plpgsql immutable set search_path = public as $$
declare
  v_text text := lower(concat_ws(' ', j.title, j.description, j.responsibilities, j.requirements,
                                 j.benefits, j.working_conditions, j.education_details));
  v_blocking text[] := '{}';
  v_warnings text[] := '{}';
  v_caps numeric;
begin
  -- Refused: legitimate employers never charge candidates or ask for banking secrets.
  if v_text ~ '(registration|processing|training|joining|security|application|onboarding|interview|kit|uniform|verification)[[:space:]]+(fee|fees|charge|charges|deposit|amount)'
     or v_text ~ '(refundable|security|caution)[[:space:]]+deposit'
     or v_text ~ 'pay[[:space:]]+(a[[:space:]]+|the[[:space:]]+|an[[:space:]]+)?(small[[:space:]]+|nominal[[:space:]]+|one[- ]time[[:space:]]+)?(fee|amount|deposit|charge)'
     or v_text ~ '(fee|deposit|payment)[[:space:]]+(is[[:space:]]+)?(required|mandatory|payable)[[:space:]]+(to|before|for)[[:space:]]+(apply|join|interview|selection)' then
    v_blocking := array_append(v_blocking, 'Asks candidates to pay a fee or deposit. Hiriza does not allow charging applicants.');
  end if;
  if v_text ~ '(share|send|provide|give)[[:space:]]+(us[[:space:]]+)?(your[[:space:]]+)?(otp|one[- ]time password|cvv|atm pin|upi pin|net ?banking password|bank password)' then
    v_blocking := array_append(v_blocking, 'Asks candidates for an OTP, PIN or banking password.');
  end if;

  -- Block personal phone numbers and WhatsApp links in job adverts, as required by the MVP guide.
  if v_text ~ '(^|[^0-9])((\+91|0091)[[:space:].-]*)?[6-9][0-9]{4}[[:space:].-]*[0-9]{5}([^0-9]|$)' then
    v_blocking := array_append(v_blocking, 'Contains a personal mobile number. Keep candidate contact inside Hiriza.');
  end if;
  if v_text ~ '(wa\.me/|api\.whatsapp\.com/send|chat\.whatsapp\.com/|whatsapp\.com/)' then
    v_blocking := array_append(v_blocking, 'Contains a WhatsApp contact link. Candidates must apply through Hiriza.');
  end if;

  -- Flagged for moderator review (not an automatic block).
  if v_text ~ '(telegram|signal)[[:space:]:]' or v_text ~ '(whats ?app)[[:space:]:]' then
    v_warnings := array_append(v_warnings, 'Directs candidates to a messaging app instead of applying through Hiriza.');
  end if;
  if v_text ~ '[a-z0-9._%+-]+@[a-z0-9.-]+\.[a-z]{2,}' then
    v_warnings := array_append(v_warnings, 'Contains an email address. Candidates should apply through Hiriza.');
  end if;
  if v_text ~ '(bit\.ly|tinyurl|t\.co/|goo\.gl|cutt\.ly|rb\.gy|is\.gd)' then
    v_warnings := array_append(v_warnings, 'Contains a shortened link, which hides where it leads.');
  end if;
  if v_text ~ '(guaranteed|assured)[[:space:]]+(income|earnings|salary|job|placement)'
     or v_text ~ 'earn[[:space:]]+(up[[:space:]]+to[[:space:]]+)?(rs\.?|inr|₹|\$)?[[:space:]]*[0-9,]+[[:space:]]*(per|a|/)[[:space:]]*(day|week)' then
    v_warnings := array_append(v_warnings, 'Promises guaranteed or per-day earnings, a common scam pattern.');
  end if;
  if v_text ~ '(aadhaar|aadhar|pan card|passport)[[:space:]]+(number|copy|details)' then
    v_warnings := array_append(v_warnings, 'Asks for identity documents in the advert itself.');
  end if;

  if j.salary_min is not null and j.salary_max is not null and j.salary_min > 0
     and j.salary_max > j.salary_min * 4 then
    v_warnings := array_append(v_warnings, 'The pay range is unusually wide (top more than four times the bottom).');
  end if;
  if coalesce(j.salary_currency, 'INR') = 'INR' and j.experience_level in ('intern', 'entry') and (
        (j.salary_period = 'year'  and coalesce(j.salary_max, j.salary_min) > 5000000) or
        (j.salary_period = 'month' and coalesce(j.salary_max, j.salary_min) > 400000) or
        (j.salary_period = 'hour'  and coalesce(j.salary_max, j.salary_min) > 5000)) then
    v_warnings := array_append(v_warnings, 'The pay is far above the usual range for an entry-level role.');
  end if;

  -- Shouting. Only judged on adverts long enough for it to mean something.
  if char_length(j.description) >= 80 then
    v_caps := char_length(regexp_replace(j.description, '[^A-Z]', '', 'g'))::numeric
            / greatest(char_length(regexp_replace(j.description, '[^A-Za-z]', '', 'g')), 1);
    if v_caps > 0.6 then
      v_warnings := array_append(v_warnings, 'Most of the description is in capital letters.');
    end if;
  end if;

  return jsonb_build_object('blocking', to_jsonb(v_blocking), 'warnings', to_jsonb(v_warnings));
end $$;



-- Job descriptions use a restricted Markdown subset in the UI. Remove all raw
-- HTML tags at the database boundary; rendering never interprets HTML.
create or replace function public.strip_job_html(p_text text)
returns text language sql immutable set search_path = pg_catalog as $$
  select btrim(regexp_replace(coalesce(p_text, ''), '<[^>]*>', '', 'g'))
$$;
revoke all on function public.strip_job_html(text) from public, anon, authenticated;

create or replace function public.company_upsert_job(p_org uuid, p_job uuid, p_payload jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_allowed text[] := array[
    'title','description','responsibilities','requirements','benefits','career_track_id',
    'employment_type','work_arrangement','experience_level','location_city','location_state','location_area','location_country','additional_locations',
    'min_experience_years','max_experience_years','hiring_rounds','working_days','joining_urgency','salary_min','salary_max','salary_currency','salary_period',
    'salary_is_public','openings','skills','application_deadline','hiring_manager_id',
    'category','education_level','education_details','working_hours','shift_type',
    'travel_required','working_conditions','auto_reject_ineligible'
  ];
  v_patch jsonb := '{}'::jsonb;
  v_key text;
  v_val jsonb;
  v_skills text[];
  v_old public.jobs;
  v_new public.jobs;
  v_id uuid := p_job;
begin
  perform public.require_org_capability(p_org, 'job.write');
  if p_payload is null or jsonb_typeof(p_payload) <> 'object' then
    raise exception 'Nothing to save.' using errcode = 'GZ001';
  end if;

  -- Normalise: known keys only, strings trimmed, empty strings become null.
  for v_key, v_val in select * from jsonb_each(p_payload) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'The field % cannot be set here.', v_key using errcode = 'GZ001';
    end if;
    if jsonb_typeof(v_val) = 'string' then
      v_val := case when btrim(v_val #>> '{}') = '' then 'null'::jsonb
                    else to_jsonb(btrim(v_val #>> '{}')) end;
    end if;
    v_patch := v_patch || jsonb_build_object(v_key, v_val);
  end loop;

  -- Job copy accepts Markdown, never HTML. Strip tags server-side even when a
  -- caller bypasses the Company UI and invokes the RPC directly.
  foreach v_key in array array['description','responsibilities','requirements','benefits','education_details','working_conditions'] loop
    if v_patch ? v_key and jsonb_typeof(v_patch -> v_key) = 'string' then
      v_patch := jsonb_set(v_patch, array[v_key], to_jsonb(public.strip_job_html(v_patch ->> v_key)), true);
    end if;
  end loop;

  if v_patch ? 'skills' then
    v_skills := coalesce((
      -- De-duplicated ignoring case; the first spelling given wins, original order kept.
      select array_agg(s order by first_pos)
        from (select (array_agg(left(btrim(e), 60) order by ord))[1] as s, min(ord) as first_pos
                from jsonb_array_elements_text(
                       case when jsonb_typeof(v_patch -> 'skills') = 'array' then v_patch -> 'skills' else '[]'::jsonb end
                     ) with ordinality as t(e, ord)
               where btrim(e) <> ''
               group by lower(left(btrim(e), 60))) d), '{}');
    if array_length(v_skills, 1) > 30 then
      raise exception 'List up to 30 skills.' using errcode = 'GZ001';
    end if;
    v_patch := v_patch || jsonb_build_object('skills', to_jsonb(v_skills));
  end if;
  if v_patch ? 'additional_locations' then
    if jsonb_typeof(v_patch -> 'additional_locations') <> 'array'
       or jsonb_array_length(v_patch -> 'additional_locations') > 10 then
      raise exception 'Add up to 10 additional locations as a list.' using errcode = 'GZ001';
    end if;
    if exists (
      select 1 from jsonb_array_elements(v_patch -> 'additional_locations') loc
       where jsonb_typeof(loc) <> 'object'
          or coalesce(btrim(loc ->> 'city'), '') = ''
          or coalesce(btrim(loc ->> 'country'), '') = ''
          or char_length(coalesce(loc ->> 'city', '')) > 120
          or char_length(coalesce(loc ->> 'state', '')) > 120
          or char_length(coalesce(loc ->> 'area', '')) > 120
          or char_length(coalesce(loc ->> 'country', '')) > 120
    ) then
      raise exception 'Each additional location needs a city and country; state and area are optional.' using errcode = 'GZ001';
    end if;
  end if;

  if v_patch ? 'salary_currency' and v_patch ->> 'salary_currency' is not null then
    v_patch := v_patch || jsonb_build_object('salary_currency', upper(v_patch ->> 'salary_currency'));
  end if;

  -- The hiring manager has to be an active member of this organization.
  if v_patch ->> 'hiring_manager_id' is not null and not exists (
    select 1 from public.organization_members m
     where m.org_id = p_org and m.user_id = (v_patch ->> 'hiring_manager_id')::uuid and m.status = 'active'
  ) then
    raise exception 'Choose a hiring manager from your own team.' using errcode = 'GZ001';
  end if;
  if v_patch ->> 'career_track_id' is not null and not exists (
    select 1 from public.career_tracks t where t.id = (v_patch ->> 'career_track_id')::uuid and t.is_active
  ) then
    raise exception 'Choose an active career track.' using errcode = 'GZ001';
  end if;

  begin
    if v_id is null then
      if coalesce(v_patch ->> 'title', '') = '' or coalesce(v_patch ->> 'description', '') = '' then
        raise exception 'A vacancy needs a title and a description.' using errcode = 'GZ001';
      end if;
      insert into public.jobs (org_id, title, description, created_by, status)
      values (p_org, v_patch ->> 'title', v_patch ->> 'description', auth.uid(), 'draft')
      returning * into v_old;
      v_id := v_old.id;
    else
      select * into v_old from public.jobs where id = v_id and org_id = p_org for update;
      if not found then
        raise exception 'That vacancy does not belong to your organization.' using errcode = 'GZ001';
      end if;
      if v_old.status = 'closed' then
        raise exception 'A closed vacancy cannot be edited. Duplicate it instead.' using errcode = 'GZ001';
      end if;
    end if;

    -- Overlay the patch on the current row; keys that were not sent keep their value.
    v_new := jsonb_populate_record(v_old, v_patch);
    if v_new.max_experience_years is not null and v_new.min_experience_years is not null
       and v_new.max_experience_years < v_new.min_experience_years then
      raise exception 'Maximum experience cannot be below minimum experience.' using errcode = 'GZ001';
    end if;

    update public.jobs t set
      title = v_new.title, description = v_new.description,
      responsibilities = v_new.responsibilities, requirements = v_new.requirements,
      benefits = v_new.benefits, career_track_id = v_new.career_track_id,
      employment_type = coalesce(v_new.employment_type, 'full_time'),
      work_arrangement = coalesce(v_new.work_arrangement, 'on_site'),
      experience_level = coalesce(v_new.experience_level, 'entry'),
      location_city = v_new.location_city, location_state = v_new.location_state,
      location_area = v_new.location_area, location_country = v_new.location_country,
      additional_locations = coalesce(v_new.additional_locations, '[]'::jsonb),
      min_experience_years = v_new.min_experience_years,
      max_experience_years = v_new.max_experience_years, hiring_rounds = v_new.hiring_rounds,
      working_days = v_new.working_days, joining_urgency = v_new.joining_urgency,
      salary_min = v_new.salary_min, salary_max = v_new.salary_max,
      salary_currency = v_new.salary_currency, salary_period = v_new.salary_period,
      salary_is_public = coalesce(v_new.salary_is_public, true),
      openings = coalesce(v_new.openings, 1), skills = coalesce(v_new.skills, '{}'),
      application_deadline = v_new.application_deadline,
      hiring_manager_id = v_new.hiring_manager_id,
      category = v_new.category, education_level = v_new.education_level,
      education_details = v_new.education_details, working_hours = v_new.working_hours,
      shift_type = v_new.shift_type, travel_required = coalesce(v_new.travel_required, false),
      working_conditions = v_new.working_conditions,
      auto_reject_ineligible = coalesce(v_new.auto_reject_ineligible, false)
    where t.id = v_id
    returning * into v_new;
  exception
    when check_violation then
      raise exception 'One of the values is not valid (%). Check the form and try again.',
        coalesce(nullif(regexp_replace(sqlerrm, '.*constraint "jobs_([a-z_]+)_check".*', '\1'), sqlerrm), 'a field')
        using errcode = 'GZ001';
    when invalid_text_representation or invalid_parameter_value or datetime_field_overflow
         or invalid_datetime_format or numeric_value_out_of_range then
      raise exception 'One of the values has the wrong format. Check numbers and dates.' using errcode = 'GZ001';
  end;

  if p_job is null then
    perform public.org_audit(p_org, 'job.created', 'jobs', v_id::text, jsonb_build_object('title', v_new.title));
  else
    perform public.job_after_edit(v_old, v_new);
    perform public.org_audit(p_org, 'job.updated', 'jobs', v_id::text,
      jsonb_build_object('fields', (select array_agg(k) from jsonb_object_keys(v_patch) k)));
  end if;
  return v_id;
end $$;

create or replace function public.company_duplicate_job(p_job uuid)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_new uuid;
begin
  select * into j from public.jobs where id = p_job;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(j.org_id, 'job.write');

  insert into public.jobs (
    org_id, title, description, responsibilities, requirements, benefits, career_track_id,
    employment_type, work_arrangement, experience_level, location_city, location_state, location_area,
    location_country, additional_locations, min_experience_years, max_experience_years, hiring_rounds,
    working_days, joining_urgency, salary_min, salary_max, salary_currency, salary_period, salary_is_public,
    openings, skills, application_deadline, hiring_manager_id, created_by, status,
    category, education_level, education_details, working_hours, shift_type, travel_required,
    working_conditions, auto_reject_ineligible
  ) values (
    j.org_id, left(j.title || ' (copy)', 160), j.description, j.responsibilities, j.requirements,
    j.benefits, j.career_track_id, j.employment_type, j.work_arrangement, j.experience_level,
    j.location_city, j.location_state, j.location_area, j.location_country, j.additional_locations,
    j.min_experience_years, j.max_experience_years, j.hiring_rounds, j.working_days, j.joining_urgency,
    j.salary_min, j.salary_max,
    j.salary_currency, j.salary_period, j.salary_is_public, j.openings, j.skills,
    null,
    (select m.user_id from public.organization_members m
      where m.org_id = j.org_id and m.user_id = j.hiring_manager_id and m.status = 'active'),
    auth.uid(), 'draft',
    j.category, j.education_level, j.education_details, j.working_hours, j.shift_type,
    j.travel_required, j.working_conditions, j.auto_reject_ineligible
  ) returning id into v_new;

  insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required, knockout_expected)
  select v_new, q.position, q.prompt, q.kind, q.options, q.is_required, q.knockout_expected
    from public.job_screening_questions q where q.job_id = p_job;

  perform public.org_audit(j.org_id, 'job.duplicated', 'jobs', v_new::text, jsonb_build_object('from', p_job));
  return v_new;
end $$;

create or replace function public.company_set_screening_questions(p_job uuid, p_questions jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_org uuid;
  v_status public.job_status;
  q jsonb;
  v_pos int := 0;
  v_kind public.screening_answer_kind;
  v_options text[];
begin
  select org_id, status into v_org, v_status from public.jobs where id = p_job;
  if v_org is null then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'job.write');
  if jsonb_typeof(coalesce(p_questions, '[]'::jsonb)) <> 'array' then
    raise exception 'Send the questions as a list.' using errcode = 'GZ001';
  end if;
  if jsonb_array_length(p_questions) > 5 then
    raise exception 'Add up to 5 screening questions.' using errcode = 'GZ001';
  end if;
  -- Changing the questions after people have applied would strand their answers.
  if exists (select 1 from public.applications where job_id = p_job) then
    raise exception 'Candidates have already answered these questions, so they can no longer change.' using errcode = 'GZ001';
  end if;

  delete from public.job_screening_questions where job_id = p_job;

  for q in select * from jsonb_array_elements(p_questions) loop
    v_pos := v_pos + 1;
    v_kind := coalesce(nullif(q ->> 'kind', ''), 'short_text')::public.screening_answer_kind;
    v_options := coalesce(
      (select array_agg(left(btrim(o), 120)) from jsonb_array_elements_text(
          case when jsonb_typeof(q -> 'options') = 'array' then q -> 'options' else '[]'::jsonb end
        ) o where btrim(o) <> ''),
      '{}'::text[]
    );
    if v_kind = 'single_choice' and coalesce(array_length(v_options, 1), 0) < 2 then
      raise exception 'A multiple-choice question needs at least two options.' using errcode = 'GZ001';
    end if;
    if coalesce(btrim(q ->> 'prompt'), '') = '' then
      raise exception 'Every screening question needs a prompt.' using errcode = 'GZ001';
    end if;

    insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required, knockout_expected)
    values (p_job, v_pos, left(btrim(q ->> 'prompt'), 500), v_kind, v_options,
            coalesce((q ->> 'is_required')::boolean, true),
            case when v_kind = 'yes_no' then (q ->> 'knockout_expected')::boolean else null end);
  end loop;

  perform public.org_audit(v_org, 'job.screening_updated', 'jobs', p_job::text,
                           jsonb_build_object('count', v_pos));
end $$;

create or replace function public.get_job(p_job uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  j public.jobs;
  o public.organizations;
  v_is_member boolean;
  st public.organization_settings;
  v_app jsonb;
begin
  select * into j from public.jobs where id = p_job;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  select * into o from public.organizations where id = j.org_id;
  v_is_member := public.is_org_member(j.org_id);
  select * into st from public.organization_settings where org_id = j.org_id;

  select jsonb_build_object('id', a.id, 'status', a.status, 'applied_at', a.applied_at)
    into v_app
    from public.applications a
   where a.job_id = p_job and a.candidate_id = auth.uid();

  -- A draft, paused or closed vacancy is visible to its own team, and to a candidate who already
  -- applied to it: pausing a vacancy must not hide the advert from the people in its pipeline.
  if not v_is_member and v_app is null
     and (not public.job_is_live(j) or o.verification_status <> 'verified') then
    raise exception 'That vacancy is not open.' using errcode = 'GZ001';
  end if;

  return jsonb_build_object(
    'job', jsonb_build_object(
      'id', j.id, 'title', j.title, 'description', j.description,
      'responsibilities', j.responsibilities, 'requirements', j.requirements, 'benefits', j.benefits,
      'employment_type', j.employment_type, 'work_arrangement', j.work_arrangement,
      'experience_level', j.experience_level, 'location_city', j.location_city,
      'location_state', j.location_state, 'location_area', j.location_area,
      'additional_locations', j.additional_locations, 'location_country', j.location_country,
      'min_experience_years', j.min_experience_years, 'max_experience_years', j.max_experience_years,
      'hiring_rounds', j.hiring_rounds, 'working_days', j.working_days, 'joining_urgency', j.joining_urgency,
      'salary_min', case when j.salary_is_public or v_is_member then j.salary_min end,
      'salary_max', case when j.salary_is_public or v_is_member then j.salary_max end,
      'salary_currency', case when j.salary_is_public or v_is_member then j.salary_currency end,
      'salary_period', case when j.salary_is_public or v_is_member then j.salary_period end,
      'skills', j.skills, 'openings', j.openings, 'status', j.status,
      'published_at', j.published_at, 'application_deadline', j.application_deadline,
      'career_track', (select name from public.career_tracks where id = j.career_track_id),
      'category', j.category, 'education_level', j.education_level, 'education_details', j.education_details,
      'working_hours', j.working_hours, 'shift_type', j.shift_type, 'travel_required', j.travel_required,
      'working_conditions', j.working_conditions, 'expires_at', j.expires_at
    ),
    'organization', jsonb_build_object(
      'id', o.id, 'name', o.name, 'slug', o.slug, 'tagline', o.tagline,
      'description', o.description, 'industry', o.industry, 'company_size', case when coalesce(st.show_company_size, true) or v_is_member then o.company_size end,
      'website_url', case when coalesce(st.show_website, true) or v_is_member then o.website_url end, 'logo_path', o.logo_path,
      'verification_status', o.verification_status,
      'locations', case when not coalesce(st.show_office_locations, true) and not v_is_member then '[]'::jsonb else coalesce((
        select jsonb_agg(jsonb_build_object('city', l.city, 'region', l.region, 'country', l.country)
                          order by l.is_headquarters desc)
          from public.organization_locations l where l.org_id = o.id), '[]'::jsonb) end
    ),
    'screening_questions', coalesce((
      select jsonb_agg(jsonb_build_object(
               'id', q.id, 'position', q.position, 'prompt', q.prompt,
               'kind', q.kind, 'options', q.options, 'is_required', q.is_required,
               'knockout_expected', case when v_is_member then q.knockout_expected end)
             order by q.position)
        from public.job_screening_questions q where q.job_id = p_job), '[]'::jsonb),
    'my_application', v_app,
    'is_team_member', v_is_member,
    -- Team-only fields for the editor (column privileges keep them off the table API).
    'team', case when v_is_member then jsonb_build_object(
      'hiring_manager_id', j.hiring_manager_id, 'risk_flags', j.risk_flags, 'review_note', j.review_note,
      'submitted_for_review_at', j.submitted_for_review_at, 'approved_at', j.approved_at,
      'renewal_count', j.renewal_count, 'auto_reject_ineligible', j.auto_reject_ineligible) end
  );
end $$;


-- Keep the same privilege boundary after replacing the database functions.
revoke all on function public.company_submit_verification(uuid) from public, anon;
grant execute on function public.company_submit_verification(uuid) to authenticated;
revoke all on function public.admin_review_organization(uuid, public.org_verification_status, text) from public, anon;
grant execute on function public.admin_review_organization(uuid, public.org_verification_status, text) to authenticated;
revoke all on function public.company_upsert_job(uuid, uuid, jsonb) from public, anon;
grant execute on function public.company_upsert_job(uuid, uuid, jsonb) to authenticated;
revoke all on function public.company_duplicate_job(uuid) from public, anon;
grant execute on function public.company_duplicate_job(uuid) to authenticated;
revoke all on function public.company_set_screening_questions(uuid, jsonb) from public, anon;
grant execute on function public.company_set_screening_questions(uuid, jsonb) to authenticated;
revoke all on function public.get_job(uuid) from public, anon;
grant execute on function public.get_job(uuid) to anon, authenticated, service_role;


-- ---------------------------------------------------------------------------
-- P6: close published/paused jobs automatically after their application deadline
-- The hourly job lifecycle scheduler (introduced in 0017) already calls this
-- function. A deadline passed before the 45-day listing expiry takes precedence.
-- ---------------------------------------------------------------------------
create or replace function public.process_job_lifecycle()
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_reminded int := 0;
  v_expired int := 0;
  v_deadline_closed int := 0;
begin
  perform public.set_job_actor('system', 'Job lifecycle scheduler.');

  for j in select * from public.jobs
            where status in ('published', 'paused')
              and application_deadline is not null
              and application_deadline < current_date
            for update skip locked loop
    update public.jobs
       set status = 'closed', closed_at = coalesce(closed_at, now())
     where id = j.id;
    perform public.notify_job_team(j, 'job_closed', 'Vacancy closed: ' || j.title,
      'The application deadline has passed. New applications are closed; applications already received remain in your pipeline.');
    perform public.org_audit(j.org_id, 'job.deadline_closed', 'jobs', j.id::text,
      jsonb_build_object('application_deadline', j.application_deadline, 'reason', 'application_deadline_passed'));
    v_deadline_closed := v_deadline_closed + 1;
  end loop;

  for j in select * from public.jobs
            where status in ('published', 'paused') and expires_at <= now()
            for update skip locked loop
    update public.jobs set status = 'expired' where id = j.id;
    perform public.notify_job_team(j, 'job_expired', 'Vacancy expired: ' || j.title,
      'It reached 45 days and is no longer visible. Renew it to run it for another 45 days.');
    perform public.org_audit(j.org_id, 'job.expired', 'jobs', j.id::text, '{}'::jsonb);
    v_expired := v_expired + 1;
  end loop;

  for j in select * from public.jobs
            where status in ('published', 'paused')
              and expires_at <= now() + interval '10 days'
              and expiry_reminder_sent_at is null
            for update skip locked loop
    update public.jobs set expiry_reminder_sent_at = now() where id = j.id;
    perform public.notify_job_team(j, 'job_expiring', 'Vacancy expires soon: ' || j.title,
      'It expires on ' || to_char(j.expires_at, 'DD Mon YYYY') || '. Renew it to keep it live.');
    v_reminded := v_reminded + 1;
  end loop;

  return jsonb_build_object(
    'deadline_closed', v_deadline_closed,
    'expired', v_expired,
    'reminded', v_reminded,
    'ran_at', now()
  );
end $$;
