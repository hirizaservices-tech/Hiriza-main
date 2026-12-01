# Email delivery (Phase 10)

Emails are written to `public.email_outbox` by database triggers in the same
transaction as the change that caused them (migration `0021_email_outbox.sql`).
The `send-email` Edge Function sends them through Resend. Nothing is sent from
inside the database, and nothing is ever marked sent unless Resend accepted it.

## What is sent

| Template | When | To |
|---|---|---|
| `company_welcome` | an organization is created | its owner |
| `team_welcome` | someone joins through an invitation | the new member |
| `team_invitation` | an invitation is created or resent | the invited address (account or not) |
| `verification_submitted` | business verification is submitted | owner and company admins |
| `notification` | verified / verification rejected | active members |
| `job_submitted` | a vacancy enters review | members with `job.write` |
| `notification` | vacancy approved / needs changes / expiring (day 35) / expired / closed | members with `job.write` |
| `notification` | an account request is answered | the requester |
| `security_alert` | role or membership change, ownership transfer, password change, email change (old address) | the person affected (work accounts only) |

Each person's email switches (Settings → Notifications) are honoured, except for
security and account notices, which always go. Job-seeker accounts receive no new
emails from this change.

## Retries and failures

| Outcome | What happens |
|---|---|
| Accepted by Resend | `sent`, provider id stored |
| Network error, timeout, 408, 429, 5xx | back to `pending` after 1 min, 5 min, 30 min, 2 h, 6 h |
| Other 4xx (invalid address, unverified sender…) | `dead` immediately |
| 6 failed attempts | `dead` |
| Worker crashed mid-send | row reclaimed after 10 minutes; the outbox id is sent as an idempotency key |

Administrators can call `admin_email_outbox_summary()` (counts, oldest pending,
last 50 failures) and `admin_retry_email(id)` to requeue a dead email.

## Setup

1. Deploy the worker (Windows Command Prompt):

   ```cmd
   npx supabase functions deploy send-email
   ```

   JWT checking is off for this function in `config.toml` because the function checks
   the worker token itself.
2. Schedule it: sign in as an administrator and press **Admin › Settings › Background
   jobs › Turn on background jobs** (migration `0033`). That creates the worker token in
   Supabase Vault and a pg_cron job that calls `send-email` every minute, only when an
   email is waiting. No SQL and no `EMAIL_WORKER_SECRET` are needed.
3. When Resend is ready, verify a sending domain, create an API key and set:

   ```cmd
   npx supabase secrets set RESEND_API_KEY=YOUR_RESEND_API_KEY
   ```

   ```cmd
   npx supabase secrets set "EMAIL_FROM=Hiriza <no-reply@mail.yourdomain.com>"
   ```

   Email links use the site address recorded in step 2; set `APP_BASE_URL` only to
   override it.

Until both Resend secrets are set the function answers 503 and leaves every row
pending. Emails not sent within 7 days are moved to `dead` with the reason
"Not sent within 7 days", so turning email on later never sends stale invitations.
`EMAIL_WORKER_SECRET` remains supported for calling the worker by hand.

## Not verified in this environment

Live delivery through Resend and the Edge Function runtime could not be exercised
here (no network). Scheduling, the Vault token and backlog expiry are covered by
`supabase/tests/27_background_jobs_tests.sql`. The database side (queueing,
preferences, dedupe, claiming, retry, dead letters, privileges) is covered by
`supabase/tests/19_email_tests.sql`; rendering and retry classification by
`src/lib/emailRender.test.ts`.
