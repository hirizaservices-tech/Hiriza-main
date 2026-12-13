# HIRIZA — Security & Confidential File Audit

**Date:** 2026-12-13

---

## 1. Sensitive File Inspection

| File / Pattern | Exists Locally | Tracked by Git (`git ls-files`) | Assessment | Action Taken |
|---|---|---|---|---|
| `.env.example` | Yes | Yes | Contains only placeholder values (`YOUR_PROJECT.supabase.co`, `YOUR_SUPABASE_PUBLISHABLE_OR_ANON_KEY`, `VITE_ENABLE_PHONE_OTP=false`). | Retained |
| `.env.local` | Yes | **No** (excluded by `.gitignore`) | Local-only Vite config (`VITE_SUPABASE_URL`, `VITE_SUPABASE_ANON_KEY`). Not printed or exposed. | Retained locally (untracked) |
| `.env` / `.env.production` | No | No | Not present in workspace. | None needed |
| `supabase/.env*` / `*.secret*` / `.worker-secrets*` | No | No | Excluded by `.gitignore`. | None needed |

---

## 2. Source Code Credential & Key Exposure Scan

- Scanned all tracked and non-`dist` / non-`node_modules` files for `service_role`, JWT tokens (`eyJ...`), Resend keys (`re_...`), and Stripe-style keys (`sk_live_...`).
- **Result**: **Zero** exposed secrets found in `src/`, `public/`, or Markdown documentation.
  - `SUPABASE_SERVICE_ROLE_KEY` is referenced only server-side inside `supabase/functions/*/index.ts` via `Deno.env.get(...)`.
  - `src/lib/supabaseConfig.ts` actively rejects any `service_role` JWT if mistakenly placed in `VITE_SUPABASE_ANON_KEY` (verified by `src/lib/supabaseConfig.test.ts`).
  - `src/company/preview/*` contains only synthetic sample data (`DEVELOPMENT PREVIEW`) and zero real credentials or passwords.

---

## 3. `.gitignore` Verification

Verified `.gitignore` excludes:
- `.env` and `.env.*` (with `!.env.example`)
- `supabase/.env` and `supabase/.env.*` (with `!supabase/.env.example`)
- `.worker-secrets*`, `*.secret`, `*.secrets`, `*.tmp`
- `node_modules/`, `dist/`, `coverage/`, `.vite/`, `*.log`

---

## 4. Production Isolation & Preview Security

- `/dev/company-preview/*` is guarded by `import.meta.env.DEV` and `React.lazy` in `src/App.tsx`.
- Post-build scan of `dist/` confirmed **`0` occurrences** of `DEVELOPMENT PREVIEW`, `DEVELOPMENT SAMPLE DATA`, or `company-preview` in the production bundle.
- Production `/company/*` routes remain strictly protected by `RequireCompany`, `RequireWorkAccount`, `RequireCapability`, and Supabase RLS.

---

## 5. Dependency Observations & Remaining Concerns

- All 6 runtime dependencies (`@mediapipe/tasks-vision`, `@supabase/supabase-js`, `react`, `react-dom`, `react-router-dom`, `zod`) are actively used and pinned in `package-lock.json`.
- **Recommendation**: Never commit `.env.local` or paste test account passwords into chat, `.env` files, or Markdown reports.
