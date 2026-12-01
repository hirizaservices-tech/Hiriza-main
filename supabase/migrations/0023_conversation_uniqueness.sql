-- =============================================================================
-- 0023  One general conversation per organization and candidate
--
-- Additive; no signature or behaviour change for a single caller.
--
-- BUG
--   conversations has UNIQUE (org_id, candidate_id, application_id). In
--   PostgreSQL NULLs are distinct, so that constraint does not cover threads
--   that are not tied to an application (application_id IS NULL), which is
--   what the discovery / talent-pool "Message" path opens.
--   company_open_conversation() looked for an existing thread and inserted one
--   if it found none. Two calls at the same time (a double click, or two
--   recruiters at once) both saw "none" and both inserted, so the candidate got
--   two threads and the conversation split between them.
--
-- FIX
--   1. company_open_conversation() takes a transaction-scoped advisory lock on
--      (organization, candidate) before it looks, so concurrent calls run one
--      after the other and the second finds the first one's thread. The body is
--      otherwise identical to migration 0022.
--   2. A partial unique index makes a duplicate general thread impossible at
--      the table level. It is created only when no duplicates exist already;
--      existing data is never deleted or merged by a migration. If duplicates
--      are found, a WARNING names how many, the lock in (1) still prevents new
--      ones, and the index can be created after the duplicates are merged.
-- =============================================================================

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

  -- Serialize find-or-create for this organization and candidate (released at commit).
  perform pg_advisory_xact_lock(hashtextextended('hiriza.conversation:' || p_org::text || ':' || p_candidate::text, 0));

  select id into v_id from public.conversations
   where org_id = p_org and candidate_id = p_candidate and application_id is not distinct from p_application
   order by created_at, id
   limit 1;
  if v_id is not null then return v_id; end if;

  insert into public.conversations (org_id, candidate_id, application_id, subject, created_by)
  values (p_org, p_candidate, p_application, nullif(btrim(p_subject), ''), auth.uid())
  returning id into v_id;
  return v_id;
end $$;

do $$
declare v_dupes int;
begin
  select count(*) into v_dupes from (
    select 1 from public.conversations
     where application_id is null
     group by org_id, candidate_id
    having count(*) > 1) d;
  if v_dupes = 0 then
    create unique index if not exists conversations_one_general_thread
      on public.conversations (org_id, candidate_id) where application_id is null;
  else
    raise warning 'conversations_one_general_thread not created: % organization/candidate pairs already have more than one general thread. Merge them, then create the index.', v_dupes;
  end if;
end $$;
