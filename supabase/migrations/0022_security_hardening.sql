-- =============================================================================
-- 0022  Security hardening (full audit, 2026-11-23)
--
-- Additive; no signature changes. Each section names the finding it closes.
--
--  A. Supabase grants every new table and function to anon and authenticated by
--     default. Privileges that no policy or caller needs are now revoked, so a
--     table is protected by the absence of a grant as well as by RLS.
--  B. org_audit() could be called by any signed-in user (audit-log forgery).
--  C. Direct table reads through the Data API exposed internal columns:
--       applications.internal_rating / rejection_reason, status-history notes,
--       company_interviews.internal_note (to candidates); hidden salaries,
--       moderation flags and notes, staff ids (to everyone, on live jobs);
--       contact details, tax and registration numbers, the verification note
--       (to everyone, on verified organizations); reviewer signals (to the
--       company). Column privileges now leave only what the public may see;
--       teams read the rest through the existing capability-checked RPCs.
--  D. A platform-suspended account kept its organization access.
--  E. A verified organization could change its identity (name, legal name,
--     registration or tax number, identifier type, website) and stay verified.
--  F. Talent pools kept showing candidates who withdrew consent; unverified
--     organizations could message or pool discoverable candidates.
--  G. Submitted evaluations could be rewritten; messages had no rate limit.
--  H. Removed members could delete their old notes; documents could be deleted
--     while a verification review was open.
--  I. Smaller items: invitations listed by unconfirmed email, job views on
--     expired vacancies, duplicates copying a former hiring manager, resume
--     paths not re-checked before a signed link is minted, and the job editor
--     losing knockout answers because get_job() did not return them.
-- =============================================================================

-- ---------------------------------------------------------------------------
-- B. Internal helpers are not part of the API
-- ---------------------------------------------------------------------------
revoke execute on function public.org_audit(uuid, text, text, text, jsonb) from public, anon, authenticated;
revoke execute on function public.candidate_is_discoverable(uuid) from public, anon, authenticated;
revoke execute on function public.handle_new_user() from public, anon, authenticated;
revoke execute on function public.resume_access_reason(uuid, uuid) from public, anon;
-- Policy helpers must be executable by every role a policy is evaluated for, or a
-- signed-out read of a public table fails instead of returning the public rows.
-- They answer only about the caller (false for a visitor).
grant execute on function public.is_org_member(uuid), public.org_can(uuid, text), public.is_org_verified(uuid)
  to anon;

-- ---------------------------------------------------------------------------
-- D. Membership counts only while the person's own account is usable
-- ---------------------------------------------------------------------------
create or replace function public.org_role_of(p_org uuid)
returns public.org_role language sql stable security definer set search_path = public as $$
  select m.role
    from public.organization_members m
    join public.profiles p on p.id = m.user_id
   where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active'
     and p.account_status in ('active', 'pending')
$$;

-- ---------------------------------------------------------------------------
-- C. Column privileges
-- ---------------------------------------------------------------------------
-- Vacancies: public columns only. Hidden salaries come from get_job()/search_jobs().
revoke select on public.jobs from anon, authenticated;
grant select (id, org_id, title, description, responsibilities, requirements, benefits, career_track_id,
              employment_type, work_arrangement, experience_level, location_city, location_country,
              min_experience_years, salary_currency, salary_period, salary_is_public, openings, skills,
              status, application_deadline, published_at, closed_at, created_at, updated_at, category,
              education_level, education_details, working_hours, shift_type, travel_required,
              working_conditions, expires_at)
  on public.jobs to anon, authenticated;

-- The public screening policy referenced the whole job row; get_job() already
-- returns the questions (without knockout answers) to anyone who may see the job.
drop policy if exists screening_select_public on public.job_screening_questions;
revoke select on public.job_screening_questions from anon;

-- Organizations: what a candidate may see about an employer.
revoke select on public.organizations from anon, authenticated;
grant select (id, slug, name, tagline, description, industry, founded_year, linkedin_url, careers_url,
              logo_path, verification_status, verified_at, created_at, updated_at)
  on public.organizations to anon, authenticated;

-- Applications: never the team's internal rating or rejection reason.
revoke select on public.applications from anon, authenticated;
grant select (id, job_id, org_id, candidate_id, status, resume_path, cover_note, candidate_message, source,
              applied_at, status_changed_at, withdrawn_at, created_at, updated_at)
  on public.applications to authenticated;

revoke select on public.application_status_history from anon, authenticated;
grant select (id, application_id, from_status, to_status, actor_side, created_at)
  on public.application_status_history to authenticated;

revoke select on public.company_interviews from anon, authenticated;
grant select (id, application_id, org_id, round_name, round_number, mode, status, scheduled_at,
              duration_minutes, timezone, meeting_url, location, instructions, cancel_reason,
              created_at, updated_at, candidate_response, candidate_response_note, candidate_responded_at)
  on public.company_interviews to authenticated;

-- Reviewer signals stay with reviewers (admin_get_organization_review()).
revoke select on public.verification_submissions from anon, authenticated;
grant select (id, org_id, attempt, submitted_by, submitted_at, document_count, decision, decided_at, decision_note)
  on public.verification_submissions to authenticated;

-- ---------------------------------------------------------------------------
-- A. Write privileges that no policy uses
-- ---------------------------------------------------------------------------
do $$
declare t record; cmd text; priv text;
begin
  for t in select c.oid, c.relname from pg_class c join pg_namespace n on n.oid = c.relnamespace
            where n.nspname = 'public' and c.relkind in ('r', 'p') loop
    -- The anonymous role never writes; nor may anyone truncate or add triggers.
    execute format('revoke insert, update, delete, truncate, references, trigger on public.%I from anon', t.relname);
    execute format('revoke truncate, references, trigger on public.%I from authenticated', t.relname);
    foreach cmd in array array['a', 'w', 'd'] loop
      priv := case cmd when 'a' then 'insert' when 'w' then 'update' else 'delete' end;
      if not exists (select 1 from pg_policy p where p.polrelid = t.oid and p.polcmd in (cmd, '*')) then
        execute format('revoke %s on public.%I from authenticated', priv, t.relname);
      end if;
    end loop;
  end loop;
end $$;
-- Column-level grants a table-level revoke does not remove.
revoke insert (application_id, author_id, body, created_at, id), update (application_id, author_id, body, created_at, id)
  on public.application_notes from anon, authenticated;
revoke insert (domain), update (domain) on public.free_email_domains from anon, authenticated;
revoke insert (created_at, file_path, id, kind, org_id, original_name, uploaded_by),
       update (created_at, file_path, id, kind, org_id, original_name, uploaded_by)
  on public.organization_documents from anon, authenticated;
revoke update (created_at, granted, id, statement_version, student_id) on public.employer_visibility_consents
  from anon, authenticated;
revoke insert (accepted_at, accepted_by, created_at, email, expires_at, id, invited_by, job_title, last_sent_at,
               org_id, revoked_at, role, send_count, token),
       update (accepted_at, accepted_by, created_at, email, expires_at, id, invited_by, job_title, last_sent_at,
               org_id, revoked_at, role, send_count, token)
  on public.organization_invitations from anon, authenticated;
revoke insert (created_at, id, invited_by, job_title, org_id, role, status, updated_at, user_id),
       update (created_at, id, invited_by, job_title, org_id, role, status, updated_at, user_id)
  on public.organization_members from anon, authenticated;
do $$
declare cols text;
begin
  select string_agg(quote_ident(column_name), ', ') into cols
    from information_schema.columns where table_schema = 'public' and table_name = 'organizations';
  execute format('revoke insert (%s), update (%s) on public.organizations from anon, authenticated', cols, cols);
  select string_agg(quote_ident(column_name), ', ') into cols
    from information_schema.columns where table_schema = 'public' and table_name = 'profiles';
  execute format('revoke insert (%s) on public.profiles from anon, authenticated', cols);
  execute format('revoke update (%s) on public.profiles from anon', cols);
end $$;
-- A consent row's time is the server's, so the newest row is really the newest.
create or replace function public.consent_server_time()
returns trigger language plpgsql set search_path = public as $$
begin
  new.created_at := now();
  return new;
end $$;
drop trigger if exists employer_visibility_consents_time on public.employer_visibility_consents;
create trigger employer_visibility_consents_time before insert on public.employer_visibility_consents
  for each row execute function public.consent_server_time();

-- ---------------------------------------------------------------------------
-- H. Notes and documents
-- ---------------------------------------------------------------------------
drop policy if exists app_notes_delete_own on public.application_notes;
create policy app_notes_delete_own on public.application_notes for delete
  using (author_id = auth.uid() and exists (
    select 1 from public.applications a
     where a.id = application_notes.application_id and public.org_can(a.org_id, 'applicant.view')));

create or replace function public.org_review_open(p_org uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.organizations where id = p_org and verification_status = 'pending')
$$;
revoke execute on function public.org_review_open(uuid) from public, anon;
grant execute on function public.org_review_open(uuid) to authenticated;

drop policy if exists org_documents_delete_own on public.organization_documents;
create policy org_documents_delete_own on public.organization_documents for delete
  using (public.org_can(org_id, 'org.profile') and not public.org_review_open(org_id));

drop policy if exists org_documents_delete on storage.objects;
create policy org_documents_delete on storage.objects for delete
  using (bucket_id = 'org-documents'
         and public.org_can(((storage.foldername(name))[1])::uuid, 'org.profile')
         and not public.org_review_open(((storage.foldername(name))[1])::uuid));

-- ---------------------------------------------------------------------------
-- F. Talent pools respect withdrawn consent
-- ---------------------------------------------------------------------------
create or replace function public.company_list_pool_candidates(p_pool uuid)
returns table (candidate_id uuid, full_name text, location text, college text, track_name text, skills text[],
               best_ai_score numeric, note text, added_at timestamptz, added_by_name text,
               still_discoverable boolean, already_applied boolean)
language plpgsql stable security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.talent_pools where id = p_pool;
  if v_org is null or not public.org_can(v_org, 'applicant.view') then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  -- A candidate who withdrew consent and never applied stays on the list as a
  -- placeholder only: no name, location, college, track, skills or score.
  return query
    select m.candidate_id,
           case when v.ok then pr.full_name end,
           case when v.ok then sp.location end,
           case when v.ok then sp.college end,
           case when v.ok then ct.name end,
           case when v.ok then coalesce((select array_agg(s.skill order by s.skill)
                       from public.student_skills s where s.student_id = m.candidate_id), '{}'::text[])
                else '{}'::text[] end,
           case when v.ok then (select max(r.score) from public.assessment_results r
                                 where r.student_id = m.candidate_id and not r.is_demo) end,
           m.note, m.created_at,
           (select p2.full_name from public.profiles p2 where p2.id = m.added_by),
           v.disc, v.applied
      from public.talent_pool_members m
      join public.profiles pr on pr.id = m.candidate_id
      left join public.student_profiles sp on sp.user_id = m.candidate_id
      left join public.career_tracks ct on ct.id = sp.career_track_id
      cross join lateral (
        select d.disc, d.applied, d.disc or d.applied as ok
          from (select public.candidate_is_discoverable(m.candidate_id) as disc,
                       exists (select 1 from public.applications a
                                where a.org_id = v_org and a.candidate_id = m.candidate_id) as applied) d
      ) v
     where m.pool_id = p_pool
     order by m.created_at desc;
end $$;

create or replace function public.company_open_conversation(p_org uuid, p_candidate uuid, p_application uuid default null, p_subject text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_id uuid;
  v_allowed boolean;
begin
  perform public.require_org_capability(p_org, 'message.send');

  select exists (
    select 1 from public.applications a where a.org_id = p_org and a.candidate_id = p_candidate
  ) or (public.is_org_verified(p_org) and public.org_can(p_org, 'candidate.search')
         and public.candidate_is_discoverable(p_candidate)) into v_allowed;
  if not v_allowed then
    raise exception 'You can only message candidates who applied to you or who are discoverable.' using errcode = 'GZ001';
  end if;
  if p_application is not null and not exists (
    select 1 from public.applications a
     where a.id = p_application and a.org_id = p_org and a.candidate_id = p_candidate
  ) then
    raise exception 'That application does not match this candidate.' using errcode = 'GZ001';
  end if;

  select id into v_id from public.conversations
   where org_id = p_org and candidate_id = p_candidate and application_id is not distinct from p_application;
  if v_id is not null then return v_id; end if;

  insert into public.conversations (org_id, candidate_id, application_id, subject, created_by)
  values (p_org, p_candidate, p_application, nullif(btrim(p_subject), ''), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

create or replace function public.company_add_to_pool(p_pool uuid, p_candidate uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_org uuid;
  v_allowed boolean;
begin
  select org_id into v_org from public.talent_pools where id = p_pool;
  if v_org is null then
    raise exception 'That shortlist does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'pool.write');

  select exists (
    select 1 from public.applications a where a.org_id = v_org and a.candidate_id = p_candidate
  ) or (public.is_org_verified(v_org) and public.org_can(v_org, 'candidate.search')
         and public.candidate_is_discoverable(p_candidate)) into v_allowed;

  if not v_allowed then
    raise exception 'That candidate is not discoverable by your organization.' using errcode = 'GZ001';
  end if;

  insert into public.talent_pool_members (pool_id, org_id, candidate_id, note, added_by)
  values (p_pool, v_org, p_candidate, nullif(btrim(p_note), ''), auth.uid())
  on conflict (pool_id, candidate_id) do update set note = coalesce(excluded.note, public.talent_pool_members.note);

  perform public.org_audit(v_org, 'pool.candidate_added', 'talent_pool_members', p_candidate::text,
                           jsonb_build_object('pool_id', p_pool));
end $$;

-- ---------------------------------------------------------------------------
-- G. Evaluations and messages
-- ---------------------------------------------------------------------------
create or replace function public.company_save_evaluation(
  p_interview uuid,
  p_overall int default null,
  p_recommendation public.interview_recommendation default null,
  p_dimensions jsonb default '{}'::jsonb,
  p_strengths text default null,
  p_concerns text default null,
  p_notes text default null,
  p_submit boolean default false
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  i public.company_interviews;
  v_id uuid;
  v_assigned boolean;
begin
  select * into i from public.company_interviews where id = p_interview;
  if not found then
    raise exception 'That interview does not exist.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(i.org_id, 'interview.evaluate');

  select exists (
    select 1 from public.interview_assignments where interview_id = p_interview and user_id = auth.uid()
  ) into v_assigned;
  if not v_assigned and not public.org_can(i.org_id, 'interview.manage') then
    raise exception 'You are not assigned to this interview.' using errcode = 'GZ001';
  end if;
  -- A submitted evaluation is final, so nobody adjusts theirs after reading others'.
  if exists (select 1 from public.interview_evaluations
              where interview_id = p_interview and evaluator_id = auth.uid() and submitted_at is not null) then
    raise exception 'You already submitted your evaluation for this interview.' using errcode = 'GZ001';
  end if;
  if p_submit and p_recommendation is null then
    raise exception 'Choose a recommendation before submitting.' using errcode = 'GZ001';
  end if;
  if p_overall is not null and (p_overall < 1 or p_overall > 10) then
    raise exception 'Score from 1 to 10.' using errcode = 'GZ001';
  end if;
  if jsonb_typeof(coalesce(p_dimensions, '{}'::jsonb)) <> 'object' then
    raise exception 'Send the per-skill scores as an object.' using errcode = 'GZ001';
  end if;

  insert into public.interview_evaluations (
    interview_id, org_id, evaluator_id, overall_score, recommendation,
    dimension_scores, strengths, concerns, notes, submitted_at
  ) values (
    p_interview, i.org_id, auth.uid(), p_overall, p_recommendation,
    coalesce(p_dimensions, '{}'::jsonb), nullif(btrim(p_strengths), ''),
    nullif(btrim(p_concerns), ''), nullif(btrim(p_notes), ''),
    case when p_submit then now() end
  )
  on conflict (interview_id, evaluator_id) do update set
    overall_score    = excluded.overall_score,
    recommendation   = excluded.recommendation,
    dimension_scores = excluded.dimension_scores,
    strengths        = excluded.strengths,
    concerns         = excluded.concerns,
    notes            = excluded.notes,
    submitted_at     = case when p_submit then coalesce(public.interview_evaluations.submitted_at, now())
                            else public.interview_evaluations.submitted_at end
  returning id into v_id;

  if p_submit then
    perform public.org_audit(i.org_id, 'interview.evaluation_submitted', 'interview_evaluations', v_id::text,
                             jsonb_build_object('interview_id', p_interview));
  end if;
  return v_id;
end $$;

create or replace function public.send_message(p_conversation uuid, p_body text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  c public.conversations;
  v_side text;
  v_id uuid;
begin
  select * into c from public.conversations where id = p_conversation;
  if not found then
    raise exception 'That conversation does not exist.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(p_body), '') = '' then
    raise exception 'Write a message first.' using errcode = 'GZ001';
  end if;

  if c.candidate_id = auth.uid() then
    v_side := 'candidate';
  elsif public.org_can(c.org_id, 'message.send') then
    v_side := 'company';
  else
    raise exception 'You cannot write in this conversation.' using errcode = 'GZ001';
  end if;

  -- Flood control: 20 messages per person per 10 minutes, 200 per day.
  if (select count(*) from public.messages
       where sender_id = auth.uid() and created_at > now() - interval '10 minutes') >= 20
     or (select count(*) from public.messages
          where sender_id = auth.uid() and created_at > now() - interval '1 day') >= 200 then
    raise exception 'You are sending messages too quickly. Wait a few minutes and try again.' using errcode = 'GZ001';
  end if;
  insert into public.messages (conversation_id, sender_id, sender_side, body)
  values (p_conversation, auth.uid(), v_side, left(btrim(p_body), 8000))
  returning id into v_id;
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- E. Identity of a verified organization
-- ---------------------------------------------------------------------------
create or replace function public.company_update_organization(p_org uuid, p_patch jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_allowed text[] := array[
    'name','legal_name','tagline','description','industry','company_size','founded_year',
    'website_url','linkedin_url','careers_url','contact_email','contact_phone',
    'registration_number','tax_id','logo_path',
    'business_id_type','registered_address_line1','registered_address_line2',
    'registered_city','registered_state','registered_postal_code','registered_country'
  ];
  -- Fields the verification review relies on. Changing one of these on an
  -- organization that is already verified or under review is audited
  -- separately, so an administrator can see it happened after approval.
  v_sensitive text[] := array['name','legal_name','website_url','registration_number','tax_id',
    'business_id_type','registered_address_line1','registered_city','registered_postal_code',
    'registered_country'];
  v_key text;
  v_val text;
  v_old text;
  v_status public.org_verification_status;
  v_changed_sensitive text[] := '{}';
begin
  perform public.require_org_capability(p_org, 'org.profile');
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' or p_patch = '{}'::jsonb then
    raise exception 'Nothing to save.' using errcode = 'GZ001';
  end if;
  for v_key in select jsonb_object_keys(p_patch) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'That field cannot be changed here.' using errcode = 'GZ001';
    end if;
  end loop;
  if p_patch ? 'name' and coalesce(btrim(p_patch ->> 'name'), '') = '' then
    raise exception 'The organization name cannot be empty.' using errcode = 'GZ001';
  end if;

  select verification_status into v_status from public.organizations where id = p_org for update;

  for v_key in select jsonb_object_keys(p_patch) loop
    v_val := nullif(btrim(p_patch ->> v_key), '');
    if v_key = 'contact_email' then v_val := lower(v_val); end if;
    if v_key = 'business_id_type' then v_val := lower(v_val); end if;
    -- Only a real change counts: the profile form sends every field on each save.
    if v_key = any (v_sensitive) then
      execute format('select %I::text from public.organizations where id = $1', v_key)
        into v_old using p_org;
      if v_old is distinct from v_val then
        v_changed_sensitive := array_append(v_changed_sensitive, v_key);
        -- Verification vouches for these exact details; changing them is a request to Hiriza.
        if v_status = 'verified' and v_key in ('name', 'legal_name', 'registration_number', 'tax_id',
                                                'business_id_type', 'website_url') then
          raise exception 'The % of a verified organization cannot be changed here. Send an account request from Settings so Hiriza can check the change.',
            replace(v_key, '_', ' ') using errcode = 'GZ001';
        end if;
      end if;
    end if;
    -- Column names come only from the fixed allow-list above, never from input.
    begin
      execute format('update public.organizations set %I = $1::%s where id = $2',
                     v_key,
                     case when v_key = 'founded_year' then 'int' else 'text' end)
        using v_val, p_org;
    exception
      when check_violation or invalid_text_representation or numeric_value_out_of_range then
        raise exception 'The value for % is not valid.', replace(v_key, '_', ' ') using errcode = 'GZ001';
    end;
  end loop;

  perform public.org_audit(p_org, 'organization.updated', 'organizations', p_org::text,
                           jsonb_build_object('fields', (select array_agg(k) from jsonb_object_keys(p_patch) k)));
  if v_status in ('verified', 'pending') and array_length(v_changed_sensitive, 1) > 0 then
    perform public.org_audit(p_org, 'organization.verified_details_changed', 'organizations', p_org::text,
                             jsonb_build_object('fields', v_changed_sensitive, 'status', v_status));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- I. Smaller items
-- ---------------------------------------------------------------------------
create or replace function public.my_invitations()
returns table (
  invitation_id uuid,
  org_id        uuid,
  org_name      text,
  org_logo_path text,
  role          public.org_role,
  job_title     text,
  token         text,
  invited_by_name text,
  expires_at    timestamptz,
  created_at    timestamptz
)
language plpgsql stable security definer set search_path = public as $$
declare v_email text;
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  -- Only a confirmed address proves the invitation is theirs.
  v_email := public.my_confirmed_email();
  if v_email is null then
    return;
  end if;
  return query
    select i.id, i.org_id, o.name, o.logo_path, i.role, i.job_title, i.token,
           (select full_name from public.profiles where id = i.invited_by),
           i.expires_at, i.created_at
      from public.organization_invitations i
      join public.organizations o on o.id = i.org_id
     where lower(i.email) = v_email
       and i.accepted_at is null
       and i.revoked_at is null
       and i.expires_at > now()
     order by i.created_at desc;
end $$;

create or replace function public.company_request_resume(p_org uuid, p_candidate uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare
  v_reason text;
  v_path   text;
begin
  v_reason := public.resume_access_reason(p_org, p_candidate);
  if v_reason is null then
    raise exception 'You are not allowed to open this resume.' using errcode = 'GZ001';
  end if;

  select resume_path into v_path from public.student_profiles where user_id = p_candidate;
  if v_path is null then
    raise exception 'This candidate has not uploaded a resume.' using errcode = 'GZ001';
  end if;
  -- The signed link is minted with the service role, so the path must be the candidate's own.
  if v_path not like p_candidate::text || '/%' or v_path like '%..%' or v_path like '%//%' then
    raise exception 'That resume is no longer available.' using errcode = 'GZ001';
  end if;

  insert into public.document_access_log (org_id, actor_id, subject_id, bucket, file_path, reason)
  values (p_org, auth.uid(), p_candidate, 'resumes', v_path, v_reason);

  perform public.org_audit(p_org, 'resume.opened', 'student_profiles', p_candidate::text,
                           jsonb_build_object('reason', v_reason));

  return jsonb_build_object('bucket', 'resumes', 'path', v_path, 'reason', v_reason);
end $$;

create or replace function public.record_job_view(p_job uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from public.jobs j
                  where j.id = p_job and public.job_is_live(j) and public.is_org_verified(j.org_id)) then
    return;
  end if;
  insert into public.job_views (job_id, viewer_id)
  values (p_job, auth.uid())
  on conflict do nothing;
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
    employment_type, work_arrangement, experience_level, location_city, location_country,
    min_experience_years, salary_min, salary_max, salary_currency, salary_period, salary_is_public,
    openings, skills, application_deadline, hiring_manager_id, created_by, status,
    category, education_level, education_details, working_hours, shift_type, travel_required,
    working_conditions
  ) values (
    j.org_id, left(j.title || ' (copy)', 160), j.description, j.responsibilities, j.requirements,
    j.benefits, j.career_track_id, j.employment_type, j.work_arrangement, j.experience_level,
    j.location_city, j.location_country, j.min_experience_years, j.salary_min, j.salary_max,
    j.salary_currency, j.salary_period, j.salary_is_public, j.openings, j.skills,
    null,
    (select m.user_id from public.organization_members m
      where m.org_id = j.org_id and m.user_id = j.hiring_manager_id and m.status = 'active'),
    auth.uid(), 'draft',
    j.category, j.education_level, j.education_details, j.working_hours, j.shift_type,
    j.travel_required, j.working_conditions
  ) returning id into v_new;

  insert into public.job_screening_questions (job_id, position, prompt, kind, options, is_required, knockout_expected)
  select v_new, q.position, q.prompt, q.kind, q.options, q.is_required, q.knockout_expected
    from public.job_screening_questions q where q.job_id = p_job;

  perform public.org_audit(j.org_id, 'job.duplicated', 'jobs', v_new::text, jsonb_build_object('from', p_job));
  return v_new;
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
      'location_country', j.location_country, 'min_experience_years', j.min_experience_years,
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
      'renewal_count', j.renewal_count) end
  );
end $$;
