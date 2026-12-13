# HIRIZA — Performance & Index Report

**Consolidated from:** `PERFORMANCE_INDEX_PLAN.md` and `PERFORMANCE_REMEDIATION_REPORT.md`.  
**Migration:** `supabase/migrations/0035_performance_optimizations.sql` (additive DDL; `0001`–`0034` unmodified).

---

## 1. SQL N+1 Query Remediation (`0035_performance_optimizations.sql`)

Eighteen row-dependent read patterns in SQL RPCs were rewritten in migration `0035` to use grouped aggregates, batched CTEs, and `LEFT JOIN`s while preserving all authorization, privacy, and consent gates:
- **Company Side**: `company_list_jobs`, `company_job_history`, `company_list_applications`, `company_list_webhooks`, `company_get_application`, `org_list_invitations`, `company_dashboard`.
- **Candidate & Public**: `search_jobs`, `list_conversations`.
- **Admin**: `admin_list_organizations`, `admin_list_account_requests`, `admin_organization_flags`.
- **Deferred V2/V3 Backend**: `company_list_pool_candidates`, `company_list_interviews`, `company_list_pools`, `company_search_candidates`, `company_job_performance`, `company_timeseries`.

---

## 2. Database Index Plan (34 Additive Indexes in `0035`)

`0035_performance_optimizations.sql` enables `pg_trgm` (`WITH SCHEMA extensions`) and adds 34 workload-based partial, composite, and GIN trigram indexes covering:
- **Trigram substring search**: `profiles` (`full_name`, `email`), `jobs` (`title`, `location_city`, `location_country`), `organizations` (`name`), `student_profiles` (`location`, `college`, `degree`, `branch`), `student_skills` (`skill`).
- **Company & ATS queries**: `applications (org_id, applied_at DESC)`, `applications (org_id, job_id, applied_at DESC)`, `applications (org_id, candidate_id)`, `jobs` display ordering & published listing order, `organization_locations`, `organization_documents`, `organization_webhooks`, `webhook_deliveries` pending queue, `audit_logs` by `org_id`, `organization_members` active roles.
- **Assessments & Interviews**: `assessment_results` best non-demo score, `company_interviews` active count, `interview_evaluations` submitted lookup.
- **Public Job Filters & Messaging**: Partial indexes on `jobs` (`employment_type`, `work_arrangement`, `experience_level`, `application_deadline`) where `status = 'published'`, `career_tracks_active_sort`, `messages_unread_by_conversation`.

*Deployment note*: Apply `0035` to a staging Supabase project first before production.

---

## 3. Frontend Caching, Optimistic Updates & Layout Stability

- **TTL Cache (`src/lib/cache.ts`)**: In-memory TTL cache with in-flight coalescing and stale-load protection (`getCachedValue`, `invalidateCachedValue`, `invalidateCachedValues`), verified by `src/lib/cache.test.ts` (4 tests). Used for `career_tracks` (`src/lib/referenceData.ts`, 5m TTL), `company_get_settings` (60s TTL), `organization_locations` (60s TTL), and `organization_documents` (60s TTL).
- **Optimistic Updates with Rollback**: Implemented for job status toggles, notification preferences, webhook toggles, company profile saves, member details, locations, and organization preferences.
- **Network Failure Messaging**: `src/company/useRpc.ts` maps `ERR_NAME_NOT_RESOLVED` / `Failed to fetch` to an actionable `VITE_SUPABASE_URL` / DNS message instead of raw browser exceptions.
- **Layout Stability**: All `<img>` tags specify explicit dimensions (`34×34` nav logo, `size` prop avatar, `72×72` company logo with `loading="lazy"` and `decoding="async"`).
- **Pending Optimization**: Main Vite JS chunk (`dist/assets/index-*.js`) is ~1,030 kB minified (`282.77 kB` gzip); route-level `React.lazy` splitting for `/student`, `/company`, and `/admin` can be added in a future pass.
