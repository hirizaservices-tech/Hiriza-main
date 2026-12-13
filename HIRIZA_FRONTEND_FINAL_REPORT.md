# HIRIZA — Frontend Final Report

**Date:** 2026-12-13  
**Design System:** Official HIRIZA **Trust Violet Pro** light-only palette (`color-scheme: light;`)  
**Scope:** Complete frontend architecture, Trust Violet Pro UI implementation, Company Side redesign, development preview mode, and prioritized bug audit.

---

## 1. Executive Summary

- **Light-Only Trust Violet Pro Design System**: Enforced in `src/index.css` and `index.html` (`--violet: #6D3AD6`, `--magenta: #C026C8`, `--ink: #0B1230`, `--body: #4A5068`, `--muted: #626880`, `--bg: #FFFFFF`, `--bg-soft: #F8F6FE`, `--bg-lavender: #F3EEFD`, `--pass: #4FB5A5`, `--gap: #F2A65A`, `--error: #B42332`). All dark-mode CSS rules and toggles were removed.
- **Company Side Redesign & UX Refinements**:
  - `CompanyShell.tsx`: Skip-to-content link (`#company-main`), `Escape` & outside-click dismissal on org switcher and `NotificationBell`, `Escape` dismissal on mobile drawer, `.popover-in` / `.mobile-drawer` / `.outlet-transition` animations, `<BackToTop />`, and footer links (`Employer terms`, `Help`).
  - `Dashboard.tsx`: Single 4-tile KPI strip + real-data Recruitment pipeline funnel + Workspace summary + Latest applications + Recent activity.
  - `Jobs.tsx`: Keyword search (`#cj-search`), status tabs, lifecycle indicator (`Draft → In review → Live (45 days) → Paused / Closed`).
  - `ApplicantDetail.tsx`: `CopyButton` for permitted candidate emails, privacy gating preserved, and anti-cliché copy cleanup.
  - `CompanyProfile.tsx`: Fixed `TS18047` null narrowing in `LocationsSection`/`DocumentsSection` and defensive `profile.data?.me?.email` optional chaining.
  - `AuthPage.tsx`: `Show`/`Hide` password visibility toggle, mobile form-first stacking (`order-1` / `order-2`), inline checkmark alignment, and actionable Supabase Auth error messages in `friendly()`.
  - `PageTransition.tsx`: Keyed on top-level route group (`segments[0] ?? 'public'`) so query-string filters never remount sidebars or steal search focus.
  - `index.css`: Added `@media print` stylesheet for clean printable candidate/company views and removed `.tile-accent` colored left borders from metric tiles.
- **Development-Only Company Portal Preview (`/dev/company-preview`)**:
  - Mounts the actual `CompanyShell` and all active Company Side pages (`Dashboard`, `Jobs`, `JobEditor`, `Applicants`, `ApplicantDetail`, `Team`, `CompanyProfile`, `Settings`) using in-memory `DEVELOPMENT PREVIEW` fixtures (`src/company/preview/`).
  - Guarded by `import.meta.env.DEV` + `React.lazy` in `src/App.tsx`; completely excluded from production `dist/` builds (`0` occurrences).

---

## 2. Prioritized Frontend Bug & Mismatch Inventory (Retained from Bug Audit)

| ID | Page / Component | Issue | Root Cause | Severity | Status / Recommendation |
|---|---|---|---|---|---|
| **BUG-01** | `Onboarding.tsx` | Work account onboarding blocks on SMS OTP (`phoneVerified`) even when `VITE_ENABLE_PHONE_OTP=false`. | Matches server `require_company_registration_prerequisites()` (`0036` line 49) requiring `my_phone_confirmed()`. | **P1** | Intentional backend rule; surface clearer notice if SMS provider is disabled. |
| **BUG-02** | `AuthPage.tsx` & `Onboarding.tsx` | Signup terms acceptance lives in `user_metadata` until `Onboarding.tsx` `submit()` calls `company_accept_employer_terms`. | `0036` checks `company_employer_terms_acceptances` table. | **P2** | Handled in `Onboarding.tsx` `submit()`; keep as-is. |
| **BUG-03** | `CompanyShell.tsx` & `Dashboard.tsx` | Both components invoke `company_dashboard` on mount. | Separate `useRpcQuery('company_dashboard')` calls without shared context. | **P2** | Acceptable for fresh data on navigation; can be shared in `CompanyProvider` later if needed. |
| **BUG-04** | `src/company/pages/{Candidates,TalentPool,Interviews,Messages,Analytics}.tsx` | Five deferred V2/V3 Company Side page modules exist unrouted in `src/company/pages/`. | Intentionally deferred in MVP (`App.test.tsx` asserts 404). | **P2** | Kept unrouted per `INTEGRATION_CONTRACT.md` & `App.test.tsx`. |
| **BUG-05** | `src/AuthPage.test.tsx` | Intermittent 5000ms timeout under 25-worker Vitest parallelism on Windows. | Cold-start `import('./App')` contention; passes in ~0.8s with `--no-isolate`. | **P2** | Run `npx vitest run --no-isolate` or raise `testTimeout`. |
| **BUG-06** | `src/pages/admin/AdminOverview.tsx` | Generic error banner assumes missing admin role on any RPC error. | Uses boolean `error` instead of `rpcMessage()`. | **P2** | Update to `rpcMessage()` in a future Admin pass. |
| **BUG-07** | `src/App.tsx` | Production main JS chunk is ~1,030 kB (`> 500 kB` Vite advisory). | Role workspaces are statically imported in `App.tsx`. | **P3** | Add `React.lazy` for `/student`, `/company`, `/admin` in a future pass. |
| **BUG-08** | `README.md` | Previously described old dark hero & theme toggle. | Superseded by light-only Trust Violet Pro redesign. | **P3** | Updated in `README.md` during documentation consolidation. |

---

## 3. Verification Summary

- `npm run typecheck`: **PASS** (0 errors)
- `npx vitest run --no-isolate`: **PASS** (26/26 files, 302/302 tests)
- `npm run build`: **PASS** (267 modules, `dist/` built cleanly; 0 preview strings leaked)
- **Live Browser QA (`http://localhost:5173/dev/company-preview/*` + auth/guard routes)**: **PASS** across `375px`, `390px`, `768px`, `1366px`, and `1440px` with 0 console errors and 0 horizontal overflow.
- **Live Authenticated Supabase Session (`pk.dev.2007@gmail.com`)**: **BLOCKED** (password not stored in workspace environment).
