# HIRIZA Main Platform — Performance and Error Remediation Report

**Project artifact:** `Hiriza-main.zip`  
**Release scope:** Company Side V1. Find Candidates, Talent Pool, Interviews, Messages, and Analytics screens remain deferred. Their existing backend is retained and reviewed; the changes below do not enable those screens.  
**Working migration:** `0035_performance_optimizations.sql`  
**Live deployment status:** No database migration, Edge Function deployment, secret rotation, GitHub push, or Netlify deployment was performed during this ZIP remediation.

## 1. Browser console error

The screenshot shows two failed calls to `/rpc/search_jobs` with `net::ERR_NAME_NOT_RESOLVED`. This is a hostname/DNS resolution failure before the database RPC can return a SQL result. It does not prove that `search_jobs` itself is defective.

The ZIP contains `.env.example` with placeholder values and does not contain the actual `.env.local` or Netlify environment values. The hostname fragment visible in the screenshot also does not match the previously recorded production project reference `qgfmaaelvasgfhaihhkn`. The actual runtime `VITE_SUPABASE_URL` must be checked against the intended Supabase project's Dashboard; no URL or key has been fabricated or hardcoded.

Code-side changes:
- `src/company/useRpc.ts` detects common browser/network fetch failures and returns a safe, actionable message referring to `VITE_SUPABASE_URL` and DNS rather than exposing low-level implementation errors.
- `src/pages/landing/LatestJobs.tsx` now displays that query error instead of leaving the failed request unexplained.
- `src/pages/student/StudentOverview.tsx` catches failed overview/search requests and presents an error state instead of allowing an unhandled async failure.
- `src/pages/student/StudentShell.tsx` keeps the last successfully loaded shell identity if a refresh fails.

**External blocker remains:** The DNS failure cannot be cleared by source changes alone. It remains pending until the real local/hosted environment value is verified and the correct project host resolves.

## 2. N+1 query audit and fixes

The SQL query inventory covered migrations `0001`–`0034`, RPC definitions, frontend Supabase reads, and Edge Function worker loops. Eighteen row-dependent read patterns in SQL RPCs are rewritten in additive migration `0035`:

| RPC | Remediation |
|---|---|
| `company_list_jobs` | Replaces per-job view/application count subqueries with scoped grouped aggregates and joins. Preserves the full moderation/expiry return contract. |
| `company_job_history` | Replaces per-history-row actor-name lookup with a `LEFT JOIN` to profiles. |
| `company_list_applications` | Pages applications first, then batches skills, best non-demo assessment score, and interview counts for the page. |
| `search_jobs` | Groups applicant counts for the returned page instead of looking up a count separately per job. Existing privacy/deadline filters remain. |
| `company_list_webhooks` | Computes pending delivery counts grouped by webhook once, then joins the result. |
| `company_get_application` | Joins author/profile details while aggregating the single application's history and notes instead of running a profile lookup for each nested row. |
| `org_list_invitations` | Joins inviter profile data rather than issuing a scalar lookup per invitation. |
| `company_dashboard` | Joins actor details for recent activity. Dashboard-wide fixed metrics remain bounded aggregates, not per-row N+1 queries. |
| `company_list_pool_candidates` | Batches discoverability, consent, skill, score, and application facts across the page; retains the database consent/privacy gates. |
| `company_list_interviews` | Batches interview assignment and evaluation metrics across the result set. |
| `admin_list_organizations` | Aggregates member, document, and job counts by organization once rather than correlated per-organization counts. |
| `admin_list_account_requests` | Joins requester organization/member role details. |
| `company_list_pools` | Groups pool member counts once instead of one count per pool. |
| `company_search_candidates` | Batches discoverability, consent, skill, score, and application checks across the candidate page. Candidate-discovery UI remains deferred. |
| `company_job_performance` | Aggregates views, applications, and status history across the relevant jobs rather than per-job correlated scans. |
| `company_timeseries` | Aggregates source metrics by date and joins a date spine rather than rescanning sources for each date. |
| `list_conversations` | Batches latest-message previews and unread counts per conversation. Messages UI remains deferred. |
| `admin_organization_flags` | Batches owner, document, and verification-attempt facts while preserving admin-only checks and warning rules. |

The audit found no repeated per-row Supabase read loop in the active Company Side frontend. The student profile's independent reads are issued together with `Promise.all`; they're a fixed set of parallel reads, not one request per returned row. Edge Function loops process already-claimed email/webhook batches and perform per-message/per-destination external side effects. Those are intentional delivery fan-outs, not read-path N+1 queries. Lifecycle and recipient notification work likewise writes distinct audit/notification events per affected job/user and is retained to preserve domain semantics.

Single-record detail RPCs can still contain multiple bounded aggregates for that one record; those are not list N+1s. The migration preserves existing authorization, role checks, candidate discovery consent, contact-release rules, and webhook worker checks.

## 3. Database indexes

The complete **34-index plan is in `PERFORMANCE_INDEX_PLAN.md`** and is implemented as additive DDL in `supabase/migrations/0035_performance_optimizations.sql`. The plan was made before any database application. Existing indexes from migrations `0001`–`0034` are reused; no earlier migration was edited.

The additions cover trigram search, organization-scoped application/profile listing, ordered location/document/reference data, webhook queue aggregation, audit filtering, assessment/interview aggregation, published-job filters, candidate-search filters, unread messages, and job ordering. Partial/composite indexes are used where the query's predicate/order requires them rather than creating an indiscriminate index for every low-selectivity flag.

**Database status:** `0035` is in the project ZIP only. It has not been applied to staging or production. The staging-first requirement remains; no staging project reference was provided here. Production's previously applied migration history is not touched.

## 4. Cache and invalidation changes

- Added `src/lib/cache.ts`: TTL-based async cache with in-flight request coalescing, exact/prefix invalidation, and protection against invalidated in-flight requests repopulating stale values.
- Added `src/lib/referenceData.ts`: active career tracks cached for five minutes, with an explicit invalidation function.
- `company_get_settings` is cached for 60 seconds in Company Preferences and new Job Editor defaults; successful settings edits invalidate the argument-specific RPC cache and reload current values.
- Company location and document lists are cached for 60 seconds with organization-scoped keys. Successful add/remove/upload operations invalidate the corresponding key and reload it.
- Navigation menus are static module constants bundled with the application; they already avoid repeat network requests and do not need a second runtime cache.
- Added unit tests for TTL reuse, in-flight coalescing, stale in-flight invalidation, and prefix invalidation in `src/lib/cache.test.ts`.

## 5. Optimistic updates and rollback

| Interaction | Immediate UI behavior | Failure behavior |
|---|---|---|
| Company job status | The job row status is updated immediately. | Previous query data is restored and an error flash is shown. |
| Notification preferences | The preference checkboxes update immediately. | Previous preference list is restored and an error flash is shown. |
| Webhook active toggle | Active state updates immediately. | Previous webhook list is restored and an error flash is shown. |
| Company profile save | Profile row is updated optimistically while the RPC runs. | Previous row and form values are restored with the RPC error. |
| Member details save | The cached member-detail record updates before the RPC. | Cached record and input values revert to the persisted values with an error flash. |
| Company location add/remove | The row is added/removed immediately. | The previous list is restored with an explanatory error. |
| Business registration/tax details | Inputs are preserved while saving; server failure restores the last persisted values. | Error flash identifies that the save failed. |
| Organization preferences save | Cached settings and controlled form state update optimistically. | Previous cache and form values are restored; an error flash is shown. |

Job Editor keeps the user's in-progress draft in the form while saving. It does not invent a temporary database identifier for a newly-created job; the saved route changes only after the database returns the real job ID. No active Company Side V1 "like" feature exists. Bookmark/save-to-pool UI belongs to deferred Talent Pool and remains deferred, not activated by this performance pass.

## 6. Images and layout stability

The source audit found three actual `<img>` elements in the application:
- Company navigation logo: fixed `34 × 34`, eager because it is in the visible navigation shell.
- Student avatar: fixed dimensions derived from the avatar component's `size` prop, eager because it is in the visible navigation shell.
- Company profile logo: fixed `72 × 72`, `loading="lazy"`, and `decoding="async"`.

All three have intrinsic dimensions to reserve layout space. No other `<img>` elements were found in the source scan. CSS background artwork is not a content image and is not lazy-loadable with the HTML image loading attribute.

## 7. Implementation status and validation

| Area | Result |
|---|---|
| N+1 remediation | 18 SQL RPC read paths rewritten in local migration `0035`. |
| Index additions | 34 additive indexes listed in `PERFORMANCE_INDEX_PLAN.md` and defined in `0035`. |
| Cache | Generic cache helper, reference-data cache, settings/profile-list cache integration, invalidation hooks and unit tests added. |
| Optimistic UI | Company V1 status/settings/profile/location/member-detail interactions updated with rollback/error feedback. |
| Image layout | All three found `<img>` tags have fixed intrinsic sizing; below-content company logo uses lazy loading. |
| Supabase hostname error | Application error handling improved; actual DNS/environment endpoint remains externally blocked and must be verified. |
| Unit tests / typecheck / build | **Not re-run for this artifact.** `node_modules` was absent in the supplied ZIP and `npm ci` stalled in this sandbox. A global TypeScript invocation also could not resolve the project's `node` and `vite/client` type packages. |
| SQL execution | **Not run.** No SQL engine or staging database was available; do not treat `0035` as SQL-runtime-verified. |
| Production deployment | Not performed. No production DB changes or Edge Function deployments were made. |

Before release, install the exact locked dependencies on the Windows development machine and run `npm run check` in CMD. Apply migration `0035` to staging first, inspect all statements/function contracts there, then run the staging workflow tests. Only after that may the same migration be considered for production.

## 8. Backend feature inventory present in the project

The following functionality is represented by the existing migrations, RPCs, triggers, storage policies, and Edge Functions in the ZIP. “Present in project” does not mean that external providers are configured or that the code is currently deployed in the live Supabase project.

### Company Side V1
- Supabase Auth-backed user profiles, company account onboarding, organization creation, membership, roles, and capability checks.
- Organization-scoped RLS policies and tenant isolation.
- Company profile editing, business details, organization locations, logo/document storage, verification submission, verification history, and admin verification decisions.
- Company team membership, invitations, role management, invitation acceptance/cancellation, and leaving an organization.
- Job draft creation/editing, screening questions, duplicate, review submission, moderation approval/rejection, publish/pause/close/expiry lifecycle, and job history.
- Company applicant list, pagination/filtering, application stage workflow, eligibility/knockout details, notes/history, interview-related metrics, privacy-gated contact data, and audited resume request access.
- Company dashboard metrics, audit activity, organization settings/privacy preferences, notification preferences, and account requests.
- Organization webhooks for Slack, Teams, and generic HTTPS destinations; signing and delivery queues/retries are implemented in code.

### Retained backend with deferred screens
- Candidate discoverability/consent, candidate search, skills/experience/profile projections, and Talent Pool membership/shortlists.
- Interview scheduling, panel assignments, candidate response states, evaluation forms, and interview aggregates.
- Conversations, messages, and unread counts.
- Analytics/performance aggregation and time-series metrics.
- Admin organization verification, job moderation, account management, question bank, API-key management, audit logs, flags, and background-job controls.

### Assessment and interview services
- Assessment templates/question bank, attempts/sessions, answer storage, scoring/results, cooldown/eligibility rules, and result history.
- AI interview session turn and scoring Edge Functions, with demo/simulated behavior where an external AI provider is unavailable.

### Storage, notifications, workers, and security
- Private company logo/document/resume/avatar storage paths and access policies.
- Resume authorization via `company_request_resume` and the audited `company-resume-url` Edge Function with short-lived signed URLs.
- In-app notifications, preference categories, email outbox, webhook delivery queue, retries, and scheduled worker orchestration.
- Edge Functions: `admin-create-user`, `company-resume-url`, `interview-turn`, `score-ai-interview`, `send-email`, and `send-webhooks`.
- Shared browser-origin checks, worker-token checks, input validation, database authorization, RLS, auditing, and service-role isolation.

### Explicitly not completed/configured by this artifact
- Resend delivery: no Resend key or verified sending domain was supplied.
- AI provider: deliberately excluded by project instruction; no Anthropic/Gemini keys configured.
- Actual production/staging environment variables: not supplied in the ZIP and not fabricated.
- Supabase staging migration execution and production deployment: pending.
- GitHub push and Netlify deployment: pending and deferred until backend acceptance.
- Find Candidates, Talent Pool, Interviews, Messages, and Analytics screens: remain hidden/deferred for the Company Side V1 release, although their existing backend is retained.

## 9. File-by-file change register

| File | Change |
|---|---|
| `src/company/useRpc.ts` | Network/DNS error classification, opt-in RPC TTL cache, cache invalidation and optimistic `setData` with stale-response protection. |
| `src/lib/cache.ts` *(new)* | Generic TTL cache, in-flight request coalescing, and stale in-flight invalidation protection. |
| `src/lib/cache.test.ts` *(new)* | Automated unit tests for cache expiry/reuse, coalescing, invalidation and prefix invalidation. |
| `src/lib/referenceData.ts` *(new)* | Five-minute active career-track reference cache and invalidation API. |
| `src/company/CompanyShell.tsx` | Intrinsic logo dimensions and asynchronous image decode. |
| `src/company/pages/CompanyProfile.tsx` | Profile optimistic save/rollback, member-details optimistic save/rollback, organization-scoped location/document cache and invalidation, optimistic location mutations, fixed/lazy company-logo image sizing. |
| `src/company/pages/JobEditor.tsx` | Cached organization settings and reuse of cached active career-track reference data; cancels stale component updates on unmount. |
| `src/company/pages/Jobs.tsx` | Optimistic job-status update with rollback and error feedback. |
| `src/company/pages/Settings.tsx` | 60-second organization settings cache, settings cache invalidation, optimistic preference and webhook toggles, and rollback of settings form/cache on failure. |
| `src/pages/landing/LatestJobs.tsx` | Displays the actual safe RPC/network error state for latest-job loading. |
| `src/pages/student/Jobs.tsx` | Reuses cached career-track reference data and avoids state updates after unmount. |
| `src/pages/student/StudentOverview.tsx` | Guards absent sessions, catches request failures, and prevents stale async state updates after unmount. |
| `src/pages/student/StudentProfile.tsx` | Reuses cached career-track reference data, loads related profile data in parallel, and handles failures with guaranteed loading-state cleanup. |
| `src/pages/student/StudentShell.tsx` | Reserves avatar layout dimensions, decodes asynchronously, and retains the last known shell identity during temporary request failures. |
| `supabase/migrations/0035_performance_optimizations.sql` *(new)* | 34 proposed indexes and 18 batched/eager-loaded RPC replacements. |
| `PERFORMANCE_INDEX_PLAN.md` *(new)* | Full pre-application index register and staging-first plan. |
| `PERFORMANCE_REMEDIATION_REPORT.md` *(new)* | Audit, implementation, validation, and backend feature inventory. |

No existing migration was edited and no existing project file was intentionally removed.
