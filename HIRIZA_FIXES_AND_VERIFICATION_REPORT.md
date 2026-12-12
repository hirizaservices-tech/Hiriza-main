# HIRIZA — Fixes and Verification Report

**Date:** 25 November 2026
**Scope:** Bug fixing and stabilisation of the existing HIRIZA project (React/Vite client, Supabase PostgreSQL 16 migrations, RLS, RPCs, triggers, Deno Edge Functions). No redesign, no architecture change.
**Reference:** `BACKEND_AUDIT_REPORT.md` (Errors 1–3) and the task instructions (Issues 1–4, audit areas A–H).

**Verification environment:** Linux x86_64, Node.js 22.23.5, npm 10.9.9, PostgreSQL 16.15 (local server and `psql`), headless Chrome, esbuild 0.28.2. **No network access** (npm registry unreachable), **no Docker daemon**, **no Deno**, **no Supabase project or credentials**.

---

## 1. Executive Summary

The project is in good condition. The database layer is mature: all 22 migrations applied cleanly and all 21 original SQL suites passed before any change. The issues found are configuration defects, one database race condition, client-side state bugs and test-infrastructure gaps.

| | Count |
|---|---|
| Issues identified | 16 |
| Fixed | 12 |
| Environment problems (no code defect; documented, nothing to change in code) | 1 |
| Remaining, not fixed (recommendations, see §7) | 3 (2 low-severity defects + 1 missing feature) |

**Verification status**
- **PASS:** TypeScript, SQL migrations (23/23), SQL test suites (22/22 files), RLS and grant checks, frontend RPC contract check, a fallback run of all 238 unit tests, an esbuild bundle and a headless-browser smoke test.
- **BLOCKED here:** Vitest itself, `vite build`, and `npm ci`. The cause is the environment (no network, and `node_modules` was installed on Windows), not the application code. See §5 and §7.
- **Not run:** Edge Functions, live email, live AI and Supabase Auth behaviour. These need Deno, a Supabase project and credentials.

---

## 2. Bugs Identified

| # | Issue | Severity | File(s) | Root cause | Affected functionality |
|---|---|---|---|---|---|
| 1 | MediaPipe version mismatch | Medium | `src/lib/faceDetector.ts`, `package.json`, `package-lock.json` | The constant was `1.1.1` and `package.json` allowed `^1.1.1`, so npm installed `1.2.0`. The JavaScript API came from 1.2.0 while the WebAssembly was loaded from the CDN at 1.1.1. | Face-presence checks during interviews could fail silently (the code turns checks off on any error). The unit test failed. |
| 2 | `.env.example` placeholders counted as "configured" | **High** | `src/lib/supabase.ts`, `.env.example` | The check looked for `YOUR-PROJECT` (hyphen), but the file contains `YOUR_PROJECT` (underscore). The key placeholder was never checked. | Copying `.env.example` unchanged showed a live login that could never work, instead of the "backend isn't connected" state. |
| 3 | A malformed `VITE_SUPABASE_URL` crashed the whole app | **High** | `src/lib/supabase.ts` | `createClient()` throws `Invalid supabaseUrl` for a non-http(s) or malformed URL, and it ran at module load. | Blank page at startup, with no message. |
| 4 | A secret/service-role key was accepted as the browser key | Medium (security, defence in depth) | `src/lib/supabase.ts` | There was no guard. A `sb_secret_…` key or a `service_role` JWT pasted into `VITE_SUPABASE_ANON_KEY` would be bundled and would bypass RLS. | Tenant isolation and all RLS, if misconfigured. |
| 5 | The SQL test runner needed bash and `psql` (Windows) | Medium (test infrastructure) | `supabase/tests/run.sh` | It is a bash script. Also, the audit's suggested workarounds do not work: `npx supabase test db` runs pgTAP files against the real Supabase `auth` schema, which conflicts with `00_supabase_stubs.sql`; the audit's `docker run postgres:16 bash -c ./run.sh` starts no server, so `psql` cannot connect. | Running the SQL suite on Windows. |
| 6 | A CRLF checkout breaks `run.sh` | Low | (no `.gitattributes`) | Git on Windows can convert `run.sh` to CRLF, and bash then fails with `$'\r': command not found`. | Running the SQL suite through Git Bash, WSL or Docker. |
| 7 | Platform-specific `node_modules` in the archive | Environment (not a code defect) | `node_modules/` | It was installed on Windows, so only the `win32-x64-msvc` native bindings (rolldown, lightningcss, tailwind oxide) are present. On Linux/macOS Vitest and Vite fail with `Cannot find native binding`. A Windows-made ZIP also drops Unix exec bits, which causes `vitest: Permission denied`. | Vitest and the production build on any other OS. `package-lock.json` already lists the bindings for every platform, so a clean `npm ci` is reproducible and no dependency change is needed. |
| 8 | Duplicate candidate conversations (race) | Medium (data integrity) | `supabase/migrations/0022_security_hardening.sql` (`company_open_conversation`) | It checked for an existing thread and then inserted one, with no lock. `UNIQUE (org_id, candidate_id, application_id)` does not cover `application_id IS NULL`, because NULLs are distinct. **Reproduced:** two concurrent calls created 2 threads. | Discovery and talent-pool messaging: the candidate got two threads and the conversation split. |
| 9 | The company workspace unmounted on every token refresh | Medium | `src/company/CompanyProvider.tsx` | `load` depended on the `session` object. Supabase issues a new one on every token refresh (about hourly), so the provider set `loading=true`, and `CompanyGate` replaced the page with "Loading your workspace…". | Unsaved company-side forms (job editor, profile, settings) were discarded, and the screen flickered. |
| 10 | Stale or late identity in `AuthProvider` | Low–Medium | `src/auth/AuthProvider.tsx` | (a) Concurrent `loadIdentity` calls had no ordering, so a slow response for a previous session could overwrite the current user's role and status. (b) Right after sign-in the session was set before the role loaded, while `loading` was already `false`. | (a) Wrong role or route after quick sign-out/sign-in. (b) A brief, wrong "Your account isn't active yet" screen after login. RLS still protected the data; this was a UI correctness bug. |
| 11 | `?next=` after login was not validated | Low | `src/pages/AuthPage.tsx` | `navigate(params.get('next'))` accepted any value, including `//other.site`, `/\other.site` or `javascript:`. | The post-login redirect. Crafted links could break it or point it at another origin. |
| 12 | `send-email` reported rows as sent when the outbox write-back failed | Low | `supabase/functions/send-email/index.ts` | It ignored errors from `email_mark_sent` / `email_mark_failed`. Also, when `fetch` threw, the timeout timer was never cleared. | Monitoring: the worker returned 200 with an inflated `sent` count while rows stayed in `sending`. |
| 13 | Out-of-date developer docs | Low (docs) | `README.md` | It said "four Edge Functions, eleven migrations", the deploy steps left out `send-email` and `company-resume-url`, and there was no Windows SQL test command. | Developer setup. |
| 14 | No password-recovery flow | Missing feature (not fixed) | `src/pages/AuthPage.tsx` | `resetPasswordForEmail` is not used anywhere. `ChangePasswordPanel` only works for a signed-in user. | Users who forget their password cannot recover their account themselves. |
| 15 | A concurrent double "Apply" shows a generic error | Low (not fixed) | `0017_job_moderation.sql` (`apply_to_job`) | Check-then-insert. The `UNIQUE (job_id, candidate_id)` constraint protects the data, but the second call gets `23505` instead of the friendly "already applied" message. | A message only. No data issue. |
| 16 | The outbox reclaim ignores `max_attempts` | Low (not fixed) | `0021_email_outbox.sql` (`email_claim_batch`) | Stale `sending` rows are reclaimed every 10 minutes regardless of attempts. A worker that crashes on one specific row would retry it forever. | Email worker robustness. A rare failure mode. |

---

## 3. Fixes Implemented

| File | Change | Why / how it resolves the problem |
|---|---|---|
| `src/lib/faceDetector.ts` | `MEDIAPIPE_VERSION = '1.2.0'`, with a comment on why it must match. | I checked the installed package (`node_modules/@mediapipe/tasks-vision/package.json` is 1.2.0, and it ships `wasm/`) and the lockfile (1.2.0) before changing anything. The CDN WebAssembly and the bundled JavaScript now come from the same release. The face-detection API and workflow are unchanged (`forVisionTasks(basePath)` exists in 1.2.0). |
| `package.json`, `package-lock.json` (root entry only) | `"@mediapipe/tasks-vision": "^1.1.1"` → `"1.2.0"`. | The resolved version stays the same, so nothing is upgraded. The exact pin means a future install cannot drift away from the CDN constant. `npm ci` passed its package.json/lockfile consistency check (it went on to fetch tarballs). |
| `src/lib/faceDetector.test.ts` | Three drift tests added: the constant equals the exact version in `package.json`, the lockfile root and the lockfile package entry, and the CDN URL is built from the constant. | Regression prevention. Any future mismatch fails a test. |
| `src/lib/supabaseConfig.ts` (new) | A pure `resolveSupabaseConfig(env)`: it trims values; reports missing or empty; detects placeholders (`your_project`, `your-project`, `your_supabase`, `your-supabase`, `<…>`, `...`); applies the same URL rule as supabase-js (`^https?://` and `new URL`); refuses `sb_secret_…` keys and `role: service_role` JWTs. | Fixes #2, #3 and #4. Valid hosted URLs, local `http://127.0.0.1:54321` and custom domains still work. Publishable `sb_publishable_…` keys and anon JWTs are accepted. |
| `src/lib/supabase.ts` | Uses the resolver. `isBackendConfigured`, `phoneOtpEnabled` and `supabase` keep the same exports and meaning. A developer-only console hint appears in dev (not in tests or production builds). | The existing offline/unconfigured UI (`BackendNotConfigured`) now appears whenever the configuration is unusable. |
| `src/auth/AuthProvider.tsx` | A request counter (`useRef`): only the newest `loadIdentity` may write state. A new `identityFor` value: `loading` stays true until the role belongs to the current user. Token refreshes for the same user do not flash. | Fixes #10. The existing "Loading your account…" screen is shown instead of the wrong "not active" screen. |
| `src/company/CompanyProvider.tsx` | `load` is keyed on `session.user.id` instead of the `session` object. | Fixes #9. Membership is still re-read on window focus and on explicit `refresh()`, as before. |
| `src/lib/redirect.ts` (new), `src/pages/AuthPage.tsx` | `safeNextPath()` accepts only a same-site path: one leading `/`, no `//`, no backslash or control characters, at most 2048 characters. Anything else falls back to the role's home page. | Fixes #11. The invitation link the app builds (`/company/join?token=…`) still works (tested). |
| `supabase/migrations/0023_conversation_uniqueness.sql` (new) | (1) `company_open_conversation` is redefined with the same body as 0022, plus `pg_advisory_xact_lock` on (org, candidate) before the find-or-create, and deterministic `order by created_at, id limit 1`. (2) A partial unique index `conversations_one_general_thread (org_id, candidate_id) WHERE application_id IS NULL` is created **only if no duplicates exist**. Otherwise the migration raises a WARNING and leaves the data alone (no merging or deleting). | Fixes #8. The signature, `SECURITY DEFINER`, `search_path` and grants are unchanged (test C2). |
| `supabase/tests/22_conversation_uniqueness_tests.sql` (new) | C1 the index exists; C2 grants are unchanged; C3 a duplicate general thread is refused by the table; C4 application threads coexist with the general thread; C5 reopening returns the same thread as a team member. | SQL regression tests for #8. |
| `supabase/tests/run-db-tests.mjs` (new) and the `test:db` npm script | A cross-platform Node runner with the same steps and order as `run.sh` (recreate `hiriza_test`, stubs, migrations by filename, tests `NN_*.sql` except `00_`), the same `ON_ERROR_STOP`, and a stop at the first failing file. It uses local `psql` if present; otherwise a disposable `postgres:16` container. In Docker mode files go to psql over stdin (no Windows path or CRLF problems), readiness is checked over TCP so initdb's temporary server is ignored, and the container is removed afterwards. | Fixes #5. The SQL test files are unchanged in meaning. `run.sh` is kept. |
| `.gitattributes` (new) | `*.sh`, `*.sql` and `*.mjs` keep LF endings. | Fixes #6. |
| `supabase/functions/send-email/index.ts` | It checks the `error` from `email_mark_sent` / `email_mark_failed` and counts those rows as `unrecorded` (returning HTTP 500 if there are any). The timer is cleared in `finally`. The timeout still covers only the request, not reading the body, as before. | Fixes #12. Delivery, retry, idempotency-key and claiming behaviour are unchanged. |
| `README.md` | Function and migration counts, deploy commands for `send-email` and `company-resume-url`, the `npm run test:db` instructions, and an explicit note that `supabase test db` is not equivalent. | Fixes #13. |

---

## 4. Additional Improvements

**Implemented** (beyond the four reported issues): #4 the secret-key guard, #8 the conversation race, #9 the workspace unmount on token refresh, #10 the AuthProvider race and flash, #11 `?next=` validation, #12 the send-email write-back errors, #6 `.gitattributes`, and #13 the docs. Each is described in §3.

**Recommended, not implemented** (each needs a product decision, new UI, or a change to working backend behaviour that I did not judge to be a clear bug fix):
- A password-recovery flow (#14). It needs a new "Forgot password?" link, a request form and a recovery landing page that calls `supabase.auth.updateUser`. That is a UI addition, which the rules forbid without approval.
- In `apply_to_job`, translate `23505` into the existing `GZ001` "You have already applied" message (#15). Bad casts (`22P02`) on malformed screening answers could be handled the same way.
- In `email_claim_batch`, skip reclaiming rows with `attempts >= max_attempts` and mark them `dead` (#16).
- Restrict CORS from `*` to the app origin on the browser-called functions (already noted in `docs/SECURITY_AUDIT_2026-11-23.md`).
- Do not deploy from `supabase/dashboard-deploy/`. Those are older generated bundles and were not re-verified against the current `supabase/functions/` sources.
- The audit's roadmap items (§3.1–3.5) are feature work and out of scope. Note: `org_update_my_details` (self-service member details) already exists.

---

## 5. Testing Results

| Test | Result | Details |
|---|---|---|
| `npm ci` | **BLOCKED** | `getaddrinfo ENOTFOUND registry.npmjs.org`: no network here. npm got past the package.json/lockfile consistency check and failed while fetching tarballs, so the edited manifest and lockfile are in sync. The lockfile lists rolldown, lightningcss and tailwind-oxide bindings for linux, darwin and win32, so a clean install is reproducible. |
| TypeScript (`tsc -b --noEmit`) | **PASS** | Exit 0, no diagnostics. Same result before and after the changes. |
| Vitest (`npm test`) | **BLOCKED** | `Error: Cannot find native binding … Cannot find module '@rolldown/binding-wasm32-wasi'`. The supplied `node_modules` only contains `@rolldown/binding-win32-x64-msvc` (environment issue #7). |
| Unit tests via a fallback runner (not Vitest) | **PASS** | Every `src/**/*.test.ts(x)` was run under Node 22, using esbuild to transform TypeScript and vitest's own `expect`. Inputs: `describe`/`it`/hooks, `vi.stubEnv`, `vi.resetModules` and `import.meta.env`. **After the fixes: 20 files, 238/238 tests passed.** The same runner on the original code gave **219/220 passed, 1 failed** (`faceDetector.test.ts`, `expected '1.1.1' to be '1.2.0'`). That matches the audit exactly, so the runner is faithful. On the original code the new tests fail as expected: placeholders gave `expected true to be false`, and a malformed URL gave `Invalid supabaseUrl: Must be a valid HTTP or HTTPS URL.` The runner is not shipped in the project; Vitest remains the official runner. |
| Production build (`npm run build`) | **BLOCKED** | `vite build` fails with the same missing native binding. Tailwind/lightningcss native bindings are also missing, so no styled build was possible here. |
| esbuild bundle of `src/main.tsx` (substitute) | **PASS** | The whole module graph resolves and bundles (3.9 MB unminified, CSS stubbed). |
| Headless-browser runtime smoke test (substitute) | **PASS** | The esbuild bundle was loaded in headless Chrome with no backend configured: `/` shows the landing page, `/login` "Log in to Hiriza", `/get-started` "Create your account", `/student`, `/company` and `/admin` "The backend isn't connected yet", and `/nope` the 404 page. No `pageerror`. The only console error was a 404 for the favicon from the bare test server. |
| SQL migrations | **PASS** | PostgreSQL 16.15. **23/23** migrations applied (0001–0023) through `npm run test:db` and through `run.sh`. The original 22 also applied cleanly before any change. 0023 was also applied to a database containing a duplicate: it gave a WARNING with exit 0 and changed no data. It is re-runnable. |
| SQL tests | **PASS** | **22/22 files** printed their `ALL … TESTS PASSED` banner (846 `assert` lines in total). Before the changes: 21/21 files passed. The runner was also checked against a deliberately broken assertion: it exited 1 with `FAILED: test 22_conversation_uniqueness_tests.sql`. |
| RLS / grants | **PASS** | The suites `01_rls`, `04_privacy_keys`, `08`–`20` (tenant isolation, contact gate, consent) and `21_security_hardening` (S1–S14) pass. Static checks on the migrated database: every `public` table has RLS on; no `public` table or view is writable by `anon`; every `SECURITY DEFINER` function pins `search_path`; the anon-executable functions are only read helpers and the public job search. |
| Concurrency (race #8) | **PASS** | Two psql sessions: A opens the conversation in an open transaction and holds it 3 s; B makes the same call 1 s later. Original code: two different ids, **2 general threads**. Fixed code: B waits, then returns A's id, **1 thread**. |
| Frontend ↔ database contract | **PASS** | Static extraction of every `.rpc()`, `useRpcQuery`, `useRpcAction().run` call (108 distinct RPCs, 139 call sites), compared with `pg_proc` in the migrated database. Every function exists, `authenticated` can execute it, and the argument names match. One report was a false positive of the extractor (a comment inside the argument object of `company_schedule_interview`); the call is correct. Every table the client reads or writes directly has matching table or column privileges. |
| Edge Functions | **BLOCKED** (execution) / **PASS** (static) | No Deno runtime, Supabase project, Resend key or LLM keys here, so nothing was executed. All 5 `index.ts` files and 4 `_shared` modules transpile without syntax errors. The shared logic (`email.ts`, `interview.ts`, `accountRules.ts`) is covered by the unit tests above. Code review: every function checks the caller with `getUser()` before any service-role access. `send-email` requires a 24+ character shared secret compared in constant time. Ownership comes from trusted rows, never the request body. Simulated (demo) interviews are stored with `is_demo = true` and labelled in the UI. |
| `test:db` Docker mode | **BLOCKED** | No Docker daemon here. The runner reports `Docker is not available (no running Docker daemon)`. |
| Live email delivery, live AI, Supabase Auth settings | **NOT TESTED** | They need a configured provider and project. I make no claim that live email works. |
| Regression tests (overall) | **PASS** (with the limits above) | All automated suites that could run pass. Of the three UI-affecting fixes (#9, #10, #11), only #11 has a unit test. #9 and #10 are verified by typecheck and code review only: the test environment is `node` with server rendering, where effects do not run. |

---

## 6. Files Changed

**Modified**
- `package.json`: exact MediaPipe pin; new `test:db` script.
- `package-lock.json`: root dependency spec for MediaPipe only (`^1.1.1` → `1.2.0`). Resolved packages are unchanged.
- `src/lib/faceDetector.ts`: version constant 1.2.0 and an explanatory comment.
- `src/lib/faceDetector.test.ts`: version-drift tests (2 → 5 tests).
- `src/lib/supabase.ts`: uses the validated configuration. Exports are unchanged.
- `src/auth/AuthProvider.tsx`: race-safe identity loading and correct `loading`.
- `src/company/CompanyProvider.tsx`: reloads on user change, not on token refresh.
- `src/pages/AuthPage.tsx`: validated `next` path (two lines).
- `supabase/functions/send-email/index.ts`: write-back error accounting and timer cleanup.
- `README.md`: test and deploy instructions, corrected counts.

**Added**
- `src/lib/supabaseConfig.ts`, `src/lib/supabaseConfig.test.ts`: configuration resolver and 9 tests.
- `src/backendConfig.test.tsx`: app-level regression (placeholders → not connected; malformed URL → no crash; valid → client created).
- `src/lib/redirect.ts`, `src/lib/redirect.test.ts`: same-site `next` validation and tests.
- `supabase/migrations/0023_conversation_uniqueness.sql`: race fix and partial unique index.
- `supabase/tests/22_conversation_uniqueness_tests.sql`: SQL regression tests C1–C5.
- `supabase/tests/run-db-tests.mjs`: cross-platform SQL test runner.
- `.gitattributes`: LF for shell, SQL and the runner.
- `HIRIZA_FIXES_AND_VERIFICATION_REPORT.md`: this report.

**Deleted:** none. `node_modules/` was not modified, but it is **not included** in the delivered archive, because it is platform-specific; run `npm ci`.

No TypeScript domain types or `permissions.ts` changes were needed: no column, table, enum or capability was added.

---

## 7. Remaining Issues

**Unresolved defects** (low severity, see §2 #15 and #16; §4): the generic message on a concurrent double apply, and the outbox reclaim ignoring `max_attempts`. **Missing feature:** password recovery (#14).

**Must be run on the project owner's machine (with network):**
1. `rm -rf node_modules` (PowerShell: `Remove-Item -Recurse -Force node_modules`), then `npm ci`.
2. `npm run check` (typecheck, Vitest, build). Expect the same 238 tests in 20 files, and a successful Vite build.
3. `npm run test:db`. With Docker Desktop running this works on Windows without bash or `psql`.
4. A visual check of the styled app (the CSS pipeline could not run here).

**External dependencies and deployment requirements** (unchanged from the audit): apply migration **0023** with `npx supabase db push`; deploy `send-email` (and `company-resume-url` if `VITE_USE_RESUME_FUNCTION=true`); set `RESEND_API_KEY`, `EMAIL_FROM`, `APP_BASE_URL` and `EMAIL_WORKER_SECRET`; schedule the email worker and `process_job_lifecycle()` (pg_cron); configure AI keys for live interviews; turn "Confirm email" on in Supabase Auth.

**Tests that could not be completed here:** Vitest, Vite build and `npm ci` (environment); Edge Function execution and live email/AI/Auth (no Deno or project); Docker-mode runner (no daemon); browser tests of #9 and #10.

---

## 8. Security Verification

- **RLS remains enforced.** No policy was dropped or loosened. All 22 SQL suites pass, including the tenant-isolation, contact-gate and hardening suites. Every `public` table still has RLS on.
- **Tenant isolation is intact.** 0023 changes only the find-or-create ordering. The authorization checks (`require_org_capability`, applied-or-discoverable, application ownership) are unchanged and run before the lock.
- **Authorization is unchanged.** No grant was added. `company_open_conversation` keeps exactly `authenticated` and `service_role` execute (test C2). No RPC was bypassed; client fixes only change *when* the UI reads state.
- **Sensitive information stays protected.** The contact-privacy gate, column privileges and consent logic are untouched. The configuration diagnostics never print the key.
- **No service-role credentials were exposed.** No secrets were added anywhere. The browser now *refuses* to start with a service-role or secret key in `VITE_SUPABASE_ANON_KEY`. `.env.example` is unchanged and still holds only placeholders. No project references or identifiers were modified.
- **Redirect hardening:** the post-login `next` value is limited to same-site paths.

---

## 9. UI Preservation

Confirmed: **no UI redesign.** No page, route, component, style, class name, copy text or navigation entry was added, removed or changed. `src/index.css`, `src/App.tsx`, the components, the pages (except two lines in `AuthPage.tsx`) and the configuration files are byte-identical to the original.

Frontend changes are logic-only:
- `AuthPage.tsx`: the `next` value is validated (two lines).
- `AuthProvider.tsx`: the existing "Loading your account…" state now appears in place of a momentary, incorrect "Your account isn't active yet" while the role loads after sign-in.
- `CompanyProvider.tsx`: the existing "Loading your workspace…" screen no longer interrupts work on each token refresh.
- `supabase.ts`: an unusable configuration now shows the existing "The backend isn't connected yet" state instead of a non-working login or a blank page.

In the headless smoke test every route rendered its existing heading.

---

## 10. Final Assessment

- **Ready for staging testing?** Yes, after running `npm ci && npm run check` on a machine with network access and applying migration 0023.
- **Are all identified code-level errors fixed?** All reported errors (Issues 1–4, audit Errors 1–3) are resolved, and 8 further defects were fixed. Two low-severity defects (#15, #16) and the missing password-recovery feature (#14) remain open, by choice (§4, §7).
- **Are all automated tests passing?** Every suite that could run here passes: TypeScript, 23 migrations, 22 SQL suites, and 238/238 unit tests through a fallback runner. **The official Vitest and Vite build runs are BLOCKED here** by the environment and still need to be confirmed with `npm run check` after a clean install.
- **External configuration still required?** Yes: Supabase project and migration 0023, Edge Function deploys and secrets, Resend domain, cron schedules, AI keys, and the Auth "Confirm email" setting.
- **Remaining risks:** Edge Functions and live integrations were not executed. The client fixes #9 and #10 have no automated browser test. The `dashboard-deploy/` bundles are stale. Staging must cover login/logout, company workspace sessions longer than an hour, messaging from the talent pool, and the email worker.

### Edge-case checks (inputs → expected output)

| Input | Expected |
|---|---|
| `VITE_SUPABASE_URL=https://YOUR_PROJECT.supabase.co`, key from `.env.example` | `isBackendConfigured === false`; `/student` shows "The backend isn't connected yet" |
| `VITE_SUPABASE_URL=not a url`, valid publishable key | not configured (`invalid_url`); app renders, no `Invalid supabaseUrl` crash |
| `VITE_SUPABASE_ANON_KEY=sb_secret_…` or a JWT with `"role":"service_role"` | not configured (`secret_key`); no client created |
| `http://127.0.0.1:54321` and an anon JWT | configured |
| `/login?next=//evil.example` | redirect goes to the role home, not `//evil.example` |
| `/login?next=%2Fcompany%2Fjoin%3Ftoken%3D…` | redirect to `/company/join?token=…` |
| Two simultaneous `company_open_conversation(org, cand, null)` | both return the same uuid; one general thread |
| `npm run test:db -- --docker` with Docker stopped | exits 1: "Docker is not available (no running Docker daemon)…" |
