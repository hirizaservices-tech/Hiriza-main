# HIRIZA Main Platform — Performance Index Plan

**Migration:** `supabase/migrations/0035_performance_optimizations.sql`  
**Status:** Proposed in the working project only. It has **not** been applied to staging or production.

## Indexes proposed before database application

The query inventory found existing primary-key, unique, and purpose-built indexes for many organization, job, application, interview, notification, and worker-queue lookups. Those are reused. The following 34 additive indexes are the new high-value access paths in migration `0035`; they are not duplicate indexes from migrations `0001`–`0034`.

| # | Index | Definition (columns / predicate) | Why it is needed |
|---:|---|---|---|
| 1 | `profiles_full_name_trgm` | `profiles USING GIN (full_name gin_trgm_ops)` | Substring/name search in candidate discovery. |
| 2 | `profiles_email_trgm` | `profiles USING GIN (email gin_trgm_ops)` | Substring/email lookup where permitted by the query's authorization rules. |
| 3 | `jobs_title_trgm` | `jobs USING GIN (title gin_trgm_ops)` | Partial title matching in job search. |
| 4 | `jobs_location_city_trgm` | `jobs USING GIN (location_city gin_trgm_ops)` | City substring filtering. |
| 5 | `jobs_location_country_trgm` | `jobs USING GIN (location_country gin_trgm_ops)` | Country substring filtering. |
| 6 | `organizations_name_trgm` | `organizations USING GIN (name gin_trgm_ops)` | Organization-name lookup. |
| 7 | `applications_org_applied` | `applications (org_id, applied_at DESC)` | Company application pagination and newest-first ordering. |
| 8 | `applications_org_job_applied` | `applications (org_id, job_id, applied_at DESC)` | Company application list filtered by job and ordered by application date. |
| 9 | `organization_locations_org_hq` | `organization_locations (org_id, is_headquarters DESC)` | Company locations ordered with headquarters first. |
| 10 | `organization_documents_org_created` | `organization_documents (org_id, created_at DESC)` | Company documents listed newest first. |
| 11 | `career_tracks_active_sort` | `career_tracks (sort_order, id) WHERE is_active` | Active career-track reference list ordering. |
| 12 | `organization_webhooks_org_created` | `organization_webhooks (org_id, created_at)` | Organization-scoped webhook listing. |
| 13 | `webhook_deliveries_webhook_pending` | `webhook_deliveries (webhook_id, status) WHERE status IN ('pending','sending')` | Pending/in-flight delivery counts per webhook. |
| 14 | `audit_logs_org_created` | `audit_logs ((details ->> 'org_id'), created_at DESC)` | Organization audit activity filtering and newest-first ordering. |
| 15 | `talent_pool_members_pool_created` | `talent_pool_members (pool_id, created_at DESC)` | Deferred Talent Pool member listing, retained backend. |
| 16 | `assessment_results_student_best` | `assessment_results (student_id, score DESC) WHERE NOT is_demo` | Best real (non-demo) assessment result per student. |
| 17 | `company_interviews_application_active` | `company_interviews (application_id, status) WHERE status <> 'cancelled'` | Active interview counts per application. |
| 18 | `interview_evaluations_submitted` | `interview_evaluations (interview_id, submitted_at) WHERE submitted_at IS NOT NULL` | Submitted evaluation lookup/aggregation by interview. |
| 19 | `jobs_org_display_order` | `jobs (org_id, CASE status ... END, created_at DESC)` | Company job ordering matching the existing moderation/status precedence. |
| 20 | `jobs_employment_published` | `jobs (employment_type) WHERE status = 'published'` | Published-job employment-type filter. |
| 21 | `jobs_arrangement_published` | `jobs (work_arrangement) WHERE status = 'published'` | Published-job work-arrangement filter. |
| 22 | `jobs_level_published` | `jobs (experience_level) WHERE status = 'published'` | Published-job experience-level filter. |
| 23 | `jobs_deadline_published` | `jobs (application_deadline, published_at DESC) WHERE status = 'published'` | Published-job deadline filtering and recent publishing order. |
| 24 | `student_profiles_location_trgm` | `student_profiles USING GIN (location gin_trgm_ops)` | Deferred candidate-discovery location substring search. |
| 25 | `student_profiles_college_trgm` | `student_profiles USING GIN (college gin_trgm_ops)` | Deferred candidate-discovery college substring search. |
| 26 | `student_profiles_degree_trgm` | `student_profiles USING GIN (degree gin_trgm_ops)` | Deferred candidate-discovery degree substring search. |
| 27 | `student_profiles_branch_trgm` | `student_profiles USING GIN (branch gin_trgm_ops)` | Deferred candidate-discovery branch substring search. |
| 28 | `student_skills_skill_trgm` | `student_skills USING GIN (skill gin_trgm_ops)` | Deferred candidate-discovery skill substring search. |
| 29 | `student_profiles_career_track` | `student_profiles (career_track_id) WHERE career_track_id IS NOT NULL` | Candidate track filtering. |
| 30 | `applications_org_candidate` | `applications (org_id, candidate_id)` | Company candidate/application lookup within an organization. |
| 31 | `talent_pool_members_org_candidate` | `talent_pool_members (org_id, candidate_id)` | Deferred Talent Pool candidate membership lookup. |
| 32 | `messages_unread_by_conversation` | `messages (conversation_id, sender_side) WHERE read_at IS NULL` | Unread message counts by conversation/sender side. |
| 33 | `organization_members_org_role_active` | `organization_members (org_id, role, user_id) WHERE status = 'active'` | Active membership/role checks within an organization. |
| 34 | `jobs_org_published_created` | `jobs (org_id, published_at DESC NULLS LAST, created_at DESC) WHERE status = 'published'` | Organization's published-job listing order. |

`pg_trgm` is enabled additively in the migration with `CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions` before the trigram indexes.

## Existing indexes reused

The existing migrations already define indexes for common access paths including `jobs_org_status`, `jobs_discovery`, `jobs_track`, `jobs_skills`, `applications_org`, `applications_job`, `applications_cand`, job-view lookups, organization member/invitation/document/location lookups, interview assignment/evaluation lookups, notification user queues, conversation/message access, webhook organization/due-delivery access, and assessment-session paths. These are not recreated in `0035`.

## Deployment rule

- Do not edit migrations `0001`–`0034`.
- Apply `0035` to a separate Supabase staging project first, inspect its execution result, and run the database/application acceptance checks there.
- Only then apply the same migration to production.
- No staging reference was supplied with this ZIP, so this migration has deliberately not been applied anywhere.
- This is a workload-based index set. PostgreSQL does not benefit from an unconditional single-column index on every low-selectivity field; composite and partial indexes are selected to match actual predicates/orderings and to avoid unnecessary write amplification.
