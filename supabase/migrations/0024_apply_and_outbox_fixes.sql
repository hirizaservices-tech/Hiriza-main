-- =============================================================================
-- 0024  Two small fixes
--
--  1. apply_to_job(): two simultaneous "Apply" clicks made the second one fail
--     with a raw unique-violation error (23505). It now gets the usual
--     "You have already applied" message. A malformed screening answer (for
--     example text where a number is expected, 22P02) gets a plain message too.
--     Nothing else in the function changes.
--  2. email_claim_batch(): a row left in "sending" by a crashed worker was
--     reclaimed every 10 minutes forever, even with no attempts left. It now
--     moves to "dead" once its attempts are used up.
-- =============================================================================

create or replace function public.apply_to_job(
  p_job uuid,
  p_cover_note text default null,
  p_answers jsonb default '[]'::jsonb
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  j public.jobs;
  v_app uuid;
  v_resume text;
  a jsonb;
  v_q public.job_screening_questions;
  v_missing int;
  v_knockout boolean := false;
begin
  -- The whole body runs in one block so the two errors a double click or a malformed
  -- answer can raise are turned into the same plain messages as the checks below.
  begin
  if not public.is_active_student() then
    raise exception 'Sign in with your job seeker account to apply.' using errcode = 'GZ001';
  end if;

  select * into j from public.jobs where id = p_job;
  if not found then
    raise exception 'That vacancy does not exist.' using errcode = 'GZ001';
  end if;
  if not public.job_is_live(j) then
    raise exception 'This vacancy is not accepting applications.' using errcode = 'GZ001';
  end if;
  if not public.is_org_verified(j.org_id) then
    raise exception 'This employer is not verified, so applications are closed.' using errcode = 'GZ001';
  end if;
  if j.application_deadline is not null and j.application_deadline < current_date then
    raise exception 'The deadline for this vacancy has passed.' using errcode = 'GZ001';
  end if;
  if exists (select 1 from public.applications where job_id = p_job and candidate_id = auth.uid()) then
    raise exception 'You have already applied to this vacancy.' using errcode = 'GZ001';
  end if;

  select resume_path into v_resume from public.student_profiles where user_id = auth.uid();
  if v_resume is null then
    raise exception 'Upload your resume on your profile before applying.' using errcode = 'GZ001';
  end if;

  if jsonb_typeof(coalesce(p_answers, '[]'::jsonb)) <> 'array' then
    raise exception 'Send your answers as a list.' using errcode = 'GZ001';
  end if;

  insert into public.applications (job_id, org_id, candidate_id, resume_path, cover_note, status)
  values (p_job, j.org_id, auth.uid(), v_resume,
          nullif(btrim(p_cover_note), ''), 'submitted')
  returning id into v_app;

  for a in select * from jsonb_array_elements(coalesce(p_answers, '[]'::jsonb)) loop
    select * into v_q from public.job_screening_questions
     where id = nullif(a ->> 'question_id', '')::uuid and job_id = p_job;
    if v_q.id is null then
      raise exception 'One of the answers does not match this vacancy.' using errcode = 'GZ001';
    end if;
    insert into public.application_screening_answers (application_id, question_id, answer_text, answer_bool, answer_number)
    values (v_app, v_q.id,
            case when v_q.kind in ('short_text','long_text','single_choice') then left(btrim(a ->> 'answer_text'), 4000) end,
            case when v_q.kind = 'yes_no'  then (a ->> 'answer_bool')::boolean end,
            case when v_q.kind = 'number'  then nullif(a ->> 'answer_number', '')::numeric end)
    on conflict (application_id, question_id) do update
      set answer_text = excluded.answer_text, answer_bool = excluded.answer_bool, answer_number = excluded.answer_number;

    if v_q.kind = 'single_choice' and coalesce(array_length(v_q.options, 1), 0) > 0
       and not (btrim(coalesce(a ->> 'answer_text', '')) = any (v_q.options)) then
      raise exception 'Choose one of the given options.' using errcode = 'GZ001';
    end if;
    if v_q.kind = 'yes_no' and v_q.knockout_expected is not null
       and (a ->> 'answer_bool')::boolean is distinct from v_q.knockout_expected then
      v_knockout := true;
    end if;
  end loop;

  select count(*) into v_missing
    from public.job_screening_questions q
   where q.job_id = p_job and q.is_required
     and not exists (
       select 1 from public.application_screening_answers s
        where s.application_id = v_app and s.question_id = q.id
          and (s.answer_text is not null or s.answer_bool is not null or s.answer_number is not null));
  if v_missing > 0 then
    raise exception 'Answer every required screening question.' using errcode = 'GZ001';
  end if;

  insert into public.application_status_history (application_id, from_status, to_status, changed_by, actor_side)
  values (v_app, null, 'submitted', auth.uid(), 'candidate');

  -- A knockout answer rejects the application immediately and says so plainly.
  if v_knockout then
    update public.applications
       set status = 'rejected', status_changed_at = now(),
           rejection_reason = 'Did not meet a required screening condition.'
     where id = v_app;
    insert into public.application_status_history (application_id, from_status, to_status, changed_by, actor_side, note)
    values (v_app, 'submitted', 'rejected', null, 'system', 'Automatic: required screening condition not met.');
  end if;

  return v_app;
  exception
    when unique_violation then
      -- Two "Apply" clicks at the same moment: both passed the check above, the
      -- table's UNIQUE (job_id, candidate_id) stopped the second one.
      raise exception 'You have already applied to this vacancy.' using errcode = 'GZ001';
    when invalid_text_representation or numeric_value_out_of_range then
      raise exception 'One of your answers is not in the right format. Check it and try again.' using errcode = 'GZ001';
  end;
end $$;

create or replace function public.email_claim_batch(p_limit int default 20)
returns table (id bigint, to_email text, template text, subject text, body_text text,
               action_path text, action_label text, attempts int)
language plpgsql security definer set search_path = public as $$
begin
  -- A row that was being sent when the worker stopped, and has no attempts left,
  -- goes to the dead letters instead of being reclaimed again and again.
  update public.email_outbox o
     set status = 'dead', locked_at = null,
         last_error = left(coalesce(o.last_error || ' | ', '') || 'Worker stopped while sending; no attempts left.', 1000)
   where o.status = 'sending' and o.locked_at < now() - interval '10 minutes' and o.attempts >= o.max_attempts;
  return query
    with due as (
      select o.id from public.email_outbox o
       where (o.status = 'pending' and o.next_attempt_at <= now())
          or (o.status = 'sending' and o.locked_at < now() - interval '10 minutes')
       order by o.next_attempt_at
       limit least(greatest(coalesce(p_limit, 20), 1), 100)
       for update skip locked
    )
    update public.email_outbox o
       set status = 'sending', locked_at = now(), attempts = o.attempts + 1
      from due where o.id = due.id
    returning o.id, o.to_email, o.template, o.subject, o.body_text, o.action_path, o.action_label, o.attempts;
end $$;
