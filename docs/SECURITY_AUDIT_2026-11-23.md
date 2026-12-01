# Security audit — 2026-11-23

Full review from scratch of the database (every function a client can call, every
table grant, RLS policy and storage policy), the Edge Functions and the frontend.
Fixes are in `supabase/migrations/0022_security_hardening.sql`; regression tests in
`supabase/tests/21_security_hardening_tests.sql` (S1–S14) plus updated assertions in
`09`, `12`.

## Root cause of most findings

Supabase grants **every new table, sequence and function to `anon` and
`authenticated` by default**. The local test stub did not, so a missing `REVOKE`
could never fail a test. The stub now applies the same defaults
(`00_supabase_stubs.sql`), and the first run immediately caught a real gap.

## Findings and fixes

| # | Severity | Finding | Fix |
|---|---|---|---|
| 1 | High | `org_audit()` callable by any signed-in user: forged audit entries for any organization | Execute revoked; only server functions write audit rows |
| 2 | High | Candidates could read `applications.internal_rating`, `rejection_reason`, status-history `note`/`changed_by`, `company_interviews.internal_note` through the table API | Column privileges; teams read them through capability-checked RPCs |
| 3 | High | Anyone (signed out too) could read hidden `salary_min/max`, `risk_flags`, `review_note`, staff ids on live jobs; full rows `select *` | Column privileges on `jobs`; hidden salary only via `get_job`/`search_jobs` |
| 4 | High | Anyone could read a verified organization's `contact_email/phone`, `tax_id`, `registration_number`, `verification_note`, `verified_by`, address | Column privileges on `organizations`; members use `company_get_profile()` |
| 5 | High | A platform-suspended account kept every organization permission | `org_role_of()` requires the person's account to be active or pending |
| 6 | High | A verified organization could rename itself, change legal name, registration/tax number, identifier type or website and stay verified (impersonation) | Refused once verified; change goes through an account request |
| 7 | Medium | Knockout answers readable via the screening table (candidates could game knockouts) | Public screening policy removed; `get_job()` returns questions without the answer |
| 8 | Medium | Talent pools kept name, college, skills and score of candidates who withdrew consent | Shown as a placeholder unless the candidate applied |
| 9 | Medium | Unverified organizations could message or pool discoverable candidates | Discovery path requires verified + `candidate.search` |
| 10 | Medium | Submitted evaluations could be rewritten after reading colleagues' | Submitted evaluations are final |
| 11 | Medium | No rate limit on messages | 20 per 10 minutes, 200 per day per sender |
| 12 | Medium | Reviewer signals (free-mail, domain mismatch) readable by the company | `signals`/`snapshot` columns withheld |
| 13 | Low | A removed member could bulk-delete notes they once wrote | Delete policy requires current applicant access |
| 14 | Low | Verification documents deletable while the review was open | Table and storage delete policies refuse during review |
| 15 | Low | Consent rows accepted a client-chosen `created_at` (could future-date the "newest" row) | Server time forced by trigger |
| 16 | Low | `my_invitations()` matched the unconfirmed profile email | Uses the confirmed auth email |
| 17 | Low | Resume link minted for whatever path was stored | Path must be in the candidate's own folder, no `..` or `//` |
| 18 | Low | Job views recorded on expired vacancies; duplicates kept a former hiring manager | Fixed |
| 19 | Defence in depth | `anon` held INSERT/UPDATE/DELETE on most tables; `authenticated` held writes no policy uses | Revoked everywhere no policy needs them; TRUNCATE/TRIGGER/REFERENCES revoked |
| — | Bug | Editing an existing vacancy and saving cleared its knockout answers | `get_job()` returns them to the team; editor keeps them |

## Checked and found sound

- Every `admin_*` function checks `is_admin()`; every `company_*` function derives
  the organization from the entity it is given (no cross-organization IDs).
- `search_path` is pinned on every `SECURITY DEFINER` function.
- Signup cannot self-assign `admin`; work accounts start `pending`.
- Invitation acceptance requires a confirmed email that matches; tokens are 256-bit.
- URLs stored for candidates and companies are constrained to `http(s)://`; no
  `dangerouslySetInnerHTML`; email subjects strip line breaks and bodies are escaped.
- No secret is referenced from browser code; only `VITE_SUPABASE_URL`, the anon key
  and two feature flags.
- Edge Functions: `company-resume-url` authorizes as the caller before minting with
  the service role; `send-email` requires a 24+ character shared secret compared in
  constant time.

## Rule for future migrations

Because of Supabase's defaults, every migration that adds a table or function must:

1. `alter table … enable row level security;`
2. `revoke all on … from anon;` and revoke from `authenticated` anything no policy needs;
   grant column lists rather than whole tables when some columns are internal.
3. `revoke execute on function … from public, anon, authenticated;` for internal
   helpers, then grant only the RPCs clients call.

`21_security_hardening_tests.sql` (S1) fails if `anon` gains any write on a public table.

## Not covered here

Staging checks still to do: storage bucket privacy flags in the dashboard, Auth
settings (email confirmation, rate limits, leaked-password protection), CORS on
`company-resume-url` (currently `*`; restrict to the app origin in production).
Student-side assessment and AI-interview modules were reviewed only where the
Company Side depends on them.
