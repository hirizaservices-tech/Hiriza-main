-- HIRIZA security correction: remove legacy table-level job SELECT grants.
-- Migration 0009 granted SELECT on public.jobs to anon and authenticated. Migration 0029
-- originally revoked only the org_id column, which does not cancel a table-level grant.
-- All browser job reads are through the SECURITY DEFINER search_jobs/get_job RPCs, so direct
-- PostgREST reads are unnecessary and would disclose the employer foreign key.
revoke select on table public.jobs from public, anon, authenticated;
revoke select (org_id) on table public.jobs from public, anon, authenticated;
