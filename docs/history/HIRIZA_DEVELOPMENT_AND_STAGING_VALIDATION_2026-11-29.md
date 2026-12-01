# HIRIZA Company Side MVP — Development and Staging Validation Report

**Date:** 29 November 2026  
**Scope:** Company Side MVP / V1 only  
**Baseline:** 28-Nov corrected Company Side archive plus the second full audit  
**Status:** Source hardening implemented locally; staging validation blocked by missing project access and local PostgreSQL/Docker tooling.

## Changes implemented in this development pass

### HZ-01 — Employer identity privacy
- Public job search responses use a neutral employer label and omit organization ID, logo and industry for non-members.
- Public job detail responses hide employer identity before application.
- Employer identity remains available to the company's own members and is disclosed to the candidate after applying, matching Build Guide v2 Part 5.
- Candidate application and interview history retain the company identity after the disclosure stage.
- Candidate notifications use a neutral employer label and redact legacy identity text in the candidate-facing notification RPC.

### HZ-02 — Resume Storage access
- Added migration `0029_company_privacy_concurrency_hardening.sql` to remove the employer direct-read Storage policy.
- Candidate-owned resume access remains separate. Company resume access must use `company-resume-url`, which authorizes and logs access before returning a short-lived URL.

### HZ-03 / HZ-04 — Screening question cap and concurrency
- Enforced the five-question ceiling at the database trigger boundary.
- Legacy jobs with more than five questions are rejected by duplicate-job rather than silently copied.
- Screening-question edits, direct question writes and applications serialize on the parent job row.

### HZ-05 — Deadline timezone
- Search, application and lifecycle deadline comparisons use the `Asia/Kolkata` calendar date for date-only deadlines.
- Added SQL assertions for the IST midnight boundary.

### HZ-07 — Company verification profile requirements
- Added migration `0030_company_verification_profile_requirements.sql`.
- Verification submission and administrator approval require industry, company size, founding year, website, LinkedIn, registered address/city/state/postal code and a typed business identifier.
- Required identifier types follow Build Guide v2: CIN, GSTIN, Udyam or Shop Act. PAN remains optional and is not accepted as the required business identifier.
- Proof-document upload remains optional for MVP.
- Added SQL regression coverage in `25_company_verification_profile_requirements.sql`.

### HZ-09 — Document upload cleanup
- The onboarding upload flow removes the uploaded Storage object if metadata creation fails, preventing a failed RPC from leaving a newly uploaded orphan.

### Documentation and configuration
- Updated staging instructions to include migrations 0029 and 0030 and explicitly separate local test DB setup from remote staging deployment.
- Preserved `.env.example`; no project keys, credentials, connection strings or real environment values were added.

## Static checks performed

| Check | Result |
|---|---|
| ZIP extraction / project structure | Passed |
| Migration numbering | Passed: 30 contiguous migrations (`0001`–`0030`) |
| SQL `$$` delimiter parity | Passed static check |
| SQL test runner shell syntax | Passed: `bash -n supabase/tests/run.sh` |
| Node test-runner syntax | Passed: `node --check supabase/tests/run-db-tests.mjs` |
| JSON manifests | Passed |
| Replacement RPC return signatures | Static comparison passed for `my_applications`, `my_interviews`, `list_conversations`, `my_notifications` |
| Dependency install | Blocked: `npm ci --ignore-scripts --no-audit --no-fund` timed out |
| Vitest | Blocked: `vitest` executable unavailable |
| TypeScript semantic typecheck | Blocked: missing `@types/node` and `vite/client` type definitions |
| Production build | Not run; dependency installation did not complete |
| PostgreSQL migrations and SQL regression suites | Not run: `psql` and Docker are unavailable |
| Supabase Edge Function runtime | Not run: Deno/runtime and staging credentials unavailable |
| Hosted Auth OTP, Storage, CORS and email delivery | Not run: no connected staging project or provider credentials |
| Browser E2E / responsive acceptance | Not run: no browser E2E setup or live staging deployment |

Static checks are not substitutes for executing migrations and tests against PostgreSQL. No remote database was changed during this pass.

## Staging validation still required

1. Create/confirm a disposable staging database and take a restorable backup.
2. Apply migrations 0001–0030 in order.
3. Run all numbered SQL suites, including suites 24 and 25.
4. Deploy `company-resume-url` and verify authorized and unauthorized requests, allowed and blocked browser origins, five-minute URL expiry and exactly one access-log entry.
5. Verify Supabase email confirmation, company phone OTP, Employer Terms acceptance and free-mail verification rejection.
6. Verify Resend delivery, retries, dead-letter behavior and the scheduled outbox worker.
7. Verify `process_job_lifecycle()` is scheduled and closes jobs at the Asia/Kolkata date boundary.
8. Run browser acceptance for company registration, profile completion, verification, job draft/edit/submit, moderation, applicant review, resume access, team invitations and settings.
9. Re-test public job search/detail endpoints as anonymous and authenticated pre-apply candidates; verify employer identity is hidden until application, then visible only to the applicant and authorized company members.
10. Confirm deferred V2/V3 routes remain outside the V1 release acceptance.

## Release assessment

**Not production-ready.** Source hardening is packaged, but migrations 0029–0030 and the full regression suite have not been executed. The next gate is a real staging run with a restorable database and the project's authorized Supabase/Resend configuration.
