# HIRIZA Main Platform — Second Full ZIP Audit

**Audit date:** 28 November 2026  
**Archive:** `Hiriza_Company_Side_MVP_Corrected_2026-11-28.zip`  
**Scope:** Company Side MVP/V1, plus shared database/API/security surfaces that directly affect Company Side.  
**Change status:** Audit only. No source files were modified.

## Executive summary

The archive is structurally intact and contains 231 files and 28 ordered migrations. The source includes substantial Company Side implementation. This review found two high-priority privacy/control issues, several medium implementation gaps, and remaining functional-test blockers.

The most important findings are:

1. Public job search and job-detail RPCs expose the employer identity, contrary to the Build Guide requirement that company names remain hidden on job pages.
2. A surviving Storage SELECT policy permits direct employer reads of resume objects, bypassing the intended Edge Function / five-minute signed-link / access-log path. The policy still checks candidate eligibility; this is an audit/expiry-path bypass rather than proof of cross-company authorization bypass.
3. The five-screening-question maximum can be bypassed by duplicating legacy jobs with more than five questions.

## Findings

### HZ-01 — Public job endpoints disclose employer identity
**Severity: High**  
**Areas:** P7 privacy; public endpoint directly affects Company Side hiring confidentiality.

Evidence:
- `supabase/migrations/0017_job_moderation.sql`: `search_jobs()` returns `org_id`, `org_name`, `org_logo_path`, and `org_industry` (around lines 618–680). The function is granted to `anon` and `authenticated` in migration `0009`.
- `supabase/migrations/0028_company_mvp_corrections.sql`: `get_job()` returns the organization name, slug, description, industry, website and logo in its `organization` JSON object (around lines 567–665); execution is explicitly granted to `anon`.
- `src/pages/student/Jobs.tsx` renders `j.org_name`.
- `src/pages/student/JobDetail.tsx` renders `orgInfo.name` and the website.
- Existing SQL tests assert that the job advert includes the employer name (`supabase/tests/09_jobs_applications_tests.sql`, T118/T130). Those assertions encode the conflicting behavior instead of testing anonymity.

Impact: anonymous visitors can identify the employer from the public job RPC responses and page UI, despite the guide specifying that job pages hide company name and contact. Logo, slug and website can also identify the employer even if the visible name is masked.

Recommended correction: make the public search/detail response anonymized by default. Return organization identity only to the company's own authorized members and to a candidate after applying, as specified in Build Guide v2 Part 5. Remove identifying organization fields from public job search output. Update tests to assert the name, slug, logo and website are absent from anonymous job responses.

### HZ-02 — Direct Storage SELECT bypasses the resume access-log and short-link path
**Severity: High**  
**Areas:** P7 candidate privacy / document access.

Evidence:
- `supabase/migrations/0011_discovery_analytics_resumes.sql` creates `resumes_select_employer` on `storage.objects` (around lines 377–388).
- No later migration drops this policy.
- Supabase test stubs grant `SELECT` on `storage.objects` to `authenticated` (`supabase/tests/00_supabase_stubs.sql`, around line 37).
- `src/company/useRpc.ts` and `supabase/functions/company-resume-url/index.ts` implement the intended authorization/logging/signed-link flow.

Impact: an authenticated company member who can determine a candidate's resume object path can use the Storage API directly. The policy still applies `resume_access_reason()`, so this finding does not establish unrestricted resume access. However, the direct read path bypasses `company_request_resume()` logging and the five-minute URL expiry used by the intended function flow.

Recommended correction: drop the employer `SELECT` policy on the resumes bucket and route all company resume access through the Edge Function. Add a regression test proving an authorized company cannot directly `download()` the object through Storage, while the approved Edge Function flow returns a short-lived URL and creates exactly one access log.

### HZ-03 — Duplicate-job function can bypass the five-question cap
**Severity: Medium**  
**Area:** P5 job creation.

Evidence:
- `company_set_screening_questions()` in `0028_company_mvp_corrections.sql` rejects arrays longer than five (around lines 513–533).
- `company_duplicate_job()` copies every screening question from the source job without applying the five-question limit (around lines 470–507).
- The original table constraint in `0009_jobs_applications.sql` permits positions 1–20.

Impact: a legacy job with 6–20 questions can be duplicated into a new draft that still has more than five questions.

Recommended correction: enforce the maximum at the data-model boundary and in the duplicate function. Decide how to handle existing jobs with more than five questions before adding a hard constraint; do not silently delete existing questions or applicant answers.

### HZ-04 — Screening-question edits can race with candidate applications
**Severity: Medium**  
**Area:** P5/P7 data integrity.

Evidence:
- `company_set_screening_questions()` reads the job without `FOR UPDATE`, checks for existing applications, then deletes and recreates question rows (`0028_company_mvp_corrections.sql`, around lines 523–541).
- The latest `apply_to_job()` in `0026_auto_reject_ineligible.sql` also reads the job without a row lock before reading questions and inserting application answers.
- `application_screening_answers.question_id` references `job_screening_questions(id) ON DELETE CASCADE` (`0009_jobs_applications.sql`).

Impact: simultaneous application and question-edit transactions can pass the existence check concurrently. Depending on timing, the apply may fail on a question FK or question deletion may cascade to answers. The existing sequential check is not a concurrency guarantee.

Recommended correction: serialize both operations on the same job row (e.g. consistent `FOR UPDATE` locking in both functions) and add a two-session concurrency regression test.

### HZ-05 — Deadline closure uses database `current_date` without an explicit business timezone
**Severity: Medium / environment-dependent**  
**Area:** P6 job lifecycle.

Evidence:
- `process_job_lifecycle()` compares `application_deadline < current_date` (`0028_company_mvp_corrections.sql`, around lines 675–679).
- `search_jobs()` and `apply_to_job()` also use `current_date` for deadline comparisons.

Impact: if the Supabase database session timezone is UTC while the business deadline is an India-local calendar date, the listing/application boundary can differ from the intended IST date by up to 5 hours 30 minutes.

Recommended correction: explicitly define the business rule for date-only deadlines and use a consistent timezone boundary (likely `Asia/Kolkata` for this India MVP), then test just before and after midnight IST. Confirm the target database timezone before treating this as a live defect.

### HZ-06 — V3/deferred Company routes are visible in the V1 Company navigation
**Severity: Medium / scope-control issue**  
**Areas:** Company MVP navigation and route access.

Evidence:
- `src/company/CompanyShell.tsx` adds Find candidates, Talent pool, Interviews, Messages and Analytics navigation entries.
- `src/App.tsx` registers the corresponding routes.

Impact: users with the relevant capabilities can see/use features that the active project scope has deferred (notably global candidate search, talent pool, advanced analytics and recruiter messaging). This is not evidence of an authorization bypass; it is a release-scope and UX mismatch.

Recommended correction: hide/deactivate deferred navigation and route access for the MVP. Preserve the source for later versions; do not delete these features.

### HZ-07 — Company registration/verification does not enforce all guide-required business fields
**Severity: Medium / requirement gap**  
**Areas:** P2/P3.

Evidence:
- Initial organization creation collects name, website, industry, size, contact email, registration number, tax ID and head-office city/country (`src/company/pages/Onboarding.tsx`).
- Year founded, identifier type and registered office street/state/postal details are available in the profile editor, but are optional.
- `company_submit_verification()` requires a business registration number, website, confirmed email/phone and non-free-mail domain, but does not require the identifier type or full registered office fields (`0028_company_mvp_corrections.sql`, around lines 102–140).

Impact: a company can submit for verification without all fields marked Required in Build Guide v2 Part 5 (industry, company size, year founded, registered address/city/state/postal code, LinkedIn and a typed business identifier).

Recommended correction: confirm which guide fields remain mandatory for MVP, then enforce the chosen set consistently in onboarding, profile validation and the verification RPC. Do not collect extra data that the product owner has not approved.

### HZ-08 — Fraud filtering can be evaded by formatting variations
**Severity: Medium / heuristic moderation limitation**  
**Area:** P5 fraud controls.

Evidence:
- The Indian mobile regex accepts digits separated by whitespace, dot and hyphen only (`0028_company_mvp_corrections.sql`, around lines 244–249).
- WhatsApp URL detection matches a fixed list of literal patterns.

Impact: formatting such as `+91 (98765) 43210`, inserted punctuation, whitespace/Unicode obfuscation or alternate URL encodings may evade the current regex. These controls are useful heuristics but are not comprehensive fraud prevention.

Recommended correction: normalize text before scanning, detect phone candidates after removing common formatting characters, broaden URL normalization, and keep moderator review as a second control. Add positive and negative regression cases to prevent excessive false positives.

### HZ-09 — Failed company-document record creation leaves an orphaned Storage object
**Severity: Low**  
**Area:** P3 document upload.

Evidence:
- `src/company/pages/Onboarding.tsx` uploads to `org-documents` and then calls `company_add_document()`.
- If the RPC fails, the UI displays an error but does not remove the uploaded object.

Impact: repeated retries can leave unreferenced private files in Storage.

Recommended correction: remove the uploaded object when the metadata-record RPC fails, and add an orphan cleanup process for any historical files.

### HZ-10 — Job editor is a 3-section tab flow, not the full guide's 5-part workflow
**Severity: Low / UX specification mismatch**  
**Area:** P5 job creation.

Evidence:
- `src/company/pages/JobEditor.tsx` defines Details, Screening questions and Candidate preview as its three sections.
- Build Guide v2 Part 17 describes Basics, Details, Pay and benefits, Screening questions and Preview.

Impact: the current editor groups several distinct job-form stages into one Details section. Core fields exist, but the guided user journey differs from the specification.

Recommended correction: split the Details form into the agreed five logical steps only if the product owner requires an exact step-by-step UX. Preserve autosave, validation and preview logic.

## Positive checks

- ZIP integrity passed; archive has 231 files and 28 contiguous migrations.
- No local `.env` files were found; `.env.example` is present.
- No `dangerouslySetInnerHTML`, direct `innerHTML` assignment, `eval()` or `new Function()` sinks were found in `src` and Edge Functions.
- Static scan found 269 `SECURITY DEFINER` function declarations; all scanned definitions included `SET search_path`.
- Organization table column grants in migration `0022` restrict public reads of contact email, contact phone, registration number, tax ID and verification notes; the specific public issue is employer identity in job endpoints, not unrestricted access to those sensitive columns.
- The current company verification function and test fixtures enforce the 28-Nov policy that free-email accounts may register but cannot submit for or receive verified status. An older row in `PHASE_REGISTER.md` still records the previous 22-Nov decision and should be marked superseded for clarity.
- `SafeMarkdown` renders a restricted Markdown subset as React elements/text; no raw HTML injection sink was found.

## Verification limitations

- `npm run typecheck` could not complete because `@types/node` and `vite/client` are unavailable in the extracted environment.
- PostgreSQL and Docker are unavailable, so the 28 migrations and SQL test suites were not executed.
- Deno/Edge Function runtime and real Supabase Storage behavior were not tested.
- No Playwright dependency/browser E2E suite is included; package scripts provide Vitest and SQL tests, not a browser acceptance suite.
- SMS OTP, Resend delivery and scheduled `pg_cron` execution require staging verification.

This is a static source/security review, not a live penetration test or production certification.

## Recommended correction order

1. HZ-01 public job employer-identity disclosure.
2. HZ-02 direct resume Storage access policy bypassing the short-link/audit path.
3. HZ-03 five-question cap duplication bypass.
4. HZ-04 screening-question/application concurrency race.
5. HZ-05 define and test deadline timezone.
6. HZ-06 hide deferred V3 routes in the MVP.
7. HZ-07 enforce the agreed required company fields.
8. HZ-08 strengthen fraud-text normalization and tests.
9. HZ-09 clean up orphaned company documents.
10. HZ-10 adjust the job editor workflow if exact guide conformance is required.
