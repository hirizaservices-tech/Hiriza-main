# HIRIZA — Frontend Implementation Report (Trust Violet Pro)

**Date:** 9 December 2026
**Codebase:** the supplied `Hiriza-main_1.zip` (commit `4963034`, migrations 0001–0034). The GitHub repository was not needed.
**Design source:** `Hiriza_Final_Color_Palette.pdf` (pages 1–8).

**Verification environment:** Linux, Node 22, headless Chrome (Playwright), esbuild, and Tailwind 4.3.3's own JavaScript compiler. There was **no network access**, so the npm registry was unreachable. The supplied `node_modules` was installed on Windows and contains only the `win32-x64` native binaries (rolldown, lightningcss, tailwind oxide). There was also no Supabase project or credentials.

---

## 1. Executive summary

The existing HIRIZA frontend has been re-skinned onto the official **Trust Violet Pro** palette:

- The design system was rebuilt in the project's existing Tailwind v4 setup. There is no new framework and no new dependency.
- The public landing page follows the PDF layout.
- Interview and assessment results now show the PDF's teal **passed** and apricot **needs-growth** states. The state comes from the backend's own decisions, never from a browser threshold.
- Red was removed from every non-error state.

**Nothing in `supabase/` changed.** Migrations, RLS, RPCs, triggers and Edge Functions are byte-identical to the supplied ZIP. Every interface still uses the existing RPCs, hooks, domain types and permission guards.

| Check | Result |
|---|---|
| TypeScript (`tsc -b --noEmit`) | **PASS** |
| Unit tests (all 25 project test files, 297 tests) through a fallback runner | **PASS** |
| `npm ci`, Vitest itself, `vite build` | **BLOCKED** (environment, see §11–12) |
| Offline production-equivalent build (esbuild + Tailwind JS compiler) | **PASS** |
| Browser interaction tests (20 checks) | **PASS** |
| Route smoke tests (52 route/viewport runs) | **PASS** for 49; the other 3 hit gaps in the test fixtures and fail identically on the original code (§9) |
| Live backend (real Supabase, real AI, real email) | **BLOCKED** (no credentials) |

---

## 2. Existing architecture inspected

- **Stack:** React 19, React Router 7, Vite 8, Tailwind CSS 4 (`@theme` tokens in `src/index.css`), TypeScript 5.9, `@supabase/supabase-js` 2, zod.
- **Auth:** `src/auth/AuthProvider.tsx` handles session and role, and `RequireRole` guards routes. `AuthPage` supports a validated `?next=` redirect.
- **Data access:** most data goes through `supabase.rpc(...)` and the `useRpcQuery` / `useRpcAction` hooks in `src/company/useRpc.ts`. Types live in `src/types/domain.ts` and permissions in `src/lib/permissions.ts`. Pages like `RequireCapability` gate the company routes.
- **Workspaces:**
  - Candidate: `/student/*`, covering overview, profile, jobs, applications, interviews, messages, online assessment, AI interview, scores and the session report.
  - Company: `/company/*`, covering dashboard, jobs and the job editor, applicants, team, profile and settings. Candidates, talent pool, interviews, messages and analytics are **intentionally excluded in V1** (`PHASE_REGISTER.md`, HZ-06), and that exclusion was kept.
  - Admin: `/admin/*`, with 11 pages.
  - Interviewer and startup: "planned" dashboards (`PlannedDashboard`). There is no interviewer backend UI to build yet.
- **Content rules found in tests:**
  - There are no course features: courses are out of scope (`App.test.tsx`, `config/nav.ts`).
  - Sample data must be labelled *"Sample, not real data"*.
  - Unbuilt steps are labelled *"In development"*.
  - Simulated AI reports must never look real.

  All of these were kept.
- **Not supported by the backend, so not built:** courses and upskilling paths, referrals to hiring partners, and an interviewer evaluation dashboard. The PDF shows "View referrals" and "Start upskilling" buttons, but there is no backend for them, so I mapped them onto real existing actions (§3, Results) instead of inventing features.

---

## 3. Pages and components implemented

**Public website** (PDF p.1 and p.7)

- **Header:** white, with a 1px `#E2DCF3` border, sticky, and a soft shadow once scrolled. It has the gradient round logo with the "Hiriza" ink wordmark. Nav links are Jobs, Mock interviews, Career tracks and For companies (body text, violet on hover, 2px underline). "Log in" is a violet text link and "Get started" is the gradient pill. Below `lg` it switches to a mobile menu that closes with Escape. The existing theme toggle is kept.
- **Hero:** lavender `#F3EEFD` background with the headline **"Learn. Grow. / Get Hired."** (ink, violet accent) and a pill search bar with a gradient "Search jobs" button. A signed-in candidate goes to `/student/jobs?q=…`; anyone else goes through `/login?next=…` and lands back on the results after logging in (tested). The sample score card is labelled *Sample, not real data* and uses a teal bar plus "Passed" and "2 skill gaps found" chips.
- **Latest openings (new, live data):** reads the existing anon-executable `search_jobs` RPC. The database masks the employer as "Confidential employer", matching the PDF's "company stays hidden". It has loading, error, empty and "not connected" states, and "View job" goes through login.
- **How it works:**
  - Soft alternate section with gradient step circles.
  - The existing six steps and their Available / In development labels are kept.
  - The "Hiriza standard" panel is now light instead of a dark block.
- **Career tracks, For companies and final call to action:** restyled to the PDF cards (12px radius, `#E2DCF3` border, soft shadow, violet icon tiles).
- **Footer:** white with a top border, ink brand line ("Build Careers. Power Ventures."), body links with violet hover, and a muted copyright line.

**Results and skill assessment** (PDF p.6)

- **`InterviewReport`:**
  - **Header card:** lavender header with the chip, a score ring, the score and the summary.
  - **Passed** (the database's `get_my_eligibility` says `eligible`): teal ring, teal "Passed" chip and a success alert. The filled teal **"Browse jobs"** button and the apricot outline **"Practise again"** button replace "View referrals" and "Start upskilling", because those backend features don't exist. Both buttons work.
  - **Needs growth** (the database says `not_yet`): apricot ring, "Needs growth" chip, and a **"Skill gaps found"** warning that lists the AI's own `improvements`. The filled apricot "Practise again" and the violet outline "Browse jobs" buttons appear.
  - **Simulated report, pending or unknown:** neutral (violet) with no pass or gap claim, even at a score of 95.
  - **Skill and rubric bars:** follow the PDF's own visual rule (under 70 apricot, 70 and above teal). This affects colour only and changes no scoring.
  - **Other sections:** strengths and work-on panels have teal and apricot side stripes. All existing honesty text is kept.
- **Online assessment result:** uses the backend's `passed` verdict (teal "Passed" or apricot "Needs growth" stripe and chip). The actions are the teal "Go to the AI interview" and the apricot "See when you can retake". Topic bars follow the 70 rule.
- **`EligibilityPanel`:** teal "Passed" or apricot "Needs growth" chip and side stripe, driven by the database state. It is used on the overview, report and scores pages.
- **Scores page:** gained a loading state and violet "View" outline buttons.

**Student, company and admin workspaces**

- Sidebar navigation for the company, student and admin shells: active item is violet-100 with violet-pressed text and a 3px violet edge, and hover is lavender.
- Tiles, cards, tables, chips, banners, dialogs, tabs, pipeline, funnel, empty, error and skeleton states, and avatars were all retuned through CSS. No page markup changes were needed for those.
- The student overview's dark navy "next step" block is now lavender with a gradient call to action. The student avatar is violet-100.
- The admin overview gained a loading state; previously it was blank while loading.

---

## 4. Design system and palette integration

All of this lives in `src/index.css`, the project's single stylesheet.

- **Tokens:**
  - Every PDF variable is in `:root` with its exact hex, including `--brand-gradient: linear-gradient(135deg, #C026C8, #6D3AD6)`.
  - The PDF's Tailwind colours are in `@theme`: `brand`, `brand-hover`, `brand-pressed`, `brand-100`, `brand-50`, `magenta`, `pass*`, `gap*`, `danger*`, `ink`, `body`, `muted`, `line`, `line-strong`, `surface`, `lavender` and `disabled`.
  - The legacy token names (`navy`, `success`, `amber`, `mist`, `paper`, `violet-50`, …) are **remapped onto the palette**, so the roughly 600 existing utility usages picked it up with no markup churn. `success` maps to `#2B6B60` because it is used as text.
- **Components:**
  - Buttons: `.btn-primary` (gradient pill, hover `#5A2DB5`, pressed `#3F2080`), `.btn-secondary` / `.btn-outline` (violet outline with lavender hover), `.btn-quiet`, `.btn-pass` and `.btn-gap` (ink text), `.btn-outline-pass` and `.btn-outline-gap`, `.btn-danger` (`#C8323F`), and a disabled grey state for every variant.
  - Inputs: `.input` with a `#CFC8E6` border, violet focus and the 3px `rgba(109,58,214,.25)` ring, plus an error state.
  - Alerts: `.alert-*` with a 4px stripe in the text colour, in the PDF's success, warning, error and info colours.
  - Chips (`.chip-pass`, `-gap`, `-info`/`-violet`, `-neutral`, `-new`, `-bad`), `.progress` with pass and gap tones, `.job-card`, `.step-number`, `.link`, and `.section-kicker` / `.section-alt`.
- **Cascade fix:** all component classes are now in `@layer components`. Before, they were unlayered and silently overrode Tailwind utilities. For example, the header's "Menu" button showed on desktop because the unlayered `.btn-secondary { display: inline-flex }` beat `md:hidden`. This is fixed.
- **Colour rules enforced:**
  - Red no longer marks non-errors. Candidate "Has gaps" and "Not met" are now apricot, an application "Not selected" is neutral, and a job or verification "Needs changes" is apricot. A candidate's interview decline and a "no show" are neutral, and fraud-screen warnings are apricot.
  - Salary text no longer uses teal; it is ink.
  - Warning chips use `#8A5420` on `#FBE4CE`.
  - Errors use `#B42332`.
- **Typography:** Instrument Sans for both headings and body, with ink headings, body text `#4A5068` at 16px / 1.6, and captions `#626880`. The second display font (Bricolage) is no longer loaded.
- **Motion:** the decorative hero contours, orbit, sparks and scan animations were removed. Short fades remain, and `prefers-reduced-motion` is respected.
- **Theme:** the light brand theme is now the default. The previous default followed the OS dark setting. The existing dark-mode toggle is kept with a violet-tinted dark palette (checked visually).
- **Contrast** (computed, WCAG): white on violet 6.51; ink on teal 7.42; ink on apricot 9.08; pass chip 4.83; gap chip 5.07; error 5.55; white on error fill 5.27; info 9.08; body on white 7.96; muted on white 5.51; muted on lavender 4.84. These match the ratios printed in the PDF. Disabled text is 2.36, which is exempt for disabled controls and taken from the PDF.

---

## 5. Backend integrations reused

| UI | Existing contract |
|---|---|
| Landing "Latest openings" | `search_jobs(p_limit, p_offset)` through `useRpcQuery`; anon grant from 0029; employer masked server-side |
| Hero search | Existing `/student/jobs?q=` parameter (`Jobs.tsx` already reads `q`) and `AuthPage`'s `safeNextPath` redirect |
| Result states | `get_my_eligibility()` (`state`, `threshold`, `best_ai_score`), `get_ai_interview()` (`result.is_demo`, `analysis.improvements`), OA `analysis.passed` / `pass_mark` |
| All workspaces | Unchanged pages, RPCs, guards (`RequireRole`, `RequireCompany`, `RequireCapability`) and permission utilities |

No service layer was duplicated, no RPC was bypassed, and no demo data is presented as real. The only sample content is the hero card, which is labelled.

---

## 6. Files created

- `src/pages/landing/LatestJobs.tsx`: live latest-openings section and the `jobLink` helper.
- `src/designSystem.test.ts`: tests that every palette hex is in `:root`, button, chip and focus rules, the cascade layer, and the landing link helpers.
- `HIRIZA_FRONTEND_IMPLEMENTATION_REPORT.md`: this report.

## 7. Files modified

- `src/index.css`: design system (rewritten).
- `index.html`: theme-color white, light default, a single font.
- `public/favicon.svg`: gradient mark.
- `src/hooks/useDarkMode.ts`: light by default; dark only when chosen.
- `src/components/Logo.tsx`, `SiteHeader.tsx`, `SiteFooter.tsx`, `ui.tsx` (Field error colour, alert Notice, StatusTag chips), `SidebarLayout.tsx`.
- `src/pages/Landing.tsx`, `landing/Hero.tsx`, `landing/HowItWorks.tsx`, `landing/CareerTracks.tsx`, `landing/Audiences.tsx`.
- `src/pages/student/InterviewReport.tsx`, `EligibilityPanel.tsx`, `OaSession.tsx`, `Scores.tsx`, `StudentOverview.tsx`, `StudentShell.tsx`, `StudentProfile.tsx` (error colour), `Jobs.tsx` and `JobDetail.tsx` (salary text colour), `MyInterviews.tsx` (decline chip tone).
- `src/pages/admin/AdminOverview.tsx` (loading state), `AdminJobs.tsx`, `AdminQuestionBank.tsx`, `AttemptsTable.tsx` (chip tones).
- `src/pages/AuthPage.tsx` and `ProfessionalAccess.tsx` (error and warning colours).
- `src/company/components/kit.tsx` (status tones, error icon tokens, chart swatch), `pages/ApplicantDetail.tsx`, `CompanyProfile.tsx`, `Interviews.tsx`, `JobEditor.tsx`, `Settings.tsx` (tones and colours).
- `src/types/domain.ts`: only the display constant `APPLICATION_STATUS_TONE.rejected`, from `'bad'` to `'neutral'`. No data types changed.
- **Tests updated because the requested redesign changed their assumptions:**
  - `src/brand.test.ts`: the hero now asserts "Learn. Grow. / Get Hired.", and the company slogan is asserted in the footer. The `contour-flow` animation check was dropped because that decorative animation was removed.
  - `src/App.test.tsx`: also asserts the new headline. All honesty rules are unchanged.
  - `src/pages/student/InterviewReport.test.tsx`: five new result-state tests.

**Deleted:** none.

## 8. Backend modifications

**None.** `supabase/` is identical to the supplied ZIP (checked with `diff -rq`). No backend change was needed to connect the interfaces.

---

## 9. Functional testing results

These were run in headless Chrome against the offline build. The backend was a development-only Playwright request interceptor that answered the app's real Supabase REST and RPC URLs with fixture data. It is not part of the project.

| Test | Result | Details |
|---|---|---|
| Anonymous hero search goes to login, then back to the search results | PASS | `/login?next=%2Fstudent%2Fjobs%3Fq%3D…`; after login, URL is `/student/jobs?q=data%20analyst` |
| Latest openings render real `search_jobs` rows (4) with the masked employer | PASS | |
| "View job" goes to login with `next` set to that job | PASS | |
| Header "Get started" goes to `/get-started`; nav anchor scrolls to its section | PASS | |
| Dark toggle on and off | PASS | |
| Desktop hides "Menu"; mobile shows it, it opens, Escape closes it | PASS | |
| No horizontal overflow on mobile landing | PASS | |
| Signed-in candidate search goes to `/student/jobs?q=sql`, and the query is pre-filled | PASS | |
| Report: teal "Browse jobs" and apricot "Practise again" navigate | PASS | |
| No page errors on the public flows | PASS | |
| Route smoke tests: 9 student routes (1360px and 390px), 6 company routes (1360px and 390px), 10 admin runs (1360px, plus `/admin` at 390px), 12 public runs (including the landing page at 768px and 1920px) | PASS for 49 of 52 runs | |
| `/company/settings` (both widths) and `/admin/question-bank` with fixtures | NOT TESTED with realistic data | Both hit fixture-shape errors (missing `company_get_settings` data; rows without ids). The **original code fails identically** with the same fixtures, so this is a test-data gap, not a regression. |
| Live Supabase, Auth, RLS in the browser, AI interview, email | BLOCKED | No project or credentials |

## 10. TypeScript results

`node node_modules/typescript/bin/tsc -b --noEmit` exits 0 with no diagnostics. **PASS.**

## 11. Unit test results

- **Vitest itself: BLOCKED.** `Error: Cannot find native binding … Cannot find module '@rolldown/binding-wasm32-wasi'`. The supplied `node_modules` only has the Windows binding.
- **All test files through a fallback runner: PASS, 25 files and 297/297 tests.** The runner uses Node, an esbuild transform and vitest's own `expect`/`vi`, and supports `describe`, `it`, the hooks, `vi.stubEnv` and `vi.resetModules`. It is not shipped. On the original code the same runner gives 24 files and 281/281. The 16 new tests are the 5 result-state tests plus 11 design-system and link tests.

## 12. Production build results

- `npm ci`: **BLOCKED.** `getaddrinfo ENOTFOUND registry.npmjs.org`; no network.
- `npm run build` (`vite build`): **BLOCKED** by the same missing native binding.
- **Substitute build: PASS.** esbuild bundled `src/main.tsx` and Tailwind 4.3.3's JavaScript compiler built `src/index.css` against all source class candidates (78 KB CSS). This is what the screenshots and interaction tests ran on. Web fonts could not be downloaded, so the screenshots use the system fallback font.

## 13. Responsive testing results

**PASS** at 390, 768, 820, 1360 and 1920 px:

- The landing page stacks to one column, and the search turns into a full-width input with the button below.
- The header collapses to a menu below 1024px.
- Dashboards switch to the existing mobile shells, and tiles and cards stack.
- No horizontal overflow on the mobile landing page.
- Tables keep the existing `.table-wrap` horizontal scroll, which is unchanged.

## 14. Known limitations

- The PDF's "View referrals", "Start upskilling" and "Courses" items have **no backend feature**, and courses are deliberately out of scope in this version. They were mapped to real actions (Browse jobs, Practise again) and not shown as features. The landing intro to courses was therefore not built.
- **Interviewer dashboard:** the backend and UI are still "planned" (`/interviewer`). It is restyled, but no new features were invented.
- **Deferred company pages:** these modules were restyled through shared classes but remain unrouted, by design (HZ-06). `TalentPool.tsx` still defaults new pools to an old teal colour; it is unrouted.
- The **70% bar colouring** is a visual rule from the PDF (p.4). Pass and needs-growth **states** come only from the backend.
- The visual checks used fallback fonts and fixture data, not a live project.

## 15. Remaining work

1. On a machine with network access: delete `node_modules`, run `npm ci`, then `npm run check` (typecheck, Vitest, Vite build). Expect 297 tests.
2. Run a staging pass against a real Supabase project: sign-up and login, the AI interview through to the report in both passed and needs-growth states, company jobs and applicants, and the admin pages. Check the browser console there.
3. When referral or upskilling features exist in the backend, switch the result actions to them. The button styles (`btn-pass`, `btn-gap` and their outline variants) are ready.
4. Optionally, add Playwright tests to the repository, reusing the fixture approach described in §9.
