# HIRIZA Company Side — Delivery Report

## 1. What was built

A complete, multi-tenant recruitment platform for employers, integrated into the
existing HIRIZA project. Same Supabase project, same authentication, same
database, same design system.

| Area | Delivered |
|---|---|
| **Registration** | Personal (job seeker) vs work (employer) account split at signup. Work accounts start `pending`. |
| **Business verification** | Organization details, document upload, submit for review, administrator approval screen. Approval is what grants company privileges. |
| **Company dashboard** | Live recruitment metrics, pipeline counts, upcoming interviews, latest applications, hiring funnel, activity. |
| **Company profile** | Branding and logo, description, industry, size, links, locations, verification state. |
| **Job management** | Create, edit, duplicate, publish, pause, close. Screening questions with knockout logic. Candidate-view preview tab. |
| **Applicant management** | Filterable list and a drag-free pipeline board, bulk shortlist/reject, full application view with resume, screening answers, assessment results, history and team notes, 1–5 internal rating. |
| **Candidate discovery** | Consent-respecting search with skill, track, location, graduation-year and score filters. |
| **Talent pool** | Named shortlists, saved candidates, stale-consent flagging. |
| **Interview management** | Schedule, reschedule, cancel, assign interviewers, mark completed/no-show, structured evaluations with per-skill scores. |
| **Messaging** | Employer ↔ candidate threads on both sides, unread counts, read receipts. |
| **Notifications** | Written only by database triggers on real events. |
| **Team management** | Invitations tied to an email address, six roles, role changes, suspend, remove, ownership transfer. |
| **Analytics** | Funnel with conversion rates, per-day chart, per-vacancy performance table, median time to hire. |
| **Settings** | Account, security, password change, organization audit log. |
| **Candidate Side integration** | Job discovery, job detail and apply, my applications with live status, my interviews, messages, discoverability panel with resume-access transparency. |
| **Improved auth UI** | Redesigned login and signup with the account-kind choice and an explanatory panel. |

## 2. Files

### New migrations (versioned, backward compatible)

| File | Contents |
|---|---|
| `0008_organizations.sql` | Organizations, membership, six roles, invitations, verification workflow, registration split, capability matrix, RLS, private buckets. |
| `0009_jobs_applications.sql` | Jobs with lifecycle, screening questions, job views, applications, status history, notes, the shared transition table, candidate discovery and apply, employer pipeline functions. |
| `0010_interviews_pool_messaging.sql` | Interviews, assignments, evaluations, talent pools, conversations, messages, notifications and their triggers, the consent gate. |
| `0011_discovery_analytics_resumes.sql` | Candidate search, candidate profile, audited resume access, analytics, organization audit log, administrator views. |

Nothing in migrations 0001–0007 was dropped or redefined, with one exception:
`admin_set_setting()` is re-created with its existing body plus a single new
key (`discovery_min_ai_score`). Every earlier key keeps exactly the validation
it had.

### New source

```
src/types/domain.ts              The shared integration contract, in types
src/lib/permissions.ts           Capability matrix mirrored from SQL
src/lib/companyValidation.ts     Client-side validation for every company form
src/company/                     CompanyProvider, guards, data layer, shell
src/company/components/kit.tsx   Shared UI: cards, tables, dialogs, charts, icons
src/company/pages/               14 company pages
src/pages/student/Jobs.tsx        Candidate job discovery
src/pages/student/JobDetail.tsx   Job advert and apply form
src/pages/student/Applications.tsx
src/pages/student/MyInterviews.tsx
src/pages/student/Messages.tsx
src/pages/admin/AdminCompanies.tsx  Business verification review
supabase/functions/company-resume-url/  Optional hardened resume access
```

### New tests

```
supabase/tests/08_organization_tests.sql        Registration, membership, roles, verification, isolation
supabase/tests/09_jobs_applications_tests.sql   Jobs, applications, cross-side sync
supabase/tests/10_interviews_discovery_tests.sql Interviews, consent, resumes, messaging, analytics
src/lib/permissions.test.ts                     Capability matrix
src/lib/companyValidation.test.ts               Every form rule + transition table
src/AuthPage.test.tsx                           Rewritten for the registration split
src/App.test.tsx                                Extended with all new routes
```

### New documentation

```
INTEGRATION_CONTRACT.md   The agreement between the two sides. Read this first.
.env.example              Every variable, what it does, and what must never go in it.
COMPANY_SIDE_DELIVERY.md  This file.
```

## 3. Test results

### Database: executed against real PostgreSQL 16 — all passing

```
ALL RLS TESTS PASSED                              (01, pre-existing)
ALL ADMIN ACCOUNT TESTS PASSED                    (02, pre-existing)
ALL ASSESSMENT TESTS PASSED                       (03, pre-existing)
ALL PRIVACY AND API KEY TESTS PASSED              (04, pre-existing)
ALL ONLINE ASSESSMENT V2 TESTS PASSED             (05, pre-existing)
ALL AI INTERVIEW V2 TESTS PASSED                  (06, pre-existing)
ALL VOICE AND CAMERA TESTS PASSED                 (07, pre-existing)
ALL ORGANIZATION TESTS PASSED                     (08, new)
ALL JOBS AND APPLICATION TESTS PASSED             (09, new)
ALL INTERVIEW, DISCOVERY AND ANALYTICS TESTS PASSED (10, new)
```

Run it yourself: `PGUSER=postgres ./supabase/tests/run.sh`

The seven pre-existing suites passing is the proof that the Candidate Side is
unchanged.

### What the new suites actually prove

**Registration and privilege**
* A personal signup is still an active student; a work signup is a pending company account.
* A role cannot be requested through signup metadata, even an explicit `"role": "admin"`.
* Creating an organization does not activate the account.
* A company cannot verify itself, by function or by direct table write.
* Only an administrator can approve a business; approval activates that team only.
* An administrator still cannot read a work account's profile row (the privacy property migration 0004 introduced).

**Permission boundaries**
* The full capability matrix, asserted role by role and capability by capability.
* A recruiter cannot invite, re-role or remove anybody.
* An analyst cannot reach applicant records, candidate search, messages or the audit log.
* An interviewer cannot reach the pipeline, analytics, resumes, or a colleague's evaluation.
* A hiring manager cannot write vacancies or search candidates.
* Nobody can change their own role or remove themselves; an organization is never left without an owner.

**Tenant isolation**
* A rival organization cannot read or write another's drafts, screening questions, interviews, shortlists, conversations, messages, invitations, roster, verification documents or audit log — checked by direct table read *and* through every write function, with ids staged out of band the way an attacker would have them.

**Cross-side synchronisation**
* A published vacancy appears in candidate discovery; a paused one disappears, while the people already in its pipeline keep access to the advert.
* An application appears in the employer's dashboard with the details they are entitled to.
* A stage change appears on the candidate's dashboard, with the employer's message, and notifies them.
* A hire closes the loop and shows up in the funnel.
* A candidate cannot move their own application, only withdraw it; once withdrawn the employer cannot move it either.
* The pipeline cannot skip a stage, and terminal states are final.

**Consent and privacy**
* Nobody is discoverable without consent, and consent alone is not enough either.
* An unverified organization can never search candidates or read a candidate profile.
* Withdrawing consent removes the candidate from search immediately, while applications already made are unaffected.
* Resume access is refused without grounds, granted with them, and recorded every time.
* The candidate can see exactly who opened their resume; another candidate cannot.

### TypeScript: `npm run typecheck` — clean

### Unit test logic: 62 tests, 276 assertions, all passing

`src/lib/permissions.test.ts` (14 tests, 177 assertions) and
`src/lib/companyValidation.test.ts` (48 tests, 99 assertions) were executed
through Node (see the limitation below) and all pass.

### Rendering: 48 routes × 6 organization roles — no crashes

Every route server-rendered with a stubbed backend, for all six organization
roles, plus unverified and student sessions. 38 further checks confirmed the
interface honours the role boundaries:

* The sidebar shows each role exactly the sections its capabilities allow.
* Page-level guards refuse the analyst the applicant list, candidate search and the team page; refuse the interviewer the pipeline, the job editor and analytics; refuse the hiring manager the job editor and candidate search; refuse the recruiter the team page.
* An unverified organization is warned on the dashboard, blocked from candidate search, and told why publishing is unavailable.
* With no backend, no company route renders any workspace content.

Every assertion in the rewritten `AuthPage.test.tsx` and the extended
`App.test.tsx` was verified against real rendered output.

## 4. Known limitation of this session

**`npm test` and `npm run build` could not be executed here, and you must run
them yourself.**

The `node_modules` folder in the archive was installed on Windows: it contains
only `binding-win32-x64-msvc` and `lightningcss-win32-x64-msvc` native
bindings. Vite 8 and Vitest both need the matching Linux binding, and package
installs were disabled in this environment, so neither the bundler nor the
Vitest runner could start.

What this means:

* The **database** work is fully verified — it ran against a real PostgreSQL 16 server.
* **TypeScript** is fully verified — `tsc` is pure JavaScript and ran normally.
* **Unit test logic** is verified, but through a small Node harness rather than Vitest. The test files are ordinary Vitest files and should run unchanged.
* **Rendering** is verified through `react-dom/server`, which is how `App.test.tsx` works anyway.
* **The bundler step is not verified.** Nothing suggests it will fail — every file typechecks and the only non-standard import is `import.meta.env`, which Vite handles natively — but it was not observed.

Please run, on a machine with a matching `node_modules`:

```bash
rm -rf node_modules          # the committed one is Windows-only
npm ci
npm run check                # typecheck + vitest + vite build
```

## 5. Outstanding dependencies and decisions for you

1. **Invitation emails are not sent.** `org_invite_member()` creates the
   invitation and the team page gives you a copy-able link, which is a complete
   and secure flow. Wiring it to an email provider is a small Edge Function and
   was not in scope.

2. **`discovery_min_ai_score` defaults to 0**, meaning any real assessment
   result qualifies a consenting candidate for discovery. Set a real threshold
   before a pilot, from the administrator settings page.

3. **Resume access path.** The default lets the browser mint the signed URL
   after `company_request_resume()` has authorized and logged the access. If you
   would rather the `resumes` bucket were unreachable with the anon key, deploy
   `company-resume-url`, set `VITE_USE_RESUME_FUNCTION=true`, and drop the
   `resumes_select_employer` storage policy. Both paths authorize and log
   identically.

4. **Organization deletion is deliberately not a button.** It would affect every
   candidate who has applied, so the settings page explains that the Hiriza team
   handles it. Add a hard-delete function only if you decide you want one.

5. **`.env.local` is included in this archive** because it is your working dev
   configuration and it is gitignored. It contains your project URL and anon key
   (public client credentials, not secrets). Do not publish the archive itself.

6. **Interviewer and startup dashboards** are untouched and still the planned
   placeholders. The company-side `interviewer` *organization role* is a
   different thing: it is fully built, and lets an employer's own staff run
   interviews and write evaluations.

## 6. Deploying

```bash
# 1. Apply the new migrations
supabase db push          # or run 0008–0011 in order in the SQL editor

# 2. Deploy the optional Edge Function, if you want the hardened resume path
supabase functions deploy company-resume-url

# 3. Build
npm ci && npm run check && npm run build
```

Then, as an administrator, open `/admin/companies` to review the first business
that registers. Until you approve one, no employer can publish a vacancy or see
a candidate — which is the whole point.
