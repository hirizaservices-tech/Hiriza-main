-- =============================================================================
-- 0032  Team read policies that still looked up public.jobs as the caller
--
-- Migration 0031 (applied) removed every client SELECT privilege on public.jobs,
-- so that a vacancy's employer cannot be learned through the table API. Three RLS
-- policies on other tables still joined public.jobs as the calling user:
--
--   job_screening_questions.screening_select_team
--   job_views.job_views_select_team
--   job_status_history.job_history_select_team
--
-- Since 0031 any direct read of those tables failed with "permission denied for
-- table jobs" for every signed-in user, including the vacancy's own team. Nothing
-- leaked, but the policies no longer worked.
--
-- They now call caller_on_job_team(), a SECURITY DEFINER helper that answers only
-- "is the caller on this job's team (with this capability)?". It returns a boolean
-- about the caller, never the organization, so it cannot be used to discover which
-- employer posted a vacancy. Migration 0031 itself is unchanged.
-- =============================================================================

create or replace function public.caller_on_job_team(p_job uuid, p_capability text default null)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((
    select case when p_capability is null then public.is_org_member(j.org_id)
                else public.org_can(j.org_id, p_capability) end
      from public.jobs j where j.id = p_job), false)
$$;
revoke execute on function public.caller_on_job_team(uuid, text) from public;
-- Policies are evaluated for every role that queries the table, so the helper must be
-- executable by them; it answers only about the caller (false for a visitor).
grant execute on function public.caller_on_job_team(uuid, text) to anon, authenticated, service_role;

drop policy if exists screening_select_team on public.job_screening_questions;
create policy screening_select_team on public.job_screening_questions for select
  using (public.caller_on_job_team(job_id));

drop policy if exists job_views_select_team on public.job_views;
create policy job_views_select_team on public.job_views for select
  using (public.caller_on_job_team(job_id, 'analytics.view'));

drop policy if exists job_history_select_team on public.job_status_history;
create policy job_history_select_team on public.job_status_history for select
  using (public.caller_on_job_team(job_id));
