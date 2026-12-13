# HIRIZA — Backend Technical Reference

**Consolidated from:** `BACKEND_AUDIT_REPORT.md`, `Backend_Response_Data.md`, and `HIRIZA_BACKEND_ACCEPTANCE_2026-11-30.md`.  
**Authoritative Contract:** See [INTEGRATION_CONTRACT.md](INTEGRATION_CONTRACT.md) for the shared schema, capability matrix, and privacy rules.

---

## 1. Architecture Overview

HIRIZA uses a **Supabase BaaS & Serverless** architecture (`supabase/migrations/0001`–`0036` and 6 Deno Edge Functions in `supabase/functions/`):
- **Direct Table Queries**: Used for RLS-scoped user-owned rows (`profiles`, `user_roles`, `student_profiles`, `student_skills`, `student_projects`, `student_experiences`, `employer_visibility_consents`, `organization_locations`, `organization_documents`, `career_tracks`, `assessment_results`).
- **`SECURITY DEFINER` RPCs**: Used for all cross-table, privacy-filtered, capability-checked, or multi-step workflows (`company_*`, `org_*`, `admin_*`, `search_jobs`, `get_job`, `apply_to_job`, `my_*`, `start_assessment`, `submit_assessment`).
- **Edge Functions**: Used for operations requiring `SUPABASE_SERVICE_ROLE_KEY`, external LLM calls, or short-lived Storage URLs (`admin-create-user`, `company-resume-url`, `interview-turn`, `score-ai-interview`, `send-email`, `send-webhooks`).

---

## 2. Acceptance & Hardening Status (Migrations 0001–0036)

- **Scheduled Background Jobs (`0033_background_jobs.sql`)**: Admin configures pg_cron + Supabase Vault worker token from **Admin › Settings › Background jobs**. Runs `send-email` (1m), `send-webhooks` (1m), and expired job closure (1h). Stale emails (>7d) and webhooks (>2d) are marked `dead`.
- **Job Team Policies (`0032_job_team_policies_after_0031.sql`)**: `caller_on_job_team()` restores team-member access after `0031` revoked direct `jobs` table reads.
- **Personal Email Policy (`0036_allow_personal_email_for_companies.sql`)**: Personal email providers (e.g., Gmail) are accepted for company registration, verification submission, and admin approval (`free_email` is retained for admin reviewer context only). Email confirmation, phone verification, Employer Terms (`2026-11-28-v1`), and complete business profile remain enforced.
- **Security Hardening (`0022`, `0029`, `0034`)**: Shared origin-restricted CORS wrapper (`withBrowserAccess`), `company_request_resume()` audit logging before 300s signed URL generation, contact details masked until `shortlisted`, and `candidate_code()` anonymization in admin views.

---

## 3. Authentication & Identity Responses

- `AuthProvider.tsx`: Reads `user_roles.role` (`student | interviewer | company | startup | admin`) and `profiles` (`account_status`, `account_kind`, `full_name`).
- `CompanyProvider.tsx`:
  - `my_organizations()` → `MyOrganization[]` (`org_id`, `name`, `slug`, `logo_path`, `verification_status`, `my_role`, `member_count`).
  - `company_session()` → `{ signed_in, app_role?, account_status?, email_confirmed?, active_memberships?, suspended_memberships?, designation?, signup_org_name? }`.
  - `my_company_onboarding()` → `CompanyOnboarding` (`state`, `org_id?`, `org_name?`, `my_role?`, `verification_status?`, `document_count?`, `pending_invitations`, `account_status`).

---

## 4. Core RPC & Edge Function Inventory

| Integration | Frontend Caller | Backend Source | Key Response / Behavior |
|---|---|---|---|
| `company_dashboard` | `CompanyShell.tsx`, `Dashboard.tsx` | `0035` RPC | Returns `organization`, `my_role`, `jobs`, `interviews`, `upcoming_interviews`, and role-gated `applications`, `candidates`, `views`, `team`, `recent_applications`, `recent_activity` |
| `company_list_jobs` | `company/pages/Jobs.tsx`, `Applicants.tsx` | `0035` RPC | `CompanyJobRow[]` with view/application counts, `days_left`, `can_renew`, `changed_since_approval` |
| `company_upsert_job` / `company_submit_job` / `company_set_job_status` | `JobEditor.tsx`, `Jobs.tsx` | `0015`/`0017`/`0026` RPCs | Lifecycle `draft → pending_review → published → paused → closed / expired` |
| `company_list_applications` | `Applicants.tsx` | `0035` RPC | `ApplicantRow[]` (`candidate_email` masked until contact released) |
| `company_get_application` | `ApplicantDetail.tsx` | `0035` RPC | `ApplicationDetail` JSONB (`application`, `job`, `candidate`, `assessments`, `screening_answers`, `history`, `notes`, `eligibility`, `interviews`) |
| `company_set_application_status` / `company_bulk_set_status` | `ApplicantDetail.tsx`, `Applicants.tsx` | `0018` RPC | Enforces valid transitions & updates `application_status_history` |
| `company-resume-url` | `useRpc.ts` (`openResume`) | Edge Function | Calls `company_request_resume()` as caller, then returns `{ url, expiresInSeconds: 300, reason }` |
| `company_get_profile` | `CompanyProfile.tsx` | `0013` RPC | `Organization & { me: { full_name, email, phone, designation, role }, locations: OrganizationLocation[] }` |
| `company_submit_verification` | `CompanyProfile.tsx`, `Onboarding.tsx` | `0036` RPC | Checks `assert_company_verification_profile_complete()` + email/phone confirmation |
| `company_get_settings` / `company_update_settings` | `Settings.tsx` | `0020` RPC | `OrganizationSettings & { can_edit: boolean }` |
| `org_list_members` / `org_list_invitations` | `Team.tsx`, `JobEditor.tsx` | `0019`/`0035` RPCs | `OrgMember[]`, `Invitation[]` (tokens returned only for `open` invitations) |
| `my_notifications` / `mark_notifications_read` | `CompanyShell.tsx` | `0029` RPCs | `NotificationRow[]` |
| `search_jobs` / `get_job` / `apply_to_job` | `LatestJobs.tsx`, `student/Jobs.tsx`, `JobDetail.tsx` | `0035`/`0029` RPCs | Masks `org_name` (`'Confidential employer'`) and non-public salaries for candidates |
| `my_applications` / `my_interviews` | `Applications.tsx`, `MyInterviews.tsx` | `0029`/`0034` RPCs | Candidate-safe status & schedule rows (no internal notes/ratings) |
| `list_my_assessments` / `start_assessment` / `interview-turn` / `score-ai-interview` | `AssessmentList.tsx`, `OaSession.tsx`, `InterviewSession.tsx` | `0005`/`0007` + Edge Functions | Server-driven stages; demo mode when no LLM key is configured |
| `admin_overview` / `admin_list_organizations` / `admin_list_jobs_for_review` / `admin-create-user` | `src/pages/admin/*` | `0001`/`0017`/`0035` + Edge Function | Enforces `is_admin()` |

---

## 5. Error & Failure Contract

- **Business Rule Errors (`SQLSTATE 'GZ001'`)**: Surfaced directly by `rpcMessage()` in `src/company/useRpc.ts`.
- **Authorization Errors (`SQLSTATE '42501'`)**: Mapped to `'You do not have permission to do that.'`.
- **Network / DNS Errors**: Mapped to `SUPABASE_CONNECTION_MESSAGE` referencing `VITE_SUPABASE_URL` and DNS resolution.

---

## 6. External Configuration Dependencies

1. **SMS Provider in Supabase Auth**: Required for company onboarding phone verification (`my_phone_confirmed()`).
2. **Resend (`RESEND_API_KEY`, `EMAIL_FROM`)**: Required for live transactional email delivery (`send-email` Edge Function).
3. **LLM API Keys (`ANTHROPIC_API_KEY` / `GEMINI_API_KEY`)**: Optional; without them, AI interviews run in clearly labelled demo mode.
