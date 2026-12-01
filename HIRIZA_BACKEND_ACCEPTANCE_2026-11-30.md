# HIRIZA Main Platform: backend acceptance report

**Date:** 30 November 2026
**Baseline:** the uploaded `Hiriza.zip` (31 migrations, production project `qgfmaaelvasgfhaihhkn`).
**Result:** every backend item found in the audit is implemented and verified. There are **no known pending
backend implementation tasks**. What remains is external configuration (section 6) and the deployment
steps that follow acceptance (section 7).

Scope decisions applied as instructed:
* Anthropic and Gemini are not configured; AI interviews run in labelled demo mode.
* No Resend credentials were invented.
* No placeholder frontend URL is stored anywhere.
* Find Candidates, Talent Pool, Interviews, Messages and Analytics stay deferred.

---

## 1. Features implemented

| Feature | Where |
|---|---|
| **Scheduled background jobs.** An administrator turns them on from **Admin › Settings › Background jobs**, with no SQL. Jobs: send emails every minute, deliver webhooks every minute, expire and close job posts hourly. | `0033_background_jobs.sql`, `src/pages/admin/BackgroundJobsPanel.tsx` |
| **Worker token in Supabase Vault.** Created and rotated from the admin card, and never written into the cron job, the audit log or the browser. | `0033` (`admin_configure_background_jobs`, `worker_token_valid`) |
| **Status card.** Shows extension support, job state, last run per job, email and webhook queue counts, and the oldest waiting email. Lets the administrator turn sending off and replace the token. | `admin_background_jobs_status`, `admin_disable_background_jobs` |
| **Calls only when needed.** The scheduler calls a worker only when something is due, so an idle site makes no function calls. | `hiriza_private.run_worker` |
| **Out-of-date backlog dropped.** Emails older than 7 days and webhooks older than 2 days are moved to `dead` with a reason, never sent late. This also runs while email is not configured. | `0033` (`run_worker`, `email_claim_batch`, `webhook_claim_batch`) |
| **One shared access rule for the browser-called functions.** It applies to admin-create-user, company-resume-url, interview-turn and score-ai-interview. Allowed sites: the site address recorded by the admin, plus `HIRIZA_APP_URL`. | `supabase/functions/_shared/access.ts`, `browserAccess.ts` |
| **One shared worker check for send-email and send-webhooks.** It accepts the Vault token or the existing `EMAIL_WORKER_SECRET` / `WORKER_SECRET`. Email links fall back to the recorded site address when `APP_BASE_URL` is not set. | `access.ts`, both worker functions |
| **Netlify security headers.** nosniff, frame denial, referrer policy, camera-only permissions policy, HSTS and COOP, plus long caching for built assets. | `netlify.toml` |

## 2. Bugs and security issues resolved

| # | Severity | Problem | Fix |
|---|---|---|---|
| 1 | High | Migration 0031 removed client reads of `jobs`. Three team policies (screening answers, job views, job history) still read `jobs` as the caller, so team members got "permission denied". | `0032`: a security-definer helper `caller_on_job_team()`; the three policies are recreated with it |
| 2 | High | Nothing scheduled the email and webhook workers except hand-written SQL in the docs. | Section 1, migration `0033` |
| 3 | High | `VITE_USE_RESUME_FUNCTION` unset or false meant company resume access failed, because 0029 removed the direct Storage path. | The flag was removed; the app always uses the audited `company-resume-url` |
| 4 | Medium | Three browser functions answered `Access-Control-Allow-Origin: *`. `company-resume-url` failed when `HIRIZA_APP_URL` was missing. | Shared origin rule (section 1). Unknown sites get 403. Unhandled errors return a generic 500 without internal details |
| 5 | Medium | A drifted `my_interviews()` (13 columns) or verification check could survive on an existing database. | `0034` re-asserts the reviewed definitions only when they differ. Running it twice is a no-op |
| 6 | Medium | Emails queued while email was off would all be sent at once when it was turned on. | Section 1, out-of-date backlog |
| 7 | Low | `.worker-secrets.tmp` (a local secrets scratch file) was not ignored by Git. | `.gitignore` now covers `.worker-secrets*`, `*.secret(s)` and `*.tmp`. The file is also excluded from the delivered ZIP. It was not opened |
| 8 | Low | `supabase/dashboard-deploy/` held stale copies of three functions with `*` CORS. Deploying them would undo the fixes. | Removed |
| 9 | Low | The README referred to a nonexistent `npm run test:db`. Docs taught manual cron SQL, PowerShell and bash commands, and AI keys. | README, STAGING_SETUP, EMAIL_DELIVERY and WEBHOOKS rewritten (CMD only). Old reports moved to `docs/history/` |
| 10 | Low | The `other` business ID label did not match the onboarding wording. A test block in `companyValidation.test.ts` was duplicated. | Fixed |

## 3. Database and migrations

* `0001`–`0031` are **byte-identical** to the uploaded ZIP. All 31 files were compared. None was edited.
* New migrations:
  * `0032_job_team_policies_after_0031.sql`
  * `0033_background_jobs.sql`
  * `0034_reassert_reviewed_definitions.sql`
* Each new migration is additive, makes no data deletions, and is safe to run twice (re-applied and verified).
* `0033` keeps working when pg_cron or pg_net is missing: it raises a notice, and the admin card says what to enable.
* All new functions are `SECURITY DEFINER` with a fixed `search_path`. The admin RPCs check `is_admin()`. `worker_token_valid` and `hiriza_app_settings` are executable only by the service role. The `hiriza_private` schema is closed to clients.
* **Not yet applied** to staging or production. That is the next step, in the order the user set (section 7).

## 4. Edge Functions

| Function | Auth | Validation and errors | Status |
|---|---|---|---|
| `admin-create-user` | Session plus active admin (trusted table) | Shared account rules; rollback on role failure | Origin rule added; typechecked |
| `company-resume-url` | Session; access decided by `company_request_resume` running as the caller | UUID and reason checks; access logged; 5-minute link | No longer requires `HIRIZA_APP_URL`; typechecked |
| `interview-turn` | Session plus session ownership | Demo mode without AI keys | Origin rule added; typechecked |
| `score-ai-interview` | Session plus ownership | Demo scores labelled and excluded from eligibility | Origin rule added; typechecked |
| `send-email` | Vault token or secret | 503 without Resend; nothing marked sent unless accepted | Shared worker check; typechecked |
| `send-webhooks` | Vault token or secret | URL re-check before sending; signing | Shared worker check; typechecked |

## 5. Test and build results (this environment)

| Check | Result |
|---|---|
| SQL suites 01–27 on PostgreSQL 16 with Supabase stand-ins, via both `run.sh` and `run-db-tests.mjs` | **27/27 pass** |
| Frontend typecheck `tsc -b --noEmit` | **0 errors** |
| Edge Function typecheck, all six functions plus shared modules | **0 errors** |
| Frontend ↔ database contract (113 RPCs called by the app) | **0 problems** |
| Unit tests run under Node: 9 files including the new `edgeAccess.test.ts` | **128 tests pass** |
| Browser-function wrapper at runtime: allowed site, recorded site, preflight, refused site, non-browser call, crash handling | **7/7 pass** |
| Rendering of all 51 routes; app, auth and role-boundary checks | **pass** |
| Migrations 0001–0031 unchanged from the upload | **31/31 identical** |

**Not run here, stated plainly:**
* `vitest` and `vite build`: this Linux sandbox has no network and lacks the native bundler binding. The same test logic was run through Node, and the typecheck passed. Run `npm run check` in CMD on your PC before pushing; it previously passed there.
* No Edge Function was executed in the real Deno runtime.
* No call was made to a Supabase project, Resend or an SMS provider.

## 6. Remaining external configuration (not backend implementation)

1. **Staging Supabase project:** create it, then enable `pg_cron` and `pg_net` there and confirm both on production.
2. **SMS provider in Supabase Auth:** required, because company onboarding confirms the owner's phone by SMS.
3. **Resend:** `RESEND_API_KEY`, `EMAIL_FROM`, and custom SMTP for Auth emails. Until then, emails wait and expire after 7 days.
4. **Supabase Auth settings:**
   * Site URL and Redirect URLs (`/reset-password`, `/**`) using the real Netlify address.
   * "Confirm email" turned on.
5. **Netlify environment variables:**
   * `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` per environment.
   * `VITE_ENABLE_PHONE_OTP` (true only if students sign up by SMS).
6. **First administrator** on staging, using `supabase/bootstrap_admin.example.sql` in the dashboard SQL Editor.
7. **Turn on background jobs** from each live site address. If production is already live, set `HIRIZA_APP_URL` before deploying the functions (STAGING_SETUP Step 10).
8. **AI providers:** deliberately not configured.

## 7. Next steps, in order

1. Staging: `npx supabase db push` (0001–0034), deploy the six functions, then run the STAGING_SETUP walkthrough.
2. Production `qgfmaaelvasgfhaihhkn`: run `db push --dry-run`; it must list only 0032–0034. Then push, deploy the functions and turn on background jobs.
3. GitHub, then Netlify, then verification of the deployed site.

Each step is given as one CMD command at a time, and its output is checked before the next.
