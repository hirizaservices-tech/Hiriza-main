# HIRIZA Company Side — Phase Register

> **Current-status note (30 November 2026):** This register's phase matrix and status rows are a historical snapshot from 22 November 2026 and should not be treated as the current release gate. The latest source corrections, migration/test inventory and verification limitations are recorded in [HIRIZA_BACKEND_ACCEPTANCE_2026-11-30.md](HIRIZA_BACKEND_ACCEPTANCE_2026-11-30.md); earlier reports are in [docs/history](docs/history/README.md).

Statuses: **Not started** · **In progress** · **Testing pending** · **Completed** · **Blocked**

"Completed" here means implemented *and* its executable tests pass in this
environment (PostgreSQL 16 + `tsc`). Live Supabase, email delivery and the Vite
build cannot be exercised in this environment; those stay listed under
"Remaining issues" until verified on staging.

---

## Phase 0 — Baseline audit and test preparation · **Completed**

**Baseline (2026-11-22):** 11 migrations apply cleanly; 10 SQL test files pass
(`./supabase/tests/run.sh`); `npm run typecheck` clean. Backup:
`hiriza-before-phase1-20261122-1210.tgz` (source, no `node_modules`).

**Environment limits:** the archive's `node_modules` is Windows-only, so
`vitest` and `vite build` cannot run here. Unit-test logic is executed through a
Node harness instead. No outbound network, so no live email or Supabase calls.

**Duplication found:** none material. `src/lib/validation.ts` (candidate) and
`src/lib/companyValidation.ts` (company) are separate by design.
`supabase/functions/` is canonical; the older generated copies in
`supabase/dashboard-deploy/` were removed on 30 November 2026.

### Existing-versus-required matrix

| Phase | Requirement | Existing | Gap |
|---|---|---|---|
| P1 | Company registration | Work-account signup, starts `pending` | — |
| P1 | Recruiter registration details | Full name only | Designation and phone not collected; organization name collected then re-asked in onboarding |
| P1 | Login / logout | Shared login, role routing | — |
| P1 | Email verification | Relies on Supabase "Confirm email" project setting | Not enforced or checked server-side; not in `config.toml` |
| P1 | Session management | Supabase client session | No re-check of membership on org switch; no idle handling |
| P1 | Role enforcement | RLS + capability matrix, tested (T80–T101) | — |
| P1 | Owner / recruiter foundations | Six org roles | — |
| P2 | Legal and brand name | `legal_name`, `name` | — |
| P2 | Recruiter name and designation | `profiles.full_name`, `organization_members.job_title` | No function for a member to edit their own designation |
| P2 | Website, LinkedIn | Yes | — |
| P2 | Industry, size, year founded | Yes | — |
| P2 | Registered address | Locations (city/region/country only) | No street address / postal code / registered-office flag |
| P2 | Business identification | Registration number, tax id | No identifier *type* |
| P2 | Logo upload | Private bucket, path check | — |
| P2 | About section | `description`, `tagline` | — |
| P2 | Persistence and isolation | Tested | Registered address untested (doesn't exist) |
| P3 | Official business email validation | Advisory warning only | No server rule |
| P3 | Domain and website matching | None | Missing |
| P3 | Business identification | Fields exist | — |
| P3 | Document submission, protected storage | Private bucket, tested | — |
| P3 | Verification status | `unverified/pending/verified/rejected` | — |
| P3 | Approval / rejection with reason | Admin RPC, reason required | — |
| P3 | Re-submission | Allowed from `rejected` | No history of earlier submissions |
| P3 | Notifications | In-app, trigger driven | No email |
| P3 | Audit history | `audit_logs` | No per-organization verification history view |
| P3 | Drafts allowed, publishing blocked | Tested (T113) | — |
| P4 | Dashboard figures | `company_dashboard()` from real rows | "Interested candidates" and "interview takers" not defined as figures |
| P5 | Basic info, employment type, work mode, location, openings, experience, salary, skills, description, benefits, deadline, screening, preview, drafts | Yes | — |
| P5 | Category | Career track only | No job category |
| P5 | Education requirements | None | Missing |
| P5 | Working conditions | None | Missing |
| P5 | Fraud detection | None | Missing |
| P6 | Submit for admin approval, pending, approve/reject, reason | **None** — verified companies publish directly | Missing; changes the job lifecycle |
| P6 | My Jobs, edit, duplicate, pause/resume, close | Yes | Resume = republish; must pass moderation rules once added |
| P6 | 45-day expiry, day-35 reminder | None | Missing; needs a scheduler |
| P6 | Job status history | Audit log only | No dedicated history table |
| P7 | Applicants per job, consent, permitted profile, shortlist, restricted contact, status visibility, cross-company isolation | Yes, tested | — |
| P7 | Candidate eligibility checks | Apply-time checks (resume, open, deadline, knockout) | No job-level eligibility (experience/education) shown to the company |
| P7 | Interview requests through HIRIZA | Company schedules directly | No request/accept step for the candidate |
| P8 | Owner management, invitations, revoke, expiry, acceptance verification, removal, permissions, isolation | Yes, tested | — |
| P8 | Invitation emails | None (copy link) | Missing |
| P8 | Resend | None | Missing |
| P9 | Account info, password | Yes | — |
| P9 | Preferences, privacy controls, notification preferences, account requests | None | Missing |
| P10 | All transactional emails, retry handling | None | Missing; no provider chosen |
| P11 | Release testing | — | Not started |

### Status register (2026-11-22, end of implementation)

| Phase | Status | Evidence |
|---|---|---|
| P0 Audit | Completed | matrix above, baseline backup |
| P1 Authentication | Completed | `11_company_auth_tests.sql` T200–T207, `check-auth` harness |
| P2 Profile | Completed | `12_company_profile_tests.sql` T210–T215 |
| P3 Verification | Completed | `13_company_verification_tests.sql` T220–T226 |
| P4 Dashboard | Completed | `14_dashboard_job_fields_tests.sql` T230–T236 |
| P5 Job creation | Completed | `14_…` T230–T236 |
| P6 Lifecycle & moderation | Completed | `15_job_lifecycle_tests.sql` T240–T249, `09_…` T113/T115 revised |
| P7 Applicants | Completed | `16_applicant_workflow_tests.sql` T250–T256 |
| P8 Team management | Completed | `17_team_tests.sql` T260–T268, `permissions.test.ts` |
| P9 Settings | Completed | `18_settings_tests.sql` T270–T275 |
| P10 Notifications & email | **Testing pending** | `19_email_tests.sql` T280–T285, `emailRender.test.ts`; live Resend delivery not exercised |
| P11 Final release | **Testing pending** | `20_release_e2e_tests.sql` E1–E11 and full regression pass; staging acceptance not run |

The Company Side MVP is **not yet marked ready for release**: the exit criterion
for P11 includes staging deployment acceptance, which needs a real Supabase
project, a Resend domain and a browser build. See "Release checklist" at the end.

### Decisions taken (2026-11-22)

| Question | Decision |
|---|---|
| Email providers for student and company accounts | Any valid provider, including Gmail, is allowed for registration and login; personal-provider signals are informational for admin review only |
| What goes through moderation | Every new vacancy, and material edits to a live one |
| Expiry | 45 days from approval, day-35 reminder, renewable |
| Email | Transactional outbox in the database, sent through Resend by an Edge Function |
| Contact details (P7, decided during implementation) | Released at the **shortlist** stage of a verified organization, withheld again after rejection or withdrawal. Before that, companies reach candidates through Hiriza messages and interview requests. *Previously released on application.* |
| Company admins (P8, decided during implementation) | Only the owner can invite, promote to, demote, suspend or remove a company admin |

---

## Per-phase records

### P1 — Authentication · Completed
- **Requirements:** registration, recruiter details, login/logout, email verification, session management, role enforcement.
- **Existing:** shared login, work-account signup, RLS capability matrix.
- **Modifications:** designation and work phone collected at signup; organization name carried into onboarding; confirmed email required server-side before creating an organization or accepting an invitation; invitation acceptance compares against the *confirmed* auth email (closed a hole); `company_session()` re-read on window focus so a removed/suspended member leaves the workspace promptly.
- **Files:** `0012_company_auth.sql`; `AuthPage.tsx`, `companyValidation.ts(+test)`, `CompanyProvider.tsx`, `Onboarding.tsx`, `domain.ts`.
- **DB:** `profiles.designation`, `profiles.signup_org_name`; `handle_new_user` reads the new metadata; `my_email_confirmed()`, `my_confirmed_email()` (internal), `company_session()`.
- **Tests:** T200–T207 pass; `check-auth` harness passes.
- **Remaining:** "Confirm email" must be enabled in the Supabase project (Auth → Providers → Email); not verifiable here.

### P2 — Company profile · Completed
- **Modifications:** business identifier type; registered office address with postal-code check; generic allow-list update (unknown keys refused, constraint errors turned into field messages); audit entry when verified details actually change; members edit their own name/designation/phone.
- **Files:** `0013_company_profile.sql`; `CompanyProfile.tsx`.
- **DB:** `organizations.business_id_type`, `registered_*`; `company_update_organization` (rewritten, same signature), `org_update_my_details`, `company_get_profile`.
- **Tests:** T210–T215, E2.

### P3 — Verification · Completed
- **Modifications:** free-mail and domain/website signals for the reviewer; submission history with attempt numbers and decisions; withdraw; confirmed email required to submit; drafts allowed but submission for review blocked until verified.
- **Files:** `0014_company_verification.sql`; `CompanyProfile.tsx`, `AdminCompanies.tsx` (review dialog uses `admin_get_organization_review`).
- **DB:** `free_email_domains`, `verification_submissions`; `company_submit_verification`, `company_withdraw_verification`, `company_verification_history`, `admin_get_organization_review`, `admin_organization_flags`.
- **Tests:** T220–T226, E1–E4.

### P4 — Dashboard · Completed
- **Modifications:** counts for every job status; candidate figures (interested, shortlisted, interview takers, interviewed, saved); capability-scoped so analysts get figures without names and interviewers only their own interviews.
- **Files:** `0015_dashboard_job_fields.sql`; `Dashboard.tsx`, `CompanyShell.tsx`.
- **Tests:** T230–T236; role harness.

### P5 — Job creation · Completed
- **Modifications:** category, education level/details, working hours, shift, travel, working conditions; fraud screen (blocks fees/deposits and OTP/PIN requests; warns on messaging apps, contact details in text, shorteners, guaranteed earnings, ID documents, implausible pay); server-side normalisation and friendly errors; hiring manager must be an active member.
- **Files:** `0015_…`; `JobEditor.tsx`, `domain.ts`.
- **Tests:** T230–T236, E3.

### P6 — Moderation and lifecycle · Completed
- **Modifications:** submit → `pending_review` → approve (live 45 days) / reject with note → resubmit; material edits to a live vacancy go back to review; pause/resume, close (final), renew (last 10 days or expired); duplicate; status history; hourly expiry and day-35 reminder (`process_job_lifecycle`, pg_cron when present); search/apply/RLS honour expiry; admin moderation page.
- **Files:** `0016_job_status_values.sql`, `0017_job_moderation.sql`; `Jobs.tsx`, `JobEditor.tsx`, `kit.tsx`, `AdminJobs.tsx` (new), `App.tsx`, `nav.ts`, `Dashboard.tsx`.
- **DB:** `jobs` review/expiry columns, `job_status_history`, `job_content_hash`, `job_is_live`; `company_submit_job`, `company_withdraw_job`, `company_renew_job`, `company_job_history`, `admin_list_jobs_for_review`, `admin_get_job_for_review`, `admin_review_job`; `search_jobs`/`get_job`/`apply_to_job` copied verbatim with only the live condition changed.
- **Tests:** T240–T249; T113/T115 in `09_…` updated for moderation; E5, E10.
- **Remaining:** if `pg_cron` is not enabled, schedule `select public.process_job_lifecycle();` hourly (search and apply already refuse expired vacancies without it).

### P7 — Applicants · Completed
- **Modifications:** advisory eligibility per application (experience, education, skills, location, track, screening, deadline); restricted contact (see decisions); interview requests the candidate accepts, declines or asks to reschedule inside Hiriza, reset when the time moves.
- **Files:** `0018_applicant_workflow.sql`; `ApplicantDetail.tsx`, `Interviews.tsx`, `Candidates.tsx`, `MyInterviews.tsx` (Student Side — shared dependency: the candidate's answer), `domain.ts`.
- **DB:** `company_interviews.candidate_response*`; `candidate_contact_released`, `application_eligibility`, `degree_level`, `candidate_respond_interview`; `company_list_applications`, `company_get_application`, `company_get_candidate` re-created with the contact rule; `my_interviews`, `company_list_interviews` gained columns.
- **Tests:** T250–T256; T125/T126 updated; E6–E8.

### P8 — Team management · Completed
- **Modifications:** resend (new link, 14 more days, every 10 minutes, at most 5 times); expired invitations no longer block a new one; invitation states; owner-only management of company admins; removal clears upcoming interview panels and hiring-manager links; leave organization; in-app notice for invitees with an account; invitation email (P10).
- **Files:** `0019_team_management.sql`; `Team.tsx`, `permissions.ts(+test)`, `Settings.tsx`.
- **Tests:** T260–T268; `canManageRole` unit tests; E9.

### P9 — Settings · Completed
- **Modifications:** account information; sessions (sign out everywhere); organization preferences (time zone, salary and interview defaults); privacy controls applied to the candidate vacancy page; personal notification preferences (security/account always on); account requests handled by Hiriza admins. Billing excluded.
- **Files:** `0020_company_settings.sql`; `Settings.tsx`, `JobEditor.tsx`, `interviewDialogs.tsx`, `CompanyProfile.tsx` (export), `AdminCompanies.tsx` (requests panel).
- **DB:** `organization_settings`, `notification_preferences`, `account_requests`; `company_get_settings`, `company_update_settings`, `my_notification_preferences`, `set_my_notification_preference`, `company_create/cancel/list_account_requests`, `admin_list/update_account_request(s)`, `my_account_overview`; `push_notification` honours preferences; `get_job` honours privacy and returns the P5 fields.
- **Tests:** T270–T275.
- **Note:** the account-request panel sits on the existing admin Companies page. It is the one admin addition outside verification/moderation; without it nobody could act on the requests.

### P10 — Notifications and emails · Testing pending
- **Modifications:** transactional outbox written in the same transaction as each event; welcome, verification submitted/decided, job submitted/approved/rejected/expiring/expired/closed, team invitations (with link, on every resend), account-request replies, security alerts (role/membership/ownership, password and email change on work accounts); dedupe; claim with `SKIP LOCKED`; retry with backoff, dead letters, stale-lock reclaim; admin summary and requeue; `send-email` Edge Function for Resend.
- **Files:** `0021_email_outbox.sql`; `supabase/functions/send-email/index.ts`, `supabase/functions/_shared/email.ts`, `config.toml`, `src/lib/emailRender.test.ts`, `docs/EMAIL_DELIVERY.md`, `.env.example`.
- **Tests:** T280–T285 (SQL), 7 rendering/retry unit tests, Edge Function type-checked against stubs.
- **Remaining:** live sending through Resend, the cron schedule and the Deno runtime are unverified here. The `Idempotency-Key` header is sent per Resend's documentation; confirm it on staging.

### P11 — Final testing and release · Testing pending
- **Done here:** `20_release_e2e_tests.sql` (E1–E11: registration → verification → profile → draft → review → live → application → privacy → shortlist → interview reply → team → lifecycle → emails → isolation); full regression below.
- **Remaining:** staging deployment acceptance (see checklist).

## Security audit (2026-11-23)

Full re-audit from scratch: 19 findings fixed in `0022_security_hardening.sql`, tested by
`21_security_hardening_tests.sql`. The test stub now applies Supabase's default grants, so a
missing REVOKE fails the suite. Details: `docs/SECURITY_AUDIT_2026-11-23.md`.

## Regression evidence (this environment)

| Check | Result |
|---|---|
| `./supabase/tests/run.sh` — 22 migrations, 21 suites, Supabase default grants | ALL PASSED |
| `npm run typecheck` | clean |
| Unit tests via Node harness (`companyValidation`, `permissions`, `emailRender`) | 50 + 17 + 7 passed |
| SSR render of all 49 routes (signed out, admin, student, every org role) | all render |
| Role-boundary harness (`check-roles`) | passed |
| Auth harness (`check-auth`), backend-off harness (`check-app`) | passed |
| `vite build`, `vitest` | not runnable here (Windows-only `node_modules`) |

## Release checklist (staging)

1. Apply migrations 0012–0022 to a staging project (`supabase db push`); confirm no errors.
2. Auth → enable "Confirm email"; set Site URL and redirect URLs.
3. Enable `pg_cron` (or schedule `process_job_lifecycle()` hourly) and set up the `send-email` schedule per `docs/EMAIL_DELIVERY.md`.
4. Set Edge Function secrets; deploy `send-email`; send one invitation and confirm receipt, then break the API key and confirm the row retries and lands in `dead`.
5. `npm ci && npm run test && npm run build` on a Linux/macOS machine.
6. Walk E1–E11 in the browser with two companies and one candidate.
7. Only then mark P10 and P11 Completed.

## Follow-up release (2026-11-28)

Built on the fixed version (`HIRIZA_FIXES_AND_VERIFICATION_REPORT.md`, migrations to 0023).

| Item | Migration / files | Tests |
|---|---|---|
| Double "Apply" now says "You have already applied"; malformed answers get a plain message | `0024_apply_and_outbox_fixes.sql` | B1 (`23_new_features_tests.sql`), two-session race check |
| Email outbox no longer reclaims an exhausted row forever | `0024` | B2 |
| Forgot / reset password | `src/pages/PasswordReset.tsx`, `src/lib/passwordReset.ts`, routes `/forgot-password`, `/reset-password`, link on the login page | `passwordReset.test.ts`, render check |
| Candidates suggest up to 3 interview times; team picks one | `0025_interview_time_suggestions.sql`, `src/lib/interviewSlots.ts`, MyInterviews, Interviews, ApplicantDetail | S1–S3, `interviewSlots.test.ts` |
| Opt-in automatic rejection on a definite experience/education gap | `0026_auto_reject_ineligible.sql`, JobEditor | A1–A3 |
| Slack, Microsoft Teams and signed webhooks (WhatsApp via a provider) | `0027_team_chat_webhooks.sql`, `supabase/functions/send-webhooks`, `_shared/webhook.ts`, Settings → Integrations, `docs/WEBHOOKS.md` | W1–W6, `webhookFormat.test.ts` |
| Staging guide in plain English | `STAGING_SETUP.md` | — |

Billing and plan limits remain out of scope under the project rules.

---

## Company Side corrective implementation batch (2026-11-28)

This section supersedes any older gap/status statements above where they conflict with the latest source. The corrections below were authored in migration `0028_company_mvp_corrections.sql` and the current React source. **They are implementation changes, not proof of runtime operation.** The owner will report hands-on website behavior separately.

| Phase | Correction applied | Source evidence | Verification state |
|---|---|---|---|
| P1 | Company representative phone is required and verified through Supabase Auth OTP before organization creation. Employer Terms acceptance is recorded by a server-side RPC and checked by an organization-insert trigger. | `AuthPage.tsx`, `Onboarding.tsx`, `EmployerTerms.tsx`, `companyValidation.ts`, `0028_company_mvp_corrections.sql`; T201b/T201c additions in `11_company_auth_tests.sql` | Static TypeScript parse passed. SQL regression tests not executed in this environment. SMS delivery and browser flow remain owner/staging verification. |
| P3 | Any valid email provider, including Gmail, is accepted for company registration and verification. Email confirmation, phone verification, Employer Terms, and required business-profile fields remain enforced. Email-domain classification is informational for reviewers only. Supporting documents remain optional for MVP. | `AuthPage.tsx`, `companyValidation.ts`, migration `0036_allow_personal_email_for_companies.sql`, `13_company_verification_tests.sql` | Source and frontend tests updated; apply and verify migration on staging before production. |
| P5 | Added state, area and additional job locations; maximum experience; hiring rounds; working days; joining urgency; five-question maximum; database-level blocks for personal mobile numbers and WhatsApp links; guided 3-part editor. Added a restricted Markdown editor for description/responsibilities/requirements/benefits. Raw HTML tags are stripped server-side and Markdown is rendered as React elements/text without `dangerouslySetInnerHTML`. | `JobEditor.tsx`, `MarkdownEditor.tsx`, `SafeMarkdown.tsx`, `JobDetail.tsx`, `companyValidation.ts`, `domain.ts`, `0028_company_mvp_corrections.sql`; T234/T235 updates in `14_dashboard_job_fields_tests.sql` | Static TypeScript parse passed. Database regression tests not executed; browser/editor/preview behavior remains pending. |
| P6 | Existing hourly `process_job_lifecycle()` now closes published/paused jobs after their application deadline, records system status history, sends the company `job_closed` notification and writes an organization audit event. Deadline closure precedes 45-day expiry. | `0028_company_mvp_corrections.sql`, added T248b in `15_job_lifecycle_tests.sql` | Static SQL structure inspected only. PostgreSQL/pg_cron execution remains pending. |
| P7 | Resume Edge Function no longer sends wildcard CORS. It only grants browser CORS access to the configured HIRIZA application origin and rejects other browser origins. Authenticated non-browser callers continue through normal bearer-token and RPC authorization. | `supabase/functions/company-resume-url/index.ts` | TypeScript syntax parse passed. Deno runtime and live browser-origin behavior remain pending. |

### Still outstanding after this corrective batch

- P2: reconcile and enforce the complete Company registration/profile field policy from Build Guide v2 (including registered office details and identifier metadata) without duplicating the existing profile editor.
- P5: complete the job form's remaining policy-level validation and run editor/preview tests. The current Markdown editor deliberately supports a small safe subset; arbitrary HTML/rich embedded content is not supported.
- P3: run the company verification SQL suite and verify Gmail company registration, verification submission, and admin approval on staging.
- P6: verify the hourly scheduler is actually configured in the target Supabase project; this correction reuses the existing `process_job_lifecycle()` schedule and does not itself install or configure `pg_cron`.
- P7: validate the exact `HIRIZA_APP_URL` origin against the deployed frontend and test allowed/blocked CORS requests.
- P10/P11: full TypeScript semantic check, dependency install, Vite build, Vitest, all SQL regression suites, Edge Function runtime and Company Side end-to-end tests remain unverified.

### Validation performed for the correction batch

- All 30 ordered SQL migrations are present and numbered contiguously (`0001`–`0030`).
- TypeScript/TSX syntax-only transpilation passed for all source files (no syntax diagnostics). This is not a semantic typecheck.
- `bash -n supabase/tests/run.sh` passed.
- `git diff --check` passed.
- `npm ci` did not complete because dependency installation timed out. Consequently `tsc -p`, Vitest and the production build could not be run; the project typecheck currently reports missing `@types/node` and `vite/client` definitions.
- PostgreSQL/Docker are unavailable in this environment, so migration application and SQL tests were not executed.
- No live Supabase, SMS, email, Deno or browser E2E verification was performed.

No API keys, database connection values or environment files were changed as part of this corrective batch. The original uploaded archive remains untouched.

### Final UI consistency correction (2026-11-28)

- Fixed `src/company/pages/CompanyProfile.tsx`: the Company Profile verification panel previously still required at least one supporting document before enabling submission, contradicting the MVP rule and migration `0028`. Submission now requires only the company website and business registration number. Attached documents are shown as optional supporting evidence.
- Updated the onboarding upload comment to describe organization-scoped storage/RPC ownership enforcement, not an MVP document requirement.
- Updated `STAGING_SETUP.md` migration count to 30.
- Re-ran syntax-only transpilation for 144 TypeScript/TSX source files (zero syntax diagnostics), JSON parsing, migration ordering/delimiter checks, shell syntax and `git diff --check`.
- Full semantic typecheck, build, Vitest, PostgreSQL/SQL execution, Deno, SMS/email and browser E2E remain unverified for the reasons in `HIRIZA_COMPANY_SIDE_CORRECTION_REPORT_2026-11-28.md`.


## Company Side privacy and staging hardening (2026-11-29)

This batch continues from the 28-Nov corrected archive and the subsequent full audit. It stays within Company Side V1; public/candidate code is touched only where needed to keep company identity private on company-created job and hiring surfaces.

| Audit finding / control | Implementation in this checkpoint | Verification status |
|---|---|---|
| HZ-01 — Employer identity disclosure (High) | `0029_company_privacy_concurrency_hardening.sql` masks identity on public `search_jobs` and all candidate `get_job` responses; revokes direct REST access to `jobs.org_id` and all anonymous organization identity columns; removes the public verified-organization and office-location RLS policies; keeps member/admin organization reads inside the Company workspace; and routes recipient notifications through the redacting RPC. The candidate's own application and interview views disclose the employer only after the application exists, following Build Guide v2 Part 5. Company members retain their workspace profile/location access. Regression coverage includes T117/T118/T130/T145/T165 and suite 24 REST/RPC/notification checks. | Implemented in source. SQL suite and browser/API staging verification not run here. |
| HZ-02 — Direct resume Storage read (High) | Migration `0029` removes `resumes_select_employer`. `openResume()` now requires `company-resume-url`; the Edge Function validates the user, invokes `company_request_resume()` as the caller, logs access, then creates a 300-second signed URL. `STAGING_SETUP.md` adds explicit allowed/blocked-origin and direct-read acceptance checks. | Implemented in source. SQL policy test added in suite 24; live Storage/RPC/CORS/expiry verification requires staging. |
| HZ-03 — Duplicate of legacy jobs with more than five questions (Medium) | Duplicate RPC rejects legacy over-limit vacancies; database trigger enforces the five-question ceiling and serializes question inserts on the parent job row. | Source and regression test added; SQL execution pending. |
| HZ-04 — Apply/edit race (Medium) | `apply_to_job()` and `company_set_screening_questions()` lock the same job row before reading/writing the application-question contract. Trigger path uses the same parent-row lock. | Source-level lock assertions added in suite 24; two-session PostgreSQL race test pending. |
| HZ-05 — Deadline timezone mismatch (Medium) | Search, apply and lifecycle use the `Asia/Kolkata` business date. Public and Company deadline displays use a date-only formatter that avoids browser-local date shifting. | Source changes and UTC boundary assertions added; SQL/browser execution pending. |
| HZ-06 — Deferred Company navigation exposure (Medium) | Company routes and navigation for candidate search, talent pool, interviews, messaging and analytics remain excluded from the V1 shell. Source modules are retained for later versions. | Static route/navigation review; direct browser route smoke test pending. |
| HZ-07 — Required company verification fields (Medium) | `0030_company_verification_profile_requirements.sql` requires industry, size, founded year, website, LinkedIn, registered office address/city/state/postal code, supported identifier type and registration number at both company submission and admin approval. Existing profile editor is reused; profile drafts can still be saved incomplete, and supporting documents stay optional. | Client schema/UI gate and SQL regression suite 25 added. Database execution and browser/staging verification pending. |
| HZ-08 — Fraud-filter formatting bypass (Medium) | Fraud scan normalizes punctuation between digits and common percent-encoded WhatsApp URL separators before checking. Negative cases protect common version/year strings. | Source changes and regression cases added; SQL execution pending. |
| HZ-09 — Orphaned company document object (Low) | Failed document metadata registration triggers best-effort Storage deletion; cleanup errors are surfaced. Upload and RPC network exceptions now leave the UI loading state safely. | Source changes complete; Storage failure-path simulation pending. |
| RPC resilience | Query and action helpers now catch network rejections, keep loading state consistent, and prevent stale query results from overwriting newer requests. | Source change; full unit and browser tests pending. |

### Deliberately still open

- **HZ-10 / P5:** the editor remains the existing three-section Details → Screening Questions → Candidate Preview flow. Rebuild it as five steps only if exact workflow parity is approved; the existing content and save behavior are not to be disrupted casually.
- **P10/P11:** live email delivery, Deno function deployment/runtime, Supabase migrations, `pg_cron` configuration, browser E2E and production-build verification remain pending.

### Migration and test artifacts

- New migrations: `0029_company_privacy_concurrency_hardening.sql` and `0030_company_verification_profile_requirements.sql`.
- New SQL regression files: `24_company_privacy_concurrency_tests.sql` and `25_company_verification_profile_requirements.sql`.
- Staging instructions updated for migrations `0029`–`0030`, employer privacy, resume-access, and verification-profile acceptance gates.
- Newest local environment check: Node v22.16.0 and npm 10.9.2 are present, but `npm run typecheck` and `npm run build` stop because `@types/node` and `vite/client` are missing; `npm test` stops because the Vitest CLI is missing. No `psql` or Docker executable is available, so PostgreSQL migrations and SQL suites could not run.
- Do not mark P10/P11 complete until `npm ci`, `npm run check`, all database suites, Edge Function runtime checks and the staging acceptance matrix pass.


### Company verification field enforcement (2026-11-29)

- Added migration `0030_company_verification_profile_requirements.sql`. A company can continue to save an incomplete profile and prepare drafts, but cannot submit for verified status until the Build Guide v2 required business fields are present. The administrative approval RPC enforces the same rule, including for older pending requests.
- Reused the existing Company Profile fields and separate business-registration-number form. The required identifier types are CIN, LLPIN, GSTIN, Udyam or Other (for Shop Act / another approved business identifier). PAN remains optional; proof-document upload remains optional for MVP.
- Added `companyVerificationProfileSchema`, UI readiness feedback, and regression cases for missing LinkedIn, unsupported PAN-as-primary-ID, invalid postal code and future founding year.
- Updated SQL verification fixtures to use complete company profiles and added `25_company_verification_profile_requirements.sql` for server-side rejection/acceptance and optional-document assertions.
- Local database execution and actual Supabase staging acceptance remain pending; static validation does not prove that PostgreSQL applies the migration.


### Local continuation status (2026-11-29)

- The recovery source now contains 30 contiguous migrations (`0001`–`0030`) and numbered SQL regression suites `01`–`25` (plus the `00` Supabase test stubs).
- The newest source-level changes include public-job anonymity across RPC and direct REST table/column paths, audited Edge Function-only company resume retrieval, the five-question database cap and duplicate protection, parent-row locking for application/question-edit concurrency, India-local date-only deadlines, required Company verification profile fields, fraud-string normalization, document-upload orphan cleanup. Deferred Company V2/V3 links/routes remain excluded from the Company V1 shell.
- Disclosure is deliberately stage-based: public job search/detail never reveals employer identity; the candidate's own application/interview views may show the employer after applying, consistent with Build Guide v2 Part 5.
- Validation attempted in this container: `npm run typecheck` failed before source checking because type definitions `node` and `vite/client` are absent; `npm test` could not start because `vitest` executable is absent; `npm run build` stopped at the same TypeScript configuration failure. `psql` and Docker are unavailable, so no migration or database regression suite was executed. TypeScript syntax transpilation and static SQL structure checks are reported separately in `HIRIZA_DEVELOPMENT_AND_STAGING_REPORT_2026-11-29.md`.
- Staging Supabase has not been accessed or changed. Apply migrations `0029` and `0030` only to the separate staging project after restoring full dependencies, taking a database backup/snapshot, and reviewing the SQL.
