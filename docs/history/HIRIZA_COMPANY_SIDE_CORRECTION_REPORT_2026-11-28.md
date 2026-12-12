# HIRIZA Main Platform — Company Side MVP Corrections

**Correction date:** 28 November 2026  
**Input archive:** `Hiriza-final.zip`  
**Scope:** Company Side MVP (V1) only  
**Approach:** Targeted source corrections; preserve existing architecture and unrelated modules.

## Summary

This update applies the immediate P1, P3 and P5 corrections identified in the 28 November source audit, plus the closely related P6 job-deadline closure and P7 resume-function CORS corrections. It also fixes a Company Profile UI condition that still incorrectly required a supporting business document after the backend policy had made documents optional for MVP.

The original uploaded archive was not modified. No API keys, environment-specific secrets or database connection values were added or changed.

## Corrections applied

### P1 — Company authentication and Employer Terms

- Work-account registration requires a recruiter phone number and explicit Employer Terms acceptance.
- Added the Company-side phone verification flow using Supabase Auth phone-change OTP.
- Organization creation is gated server-side by confirmed work email, confirmed Auth phone and server-recorded Employer Terms acceptance.
- Added a versioned Employer Terms acceptance record and an `/employer-terms` page.
- Free-mail addresses remain eligible to register, but are not eligible for verified-company status.

**Important:** The Employer Terms page is a working draft and requires legal review. SMS delivery and the full browser flow were not verified against a live provider in this environment.

### P3 — Company verification

- Supporting documents are optional for MVP; the organization website and business registration number remain required for verification submission.
- Free-mail company accounts can register and use the account while unverified, but cannot submit for or receive verified-company status.
- Admin approval of a free-mail account as verified is blocked server-side.
- Corrected the Company Profile verification panel so its Submit button no longer depends on a document upload. The panel now tells users that documents are optional and shows any attached supporting documents separately.

### P5 — Job creation and validation

- Added job fields for state, area, additional locations, maximum experience, hiring rounds, working days and joining urgency.
- Added frontend and database validation for experience ranges and additional location structure/count.
- Restricted screening questions to a maximum of five in both client validation and the database RPC.
- Added database-level blocking for Indian mobile numbers and WhatsApp contact links in job advert text.
- Added a guided three-section Details → Screening Questions → Candidate Preview editor flow with save/continue navigation.
- Added a lightweight Markdown editor for the job description and related text fields. It supports bold, italic, headings, lists and quotes; arbitrary HTML is not supported.
- Raw HTML tags are stripped at the database boundary. Candidate job detail and editor previews render the supported Markdown subset as React elements/text without `dangerouslySetInnerHTML`.

### P6 — Job deadline lifecycle

- The existing `process_job_lifecycle()` function now closes published/paused jobs after their application deadline.
- It records the closed timestamp, system status history, organization audit event and company notification.
- Deadline closure is idempotent and takes precedence over the 45-day listing expiry.
- The existing scheduler is reused; this source correction does not configure or verify a live `pg_cron` schedule.

### P7 — Resume access CORS

- Removed wildcard browser CORS access from `company-resume-url`.
- Browser CORS responses are allowed only for the configured HIRIZA application origin.
- Requests from other browser origins are rejected; non-browser requests still require a valid bearer token and the existing caller-authorized RPC.

## Key files changed or added

### Frontend and validation

- `src/pages/AuthPage.tsx`
- `src/pages/EmployerTerms.tsx` (new)
- `src/App.tsx`
- `src/company/pages/Onboarding.tsx`
- `src/company/pages/CompanyProfile.tsx`
- `src/company/pages/JobEditor.tsx`
- `src/company/components/MarkdownEditor.tsx` (new)
- `src/company/components/SafeMarkdown.tsx` (new)
- `src/pages/student/JobDetail.tsx` (shared read-only rendering of Company-created job content)
- `src/lib/companyValidation.ts`
- `src/lib/companyValidation.test.ts`
- `src/types/domain.ts`

### Database and function logic

- `supabase/migrations/0028_company_mvp_corrections.sql` (new)
- `supabase/tests/11_company_auth_tests.sql`
- `supabase/tests/13_company_verification_tests.sql`
- `supabase/tests/14_dashboard_job_fields_tests.sql`
- `supabase/tests/15_job_lifecycle_tests.sql`
- `supabase/functions/company-resume-url/index.ts`

### Project documentation

- `PHASE_REGISTER.md`
- `STAGING_SETUP.md` (migration count updated to 28)
- `HIRIZA_COMPANY_SIDE_CORRECTION_REPORT_2026-11-28.md` (this report)

## Remaining implementation work

- P2: reconcile and enforce the full company registration/profile field policy from Build Guide v2 without duplicating the existing profile editor.
- P5: continue reviewing remaining policy-level job-field requirements against the guide and test the editor/preview workflow. The Markdown implementation is intentionally a limited safe subset, not a full arbitrary-HTML rich-text editor.
- P3: confirm the free-email policy with the project owner if a different manual-review rule is intended.
- P6: confirm the existing lifecycle scheduler is enabled in the target staging project.
- P7: test allowed and blocked browser origins against the actual deployed HIRIZA origin.
- P10/P11: complete actual email, browser, database, Edge Function and end-to-end acceptance testing.

## Validation performed in this environment

| Check | Result |
|---|---|
| TypeScript/TSX syntax transpilation | Passed: 144 source files, zero syntax diagnostics |
| JSON configuration/manifests | Passed |
| Ordered migrations | Passed static check: 28 contiguous migrations, `0001`–`0028` |
| Migration `$$` delimiter parity | Passed static delimiter check (28 delimiters) |
| Test runner shell syntax | Passed: `bash -n supabase/tests/run.sh` |
| Git whitespace check | Passed: `git diff --check` |
| Full TypeScript semantic typecheck | Not completed: missing `@types/node` and `vite/client` after dependency installation timed out |
| Vitest / production build | Not completed: full dependency install did not complete |
| PostgreSQL migration execution / SQL regression suites | Not run: PostgreSQL and Docker are unavailable in this environment |
| Supabase Edge Function runtime / live Auth phone OTP | Not run |
| Live email delivery / browser CORS / Company Side browser E2E | Not run |

Syntax transpilation is not a semantic typecheck. Static SQL delimiter/sequence checks do not prove that a migration applies or that SQL tests pass. The website's real-world working state remains unverified and is intentionally left for the owner to report separately.

## Release notes

- The corrected archive is based on the uploaded `Hiriza-final.zip` and includes the new migration `0028_company_mvp_corrections.sql`.
- The archive excludes `.git`, `node_modules`, build output and machine-local environment files. `.env.example` is retained as a template only.
- No credentials or database connection values were introduced or modified.
- No work was done on unrelated Public, Student, general Admin, V2 or V3 features beyond the narrowly required shared candidate job-detail Markdown renderer and the verification/moderation dependencies described above.
