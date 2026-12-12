-- =============================================================================
-- 0034  Re-apply the corrected definitions from 0029 and 0030
--
-- Migrations 0029 and 0030 were edited after earlier attempts to run them (the
-- 30-Nov review restored the 18-column my_interviews() result in 0029 and added
-- LLPIN to the verification identifier list in 0030). A database that applied an
-- earlier text of either file would differ from the repository while recording the
-- same migration version. This migration makes both definitions match the files,
-- whatever was applied before. It is idempotent: on a database that already has the
-- corrected text it changes nothing observable.
-- =============================================================================

-- my_interviews(): a different result shape cannot be replaced in place, so drop it first.
do $$
begin
  if to_regprocedure('public.my_interviews()') is not null
     and pg_get_function_result('public.my_interviews()'::regprocedure) <> 'TABLE(interview_id uuid, job_title text, org_name text, round_name text, mode interview_mode, status interview_status, scheduled_at timestamp with time zone, duration_minutes integer, timezone text, meeting_url text, location text, instructions text, cancel_reason text, candidate_response text, candidate_response_note text, candidate_responded_at timestamp with time zone, can_respond boolean, candidate_suggested_slots timestamp with time zone[])' then
    drop function public.my_interviews();
  end if;
end $$;

create or replace function public.my_interviews()
returns table (
  interview_id uuid,
  job_title text,
  org_name text,
  round_name text,
  mode public.interview_mode,
  status public.interview_status,
  scheduled_at timestamptz,
  duration_minutes int,
  timezone text,
  meeting_url text,
  location text,
  instructions text,
  cancel_reason text,
  candidate_response text,
  candidate_response_note text,
  candidate_responded_at timestamptz,
  can_respond boolean,
  candidate_suggested_slots timestamptz[]
)
language plpgsql
stable
security definer
set search_path = public
as $$
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  return query
    select
      i.id,
      j.title,
      o.name,
      i.round_name,
      i.mode,
      i.status,
      i.scheduled_at,
      i.duration_minutes,
      i.timezone,
      i.meeting_url,
      i.location,
      i.instructions,
      i.cancel_reason,
      i.candidate_response,
      i.candidate_response_note,
      i.candidate_responded_at,
      (
        i.status in ('scheduled', 'rescheduled')
        and i.scheduled_at > now()
        and a.status not in ('withdrawn', 'rejected', 'hired')
      ),
      i.candidate_suggested_slots
    from public.company_interviews i
    join public.applications a on a.id = i.application_id
    join public.jobs j on j.id = a.job_id
    join public.organizations o on o.id = i.org_id
    where a.candidate_id = auth.uid()
    order by i.scheduled_at desc;
end;
$$;

revoke execute on function public.my_interviews() from public, anon;
grant execute on function public.my_interviews() to authenticated;

create or replace function public.assert_company_verification_profile_complete(p_org uuid)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  o public.organizations;
begin
  select * into o
    from public.organizations
   where id = p_org;
  if not found then
    raise exception 'That organization does not exist.' using errcode = 'GZ001';
  end if;

  if coalesce(btrim(o.industry), '') = '' then
    raise exception 'Add your company industry on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if o.company_size is null then
    raise exception 'Choose your company size on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if o.founded_year is null or o.founded_year < 1800 or o.founded_year > extract(year from now())::integer then
    raise exception 'Add a valid company founding year on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.website_url), '') = '' then
    raise exception 'Add your company website on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.linkedin_url), '') = '' then
    raise exception 'Add your company LinkedIn page on the Profile tab before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registered_address_line1), '') = '' then
    raise exception 'Add your registered office address line 1 on the Profile tab.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registered_city), '') = '' then
    raise exception 'Add your registered office city on the Profile tab.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registered_state), '') = '' then
    raise exception 'Add your registered office state on the Profile tab.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registered_postal_code), '') = ''
     or o.registered_postal_code !~ '^[A-Za-z0-9 -]{3,12}$' then
    raise exception 'Add a valid registered office postal code on the Profile tab.' using errcode = 'GZ001';
  end if;
  if o.business_id_type is null or o.business_id_type not in ('cin', 'llpin', 'gstin', 'udyam', 'other') then
    raise exception 'Choose a supported business identifier type (CIN, GSTIN, Udyam or Shop Act).' using errcode = 'GZ001';
  end if;
  if char_length(btrim(coalesce(o.registration_number, ''))) < 3 then
    raise exception 'Add your business registration number before requesting verification.' using errcode = 'GZ001';
  end if;
end;
$$;

revoke all on function public.assert_company_verification_profile_complete(uuid) from public, anon, authenticated;
