# HIRIZA Main Platform — Recovery Handoff

**Recovery package date:** 29 November 2026  
**Project:** HIRIZA Main Platform  
**Release scope:** Company Side MVP / V1 only  
**Source checkpoint:** `Hiriza_Company_Side_MVP_Corrected_2026-11-28.zip`  
**Latest review checkpoint:** `HIRIZA_Second_Full_Audit_2026-11-28.md`

## 1. Package contents and provenance

This package preserves the corrected Company Side source archive created on 28 November 2026 and adds the subsequent full audit plus this handoff document. The audit was performed after the correction archive and explicitly made no source changes.

The original `Hiriza-final.zip` remains preserved separately in the Library and was not overwritten. No source code changes were made while assembling this recovery package.

Included under `Hiriza/`:
- The 231-file corrected project source archive, including migration `0028_company_mvp_corrections.sql`.
- `HIRIZA_COMPANY_SIDE_CORRECTION_REPORT_2026-11-28.md` — records the 28-Nov corrections and validation limits.
- `HIRIZA_Second_Full_Audit_2026-11-28.md` — the later full audit and its outstanding findings.
- This recovery handoff and a SHA-256 file manifest.

## 2. Active scope boundary

Continue with Company Side V1 / MVP only. Preserve shared authentication, database, candidate application, job and privacy contracts where they are required by Company workflows.

Do not expand this workstream into general Public pages, Student feature development, general Admin features, V2/V3 or billing. Narrow shared surfaces may be changed only where they directly affect Company Side security, privacy or job workflows (for example, anonymized public job responses and the read-only rendering of Company-created job content).

## 3. Implemented in the 28-Nov correction checkpoint

- **P1:** recruiter phone verification flow using Supabase Auth phone-change OTP; server-side organization creation gate for confirmed email, confirmed phone and Employer Terms acceptance; versioned Employer Terms acceptance and `/employer-terms` page.
- **P3:** supporting verification documents optional for MVP; website and business registration number remain required; free-mail accounts may register but cannot submit for verified status; Company Profile verification UI corrected.
- **P5:** additional job fields and validation; five-question cap in client and RPC; database checks for Indian mobile/WhatsApp contact details; three-section Details → Screening Questions → Candidate Preview editor; restricted safe Markdown renderer without arbitrary HTML.
- **P6:** application-deadline closure in the existing job lifecycle function, with status history, audit event and company notification; idempotent and prior to the 45-day expiry path.
- **P7:** browser CORS for `company-resume-url` restricted to the configured HIRIZA application origin.

The Employer Terms page is a draft and requires legal review. Live SMS delivery and complete browser verification were not proven in the correction environment.

## 4. Latest audit findings — NOT FIXED IN THIS PACKAGE

The 28-Nov second audit found the following in the corrected source. These are recorded for the next implementation pass; this recovery packaging did not modify them.

### High priority
1. **HZ-01 — Public employer identity disclosure:** public job search/detail RPCs and UI expose organization name and identifying fields, contrary to the stated anonymous-job requirement. Anonymize public responses and update regression tests; disclose identity only at an explicitly approved stage.
2. **HZ-02 — Direct resume Storage access:** a surviving employer Storage SELECT policy permits eligible direct reads that bypass the intended Edge Function, five-minute signed-link expiry and access logging. Remove the direct company read path and test the signed-link/audit flow.

### Medium priority
3. **HZ-03 — Duplicate-job screening cap:** duplicating legacy jobs can copy more than five screening questions.
4. **HZ-04 — Question/application race:** question replacement and candidate application are not serialized on the same job row; add consistent locking and a concurrency regression test.
5. **HZ-05 — Deadline timezone:** date-only comparisons use `current_date` without an explicit business timezone. Define the deadline rule and test around midnight in the chosen timezone; do not assume the database session timezone.
6. **HZ-06 — Deferred routes visible:** Find Candidates, Talent Pool, Interviews, Messages and Analytics remain visible/registered although deferred from V1. Hide/deactivate out-of-scope access while preserving later-version source.
7. **HZ-07 — Required company fields:** confirm the exact Build Guide v2 fields that are mandatory for MVP, then enforce the agreed set consistently in onboarding, profile validation and the verification RPC. Do not guess at additional data requirements.
8. **HZ-08 — Fraud-filter normalization:** formatting/encoding variations may evade current phone and WhatsApp heuristics. Normalize before scanning and add positive/negative regression cases.

### Low priority
9. **HZ-09 — Orphaned company documents:** remove the uploaded Storage object when metadata-record creation fails; plan cleanup for historical orphans.
10. **HZ-10 — Job editor workflow:** current three-section editor differs from the guide's five-part flow. Split into five stages only if exact guided UX is confirmed as an MVP requirement.

The full evidence and suggested corrections are in `HIRIZA_Second_Full_Audit_2026-11-28.md`.

## 5. Validation status and limitations

The correction report records these passed static checks: TypeScript/TSX syntax transpilation for 144 files with zero syntax diagnostics; JSON configuration/manifests; 28 contiguous migrations (`0001`–`0028`); SQL `$$` delimiter parity; shell syntax for `supabase/tests/run.sh`; and `git diff --check`.

The later audit also confirms ZIP integrity, 28 migrations, `.env.example` without a local `.env`, no `dangerouslySetInnerHTML`/direct `innerHTML`/`eval()`/`new Function()` sinks in source and Edge Functions, and `SET search_path` on scanned `SECURITY DEFINER` functions.

**Not verified:** full TypeScript semantic typecheck, Vitest/full production build, PostgreSQL migration execution and SQL suites, Deno Edge Function runtime, real Supabase Storage behavior, SMS OTP, Resend email delivery, browser CORS against the deployed origin, browser E2E and scheduled `pg_cron` execution. Static checks are not production certification.

## 6. Runtime assumptions

- Node.js: `22.16.0` (`.nvmrc`); package engine requires `>=22.12.0`.
- npm engine requirement: `>=10.0.0`.
- Project scripts include `npm run check` (typecheck + Vitest + build), `npm run test:db`, `npm test`, `npm run typecheck` and `npm run build`.
- Install dependencies from the committed lockfile in a controlled environment before running checks. Do not add `.env` files, service-role keys or database credentials to the archive or Git.

## 7. Recommended continuation order

1. Fix and regression-test HZ-01 and HZ-02 before any production release.
2. Fix HZ-03 and HZ-04; define the HZ-05 deadline timezone rule and test boundary behavior.
3. Resolve HZ-06 and confirm the required-field policy for HZ-07 with the product owner.
4. Improve HZ-08 and HZ-09; handle HZ-10 only if the five-step workflow is required.
5. Run semantic typecheck, unit tests, production build, PostgreSQL migrations/SQL tests, Edge Function checks and staging browser/E2E acceptance.
6. Verify SMS, email, allowed/blocked CORS origins, resume access logging and the lifecycle scheduler in staging before release.

**Release posture:** recovery package is suitable for continued development and staging validation, not production-certified deployment. High-priority privacy findings remain open.
