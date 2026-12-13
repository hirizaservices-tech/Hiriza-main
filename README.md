# Hiriza Main Platform

HIRIZA is a recruitment marketplace with two halves of one platform: a **Candidate Side** for job seekers (profile, assessments, AI interviews, job search, applications) and a **Company Side** for employers (vacancies, applicant pipeline, candidate discovery, interviews, team management, analytics). Both run on one Supabase project, one authentication system and one database.

This repository contains the React + TypeScript single-page application, Supabase SQL migrations, and Supabase Edge Functions.

**Before changing anything that both sides touch, read [INTEGRATION_CONTRACT.md](INTEGRATION_CONTRACT.md).** It records the shared tables, the shared application-status enum, the organization capability matrix and the consent rules, and it is what keeps the two sides from drifting apart. For the consolidated backend reference, see [HIRIZA_BACKEND_TECHNICAL_REFERENCE.md](HIRIZA_BACKEND_TECHNICAL_REFERENCE.md); for frontend architecture and QA, see [HIRIZA_FRONTEND_FINAL_REPORT.md](HIRIZA_FRONTEND_FINAL_REPORT.md); for performance and indexing, see [HIRIZA_PERFORMANCE_REPORT.md](HIRIZA_PERFORMANCE_REPORT.md); for local Company Portal preview access, see [HIRIZA_COMPANY_PREVIEW_ACCESS.md](HIRIZA_COMPANY_PREVIEW_ACCESS.md). Earlier historical reports are in [docs/history](docs/history/README.md).

### How an account becomes an employer

Registration distinguishes a **personal** account from a **work** account. A work account signs in and can create an organization and submit business verification, and nothing else: confirming an email address grants no company privilege. An administrator approves the business at `/admin/companies`, and only then can that team publish a vacancy or search candidates. Organization membership, not the role claim, is what authorizes every company-side read and write.

## Requirements

- Node.js 22.12 or newer
- npm 10 or newer
- A Supabase project for authentication and persistent application data
- Supabase CLI for applying migrations and deploying Edge Functions

## Local setup

1. Copy `.env.example` to `.env.local`.
2. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` to the Supabase project URL and its publishable/anon client key. These are browser-visible values. **Never** put a service-role key, secret key, AI provider key, or database password in a `VITE_` variable.
3. Install dependencies. If the archive you received contains a `node_modules` folder from a different operating system, delete it first, because native bindings are platform specific:

   ```bash
   rm -rf node_modules
   npm ci
   ```
4. Start the development server with `npm run dev`.
5. Run checks with `npm run check` (typecheck, Vitest, then production build).

## Production build

```bash
npm run build
npm run preview
```

The static output is written to `dist/`. Configure the host to publish `dist` and rewrite unknown application routes to `/index.html` for React Router. Do not publish the repository root or `src/` directly.

## Supabase database and Edge Functions

The `supabase/` directory is part of the application. It holds 34 ordered migrations, six Edge Functions with their shared modules, and 27 numbered SQL regression suites. **For the step-by-step set-up in plain English, follow [STAGING_SETUP.md](STAGING_SETUP.md).** Every command there is for Windows Command Prompt (CMD); no Docker, local PostgreSQL or `psql` is needed.

Order of work, always staging first and production only after staging passes:

```cmd
npx supabase login
npx supabase link --project-ref YOUR_PROJECT_REF
npx supabase db push
npx supabase functions deploy admin-create-user
npx supabase functions deploy company-resume-url
npx supabase functions deploy interview-turn
npx supabase functions deploy score-ai-interview
npx supabase functions deploy send-email
npx supabase functions deploy send-webhooks
```

`db push` applies only migrations the project has not run yet. Migrations already applied are never edited; new changes are new numbered files.

The `verify_jwt = false` entries in `supabase/config.toml` are intentional: each function checks the caller itself.

| Function | Called by | How it is protected |
|---|---|---|
| `admin-create-user` | Admin › Accounts | Signed-in active administrator; HIRIZA site origin only |
| `company-resume-url` | Company › Applicants | Signed-in team member with resume access (checked by the database); HIRIZA site origin only |
| `interview-turn`, `score-ai-interview` | Student AI interview | Signed-in student who owns the session; HIRIZA site origin only |
| `send-email`, `send-webhooks` | Scheduled jobs (every minute) | Worker token kept in Supabase Vault, or the `EMAIL_WORKER_SECRET` / `WORKER_SECRET` secret |

**Turn on background jobs once per project.** Sign in to the deployed site as an administrator, open **Admin › Settings › Background jobs** and press **Turn on background jobs**. This records the site address (so the browser-called functions accept calls from it, and email links point to it), creates the worker token in Vault, and schedules three jobs with pg_cron: send emails, deliver webhooks (each every minute, and only when something is waiting), and close expired job posts (hourly). pg_cron and pg_net must be enabled under Database › Extensions; the card says so if they are not.

Optional Function secrets (`npx supabase secrets set NAME=value`):

| Secret | Purpose |
|---|---|
| `RESEND_API_KEY`, `EMAIL_FROM` | Required to actually send email. Until both are set, emails stay queued and are dropped after 7 days. |
| `HIRIZA_APP_URL` | Extra allowed site addresses (comma-separated), for example a preview site. Not needed when the jobs were turned on from the live site. |
| `APP_BASE_URL` | Overrides the address used in email and webhook links. |
| `EMAIL_WORKER_SECRET`, `WORKER_SECRET` | Only for calling the workers by hand; the scheduled jobs use the Vault token. |

`SUPABASE_URL`, `SUPABASE_ANON_KEY` and `SUPABASE_SERVICE_ROLE_KEY` are provided to Edge Functions by Supabase. The service-role key must stay server-side. No AI provider is configured: AI interviews run in clearly labelled demo mode, and demo scores never count toward eligibility.

The frontend host (Netlify) needs `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`, and `VITE_ENABLE_PHONE_OTP=true` only when SMS is set up. Company onboarding always confirms the owner's phone by SMS, so a Supabase Auth SMS provider is required before companies can register. Never paste secret values into source files, ZIP archives, Git, screenshots or chat.

## UI and motion

The frontend uses the light-only **Trust Violet Pro** design system (`#FFFFFF` / `#F8F6FE` / `#F3EEFD` surfaces, `#6D3AD6` Violet, `#0B1230` Ink, `#4FB5A5` Sage Teal for passed states, `#F2A65A` Warm Apricot for skill gaps, and `#B42332` only for errors), with responsive cards, reveal-on-scroll sections, and CSS-based route transitions. `prefers-reduced-motion` is respected; all content remains available when motion is reduced. In local development (`npm run dev`), the Company Portal preview is available at `/dev/company-preview`.

## Tests

- `npm test` runs the frontend and pure-logic Vitest suite (including the Edge Function access rules in `src/lib/edgeAccess.test.ts`).
- `npm run typecheck` and `npm run build` must also pass; `npm run check` runs all three.
- `supabase/tests/` holds 27 SQL regression suites for the migrations, Row Level Security and server functions. They are a developer tool that needs a throwaway local PostgreSQL 16 (`supabase/tests/run.sh`, or `node supabase/tests/run-db-tests.mjs`, which can also use Docker). **They are not part of setting up or deploying HIRIZA**, never connect to a Supabase project, and are run by the developer before a release.
- Live login, storage, Edge Functions, email and SMS are verified on the staging Supabase project with the walkthrough in STAGING_SETUP.md before production.

## Security and product boundaries

Only the Supabase URL and publishable/anon client key belong in the browser. Enforce data access with the included Row Level Security policies and server-side functions. Student identity/contact data is handled separately from interview context; the interview helper redacts contact information before sending profile context to an AI provider. Simulated AI reports are labelled and must not count toward eligibility. Privacy policy and terms pages are placeholders and need legal review before a public launch.
