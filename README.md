# Hiriza Main Platform

HIRIZA is a career preparation and candidate-evaluation platform for students, interviewers, companies, and startups. This repository contains the React + TypeScript single-page application, Supabase SQL migrations, and Supabase Edge Functions.

## Requirements

- Node.js 22.12 or newer
- npm 10 or newer
- A Supabase project for authentication and persistent application data
- Supabase CLI for applying migrations and deploying Edge Functions

## Local setup

1. Copy `.env.example` to `.env.local`.
2. Set `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY` to the Supabase project URL and its publishable/anon client key. These are browser-visible values. **Never** put a service-role key, secret key, AI provider key, or database password in a `VITE_` variable.
3. Install the locked dependencies with `npm install`. This source archive intentionally does not include `node_modules` or a generated lockfile; commit the generated `package-lock.json` after reviewing it so future installs can use `npm ci` reproducibly.
4. Start the development server with `npm run dev`.
5. Run checks with `npm run check` (typecheck, Vitest, then production build).

## Production build

```bash
npm run build
npm run preview
```

The static output is written to `dist/`. Configure the host to publish `dist` and rewrite unknown application routes to `/index.html` for React Router. Do not publish the repository root or `src/` directly.

## Supabase database and Edge Functions

The `supabase/` directory is part of the application, not optional sample code. It contains the shared validation/interview modules, three Edge Functions, seven ordered database migrations, and SQL tests. The source modules under `supabase/functions/` are canonical; `supabase/dashboard-deploy/` contains older generated Dashboard-editor bundles retained as a manual fallback.

1. Install or run the Supabase CLI, then copy `supabase/config.toml.example` to `supabase/config.toml` if the latter does not exist.
2. Authenticate and link the project:

   ```bash
   npx supabase login
   npx supabase link --project-ref YOUR_PROJECT_REF
   ```

3. Review the migrations, then apply them in their numbered order:

   ```bash
   npx supabase db push
   ```

4. Deploy the Edge Functions from their source directories:

   ```bash
   npx supabase functions deploy admin-create-user
   npx supabase functions deploy interview-turn
   npx supabase functions deploy score-ai-interview
   ```

   The `verify_jwt = false` entries in `supabase/config.toml` are intentional: each function validates the caller's session and role itself. Do not remove the in-function authentication and authorization checks.

5. In Supabase project secrets, verify the platform-provided `SUPABASE_URL`, `SUPABASE_ANON_KEY`, and `SUPABASE_SERVICE_ROLE_KEY` are available to Edge Functions. The service-role key must remain server-side. AI interview calls can run in labelled demo mode without provider credentials; to enable live AI, configure `ANTHROPIC_API_KEY` and/or `GEMINI_API_KEY` as Supabase Function secrets. `AI_MODEL` and `GEMINI_MODEL` are optional model overrides.
6. Configure the front-end host with `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`, then rebuild/redeploy the frontend. These values do not replace the server-side Edge Function secrets.

The three deployed functions are `admin-create-user`, `interview-turn`, and `score-ai-interview`. If a UI action reports that a function is not deployed, deploy that function before retrying. Never paste secret values into source files, ZIP archives, Git, screenshots, or chat.

## UI and motion

The landing page uses a signal-inspired dark hero, animated contour field, orbit and spark elements, floating readiness panel, reveal-on-scroll sections, responsive cards, and CSS-based route transitions. The light/dark theme respects system preference and remembers an explicit user choice. `prefers-reduced-motion` is respected; the content remains available when motion is reduced.

## Tests

- `npm test` runs the frontend and pure-logic Vitest suite.
- `supabase/tests/run.sh` runs the SQL security/functional suite against a PostgreSQL test database with the Supabase auth/storage/vault stubs. It requires `psql` and a test database; it does not connect to or mutate the production project.
- Live authentication, storage, Edge Function, AI-provider, and SMS behavior must be tested against a staging Supabase project before production use.

## Security and product boundaries

Only the Supabase URL and publishable/anon client key belong in the browser. Enforce data access with the included Row Level Security policies and server-side functions. Student identity/contact data is handled separately from interview context; the interview helper redacts contact information before sending profile context to an AI provider. Simulated AI reports are labelled and must not count toward eligibility. Privacy policy and terms pages are placeholders and need legal review before a public launch.
