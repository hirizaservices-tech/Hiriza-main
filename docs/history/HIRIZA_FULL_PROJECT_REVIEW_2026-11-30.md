# HIRIZA Main Platform — Full Source Review and Corrections

**Review date:** 30 November 2026  
**Input:** latest uploaded `Hiriza-final.zip`  
**Scope:** complete source tree supplied in the archive; Candidate, Company, Admin, shared frontend, Supabase migrations, SQL regression tests, Edge Function sources, configuration and release packaging.  
**Release status:** corrected source package prepared; full runtime and staging acceptance remain pending.

## 1. Archive integrity and source selection

The input ZIP was structurally valid but contained two project trees:

- `Hiriza/` — 239 source/project files, no installed dependencies or local `.env`.
- `Hiriza-final/Hiriza/` — a duplicate project tree with `node_modules`, `.git`, `dist`, Supabase CLI local state, TypeScript build metadata and a local `.env`.

The duplicate source trees were identical except for migration `0029_company_privacy_concurrency_hardening.sql`. The nested copy had the expanded `my_interviews()` return contract; the outer copy had a 13-column definition. The corrected release uses one canonical project tree and the expanded 18-column definition required by migration 0025.

The output excludes `.env`, `.git`, `node_modules`, `dist`, `supabase/.temp`, `supabase/.branches`, coverage/test artifacts and `*.tsbuildinfo`. `.env.example` is retained. No backup files or backup directories were created.

**Credential handling:** the uploaded duplicate tree contained a local `.env`. Its values were not inspected or copied into the output. If that archive was distributed outside your private workspace and contained privileged credentials, rotate those credentials.

## 2. Corrections applied

### TypeScript and frontend
- `src/company/pages/ApplicantDetail.tsx`: imported the existing `formatDateTime` helper from `components/kit`.
- `src/company/useRpc.ts`: wrapped the Supabase RPC thenable with `Promise.resolve()` before chaining `.then()` / `.catch()`, preserving stale-request handling and error state.
- `src/pages/student/JobDetail.tsx`: narrowed the nullable `application_deadline` before comparing it with the business date.
- `src/App.test.tsx`: removed deferred Company V2/V3 paths from the list of registered protected routes and added explicit not-found assertions for `/company/candidates`, `/company/talent-pool`, `/company/interviews`, `/company/messages` and `/company/analytics`. This aligns route tests with the actual V1 route table rather than registering unfinished routes just to satisfy a test.

### Database migrations and regression tests
- `0029_company_privacy_concurrency_hardening.sql`: restored the full 18-column `my_interviews()` result contract introduced in migration 0025. This resolves PostgreSQL's `cannot change return type of existing function` failure caused by attempting to replace an existing 18-column function with a 13-column return table.
- `24_company_privacy_concurrency_tests.sql`: added a regression assertion that `my_interviews()` retains all 18 OUT columns and the five candidate-response fields.
- `0030_company_verification_profile_requirements.sql`: added `llpin` to the required identifier allow-list. The prior migration schema and Company Profile UI already supported LLPIN, and the migration comment said LLPIN was supported, but the verification RPC rejected it.
- `25_company_verification_profile_requirements.sql`: added a positive verification path using LLPIN to prevent the UI/database allow-lists drifting again.

### SQL test safety
- `run-db-tests.mjs`: native PostgreSQL mode now explicitly connects to `127.0.0.1`, sets loopback host/address for the child process, and prints the disposable database target. It cannot use a remote `PGHOST` to drop/recreate a remote `hiriza_test`.
- `run.sh`: validates loopback host/address, rejects remote PostgreSQL targets, clears service overrides and connects explicitly to `127.0.0.1`.
- The runner still recreates only the dedicated local database `hiriza_test`. Never store user data in that database.

### Supabase configuration and documentation
- `supabase/config.toml.example`: added the missing `company-resume-url` function configuration so the example matches the actual six-function configuration.
- `README.md`: corrected the outdated statement that only three Edge Functions were deployed and documented that native SQL tests are loopback-only.
- `STAGING_SETUP.md`: corrected the Company verification checklist to say supporting documents are optional for MVP and corrected the description of function CORS behavior.

## 3. Static verification performed

| Check | Result |
|---|---|
| Original ZIP integrity | Passed |
| Canonical source tree | One project tree in output |
| Secret-like credential pattern scan of canonical source | No matches |
| `.env` files in canonical source | None |
| Excluded generated/local directories | None in canonical source |
| TypeScript semantic check (`npm run typecheck`) | Passed after corrections |
| Migration sequence | 30 contiguous migrations (`0001`–`0030`) |
| Numbered SQL regression suites | 25 suites (`01`–`25`) plus `00_supabase_stubs.sql` |
| SQL `$$` delimiter parity | Passed |
| SQL runner JavaScript syntax | Passed (`node --check`) |
| Bash runner syntax | Passed (`bash -n`) |
| `package.json`, lockfile, tsconfig JSON | Parsed successfully |
| Supabase TOML configuration | Parsed successfully |
| Actual/example Supabase function sections | Match (six functions) |
| package.json vs lockfile root dependency declarations | Match |
| SECURITY DEFINER functions with explicit `search_path` | 303 checked; none missing |
| TODO/FIXME/XXX scan of source/config/migrations | No matches |

## 4. Runtime checks not certified in this environment

- Vitest and Vite production build could not be rerun here because the uploaded nested `node_modules` contained Windows-native Rolldown bindings and no Linux binding. The package deliberately excludes `node_modules`; run `npm ci` on Windows to install the correct platform binaries.
- PostgreSQL migrations and the SQL regression suite were not executed in this review environment. The user's prior Windows run stopped at migration 0029; the migration return-shape defect is corrected and a regression assertion was added, but the full suite must be rerun on the user's local PostgreSQL 16.16.
- Deno Edge Function type/runtime checks were not run; Deno is not available in this environment.
- No live Supabase staging migrations, Auth OTP, Storage, RLS, Edge Function deployment, Resend delivery, CORS-origin test or browser E2E acceptance was performed.
- Static checks do not prove runtime correctness or production readiness.

## 5. Required verification on Windows

From the extracted `Hiriza-final\Hiriza` project directory:

```powershell
npm ci
npm run check
```

Then run the SQL regression suite against the local PostgreSQL 16 instance only. Set `PGHOST=127.0.0.1`, `PGHOSTADDR=127.0.0.1`, `PGPORT=5432`, `PGUSER=postgres`, and `PGPASSWORD` for the current PowerShell process, then run:

```powershell
npm run test:db -- --local
```

The runner drops and recreates only the local `hiriza_test` database. Do not point it at Supabase staging or production.

After all local checks pass, review migrations 0001–0030 and deploy them to the separate Supabase staging project using the approved Supabase CLI migration workflow. Then verify Edge Functions, Auth, Storage, RLS, email workers, scheduled jobs and browser workflows in staging. Production remains out of scope.

## 6. Release assessment

The archive's structural, static and TypeScript checks are corrected. The previous migration 0029 failure has a source-level fix and regression coverage. The release is **not yet staging-accepted or production-certified** until Windows Vitest/build, the full local PostgreSQL migration/test run, and hosted Supabase staging acceptance pass.
