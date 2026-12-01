# HIRIZA Main Platform — UI and reliability release notes

## Visual system

- Reworked the public landing experience into a dark, signal-inspired hero with a typographic gradient headline, layered grid, animated topographic contours, elliptical orbits, floating indicators, and a glass readiness preview explicitly labelled as sample data.
- Added a consistent light/dark token system and a no-flash theme initialization path. Explicit user preference is persisted and synchronized across tabs; otherwise the system appearance is used.
- Refined the public journey, career-track cards, audience cards, section spacing, buttons, badges, footer, and responsive navigation.
- Added intersection-based reveal motion, staggered card entrance, card hover depth, a slow hero-board light sweep, subtle glow/orbit movement, and a page reading-progress line.
- Added route-depth-aware forward/back/lateral page entrance motion using CSS, not experimental React ViewTransition exports.
- Added responsive breakpoints, visible focus styles, skip-to-content navigation, semantic labels, and reduced-motion fallbacks. When motion is reduced, the content remains visible.

## Structural and source fixes

- Normalized archive paths into a conventional Vite layout (`src/`, `public/`, `supabase/`). The supplied ZIP had Windows-style backslashes and duplicated flat/nested source copies; Vite's `index.html` referenced `src/main.tsx`, but the source tree wasn't present at that expected path.
- Removed redundant, unused source copies, including the unused `src/dashboards` tree; retained the routed dashboard implementation in `src/pages/dashboards`.
- Restored the Supabase Edge Function shared modules, all three Edge Function sources, the seven ordered SQL migrations, and the database test suite from the earlier matching HIRIZA platform archive. The current active AccountsAdmin/InterviewSession consumers and their tests matched those restored module versions exactly.
- Added a real `supabase/config.toml` from the supplied non-secret example so Supabase CLI deployment commands have a project config file.
- Added `public/_redirects` to support React Router deep links on Netlify and Cloudflare Pages.
- Added the missing PostCSS v4 plugin configuration, an environment example containing only public client placeholders, an ignore policy for local secrets/state, a Node version pin, and practical setup/deployment documentation.
- Removed a package script that referenced a non-existent `scripts/bundle-function.mjs` target.
- Changed React type references to explicit `ReactNode` imports and used a named `StrictMode` import.

## Functional/security preservation

- Existing auth provider, role guards, role-specific dashboards, profile, assessment, interview, admin, RLS and SQL migration behavior is retained.
- Edge Functions remain the only place for service-role use and AI-provider keys. Browser configuration uses only `VITE_SUPABASE_URL` and `VITE_SUPABASE_ANON_KEY`.
- Interview privacy redaction, prompt-injection handling, validated report scoring, simulation labelling, and account role/password validation were preserved in the restored shared modules.

## Verification actually performed for this release

- 95 TypeScript/TSX files transpiled without syntax diagnostics.
- Relative import scan: zero unresolved relative imports after restoring `supabase/functions/_shared` and removing the unused dashboard duplicate.
- PostCSS parser accepted the full stylesheet; JSON parsing passed for `package.json` and `tsconfig.json`; TOML parsing passed for `supabase/config.toml`.
- Manual pure-logic checks passed for account normalization/role/password validation, the 14-question interview plan, privacy redaction, single-question response validation, report validation/official score computation, and interview state progression.
- Credential-pattern scan found no high-confidence live Supabase/Anthropic/Google keys in included text sources. `.env.example` contains placeholders only.

## Not verified in this environment

- `npm install` / `npm run check` could not be completed because the package registry was unreachable from the build environment. Consequently, a complete TypeScript typecheck, Vitest run, and production Vite build are not claimed as passing.
- The SQL test suite is included but wasn't executed here because PostgreSQL/`psql` is not installed in the environment.
- No connection was made to a real Supabase project. Database migrations, auth providers, storage, Edge Functions, and AI provider calls must be tested against staging before production.
- No final browser/device visual QA of the built React application was possible without installing its dependencies. The styling and source references were statically checked, but the visual result should be reviewed at desktop, tablet, and mobile widths after local installation.
