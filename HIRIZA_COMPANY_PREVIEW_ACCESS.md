# HIRIZA — Company Side Development Preview Access Guide

**Preview Route:** `/dev/company-preview`  
**Local URL:** `http://localhost:5173/dev/company-preview`

---

## 1. Local Setup Instructions

1. Ensure dependencies are installed (`npm ci` if needed).
2. Start the Vite development server:
   ```powershell
   npm run dev
   ```
3. Open `http://localhost:5173/dev/company-preview` in your browser.
4. No Supabase login, `.env.local` network connectivity, or database connection is required to use the preview.

---

## 2. How Other Team Members Can Access the Preview

- **Same-machine / Local clone**: Any team member can pull the repository, run `npm ci && npm run dev`, and open `http://localhost:5173/dev/company-preview` on their own machine.
- **Shared Staging / Team Preview (Important)**: `localhost` is only reachable on the machine running Vite. Do **not** expose your personal workstation or deploy a production build with `import.meta.env.DEV` enabled. To share the Company Side UI with remote teammates:
  - **Option A (Recommended for real testing)**: Deploy the staging environment (`STAGING_SETUP.md`) to a private Netlify preview branch connected to your staging Supabase project and sign in via `/login` with a verified test account.
  - **Option B (UI-only remote dev preview)**: Run Vite inside an approved, access-controlled development container/tunnel (e.g., private Tailscale/VPN or authenticated dev environment) with `npm run dev -- --host`. Never expose an unauthenticated dev server on the public internet.

---

## 3. Development-Only Restrictions

- Guarded by `import.meta.env.DEV` + `React.lazy` in `src/App.tsx`.
- Excluded from `npm run build` (`dist/` contains `0` preview strings or routes).
- Never bypasses production `/company/*` authentication (`RequireCompany`) or Supabase RLS.

---

## 4. Sample-Data Limitations

- Clearly labelled **`DEVELOPMENT PREVIEW`** in the top control bar.
- Uses in-memory fixtures (`src/company/preview/previewFixtures.ts`); **zero** requests are sent to Supabase.
- Page reloads or clicking **Reset sample data** restore the initial fixtures.
- Resume PDF downloads (`openResume`) and Storage file uploads (`org-logos`, `org-documents`) are not backed by Supabase Storage in preview mode.
- Use the **Preview role** dropdown (`Owner`, `Company admin`, `Recruiter`, `Hiring manager`, `Interviewer`, `Analyst`) in the top bar to test role-based UI visibility.
