# Setting up HIRIZA: staging first, then production

This guide puts HIRIZA on a **staging** project first (a private copy where you test
everything), and then applies exactly the same changes to the **production** project.
Follow the steps in order. Each step says what to do and how to check it worked.

* Every command is for **Windows Command Prompt (CMD)**. Run them one at a time, in the
  project folder, and read the output before going on.
* You do **not** need Docker, a local PostgreSQL or `psql`.
* Never paste a secret key into code, Git, a ZIP file, a screenshot or a chat.
* Production is the existing project **`qgfmaaelvasgfhaihhkn`**. It already has
  migrations `0001`–`0031`. This release adds `0032`–`0034`. Migrations that were
  already applied are never edited or re-run.

---

## What you need

| Thing | Why |
|---|---|
| **Node.js 22.22.0** (see `.nvmrc`) | build the website and run the Supabase CLI with `npx` |
| A **Supabase** account with access to production and a new staging project | database, login, file storage, server functions |
| An **SMS provider** for Supabase Auth (for example Twilio) | company owners confirm their phone by SMS during onboarding |
| *(when available)* a **Resend** account and a verified sending domain | sending HIRIZA emails; until then emails wait in the queue |
| A **Netlify** site (connected to GitHub at the very end) | hosting the website |

AI providers are not configured. AI interviews run in a clearly labelled demo mode, and
demo scores never count toward eligibility.

---

## Step 1 — Check the code on your computer

```cmd
cd /d C:\path\to\Hiriza
```

```cmd
rmdir /s /q node_modules
```

(If it says the folder cannot be found, that is fine.)

```cmd
npm ci
```

```cmd
npm run check
```

**It worked if** `npm run check` ends without errors: type check, unit tests and the
production build all pass. If anything fails, stop and fix it first.

---

## Step 2 — Create the staging Supabase project

1. In the Supabase dashboard, create a **new project**, for example `hiriza-staging`.
   Save the database password in your password manager.
2. Note its **Project reference** (the short code in the project address), its
   **Project URL** (`https://<reference>.supabase.co`) and its **publishable (anon) key**
   (Project Settings → API). The **service role / secret key** never goes into the website.
3. Open **Database → Extensions** and enable **`pg_cron`** and **`pg_net`**.

---

## Step 3 — Upload the database to staging

```cmd
npx supabase login
```

(A browser window opens; approve the login.)

```cmd
npx supabase link --project-ref YOUR_STAGING_REFERENCE
```

(It asks for the staging database password.)

```cmd
npx supabase db push --dry-run
```

**Check:** it lists the migrations it would apply. On a new staging project that is
`0001` … `0034`. Nothing has been changed yet.

```cmd
npx supabase db push
```

Confirm with `y`.

```cmd
npx supabase migration list
```

**It worked if** every migration `0001`–`0034` shows in both the **Local** and **Remote**
columns.

---

## Step 4 — Upload the server functions to staging

Run these one at a time:

```cmd
npx supabase functions deploy admin-create-user
```

```cmd
npx supabase functions deploy company-resume-url
```

```cmd
npx supabase functions deploy interview-turn
```

```cmd
npx supabase functions deploy score-ai-interview
```

```cmd
npx supabase functions deploy send-email
```

```cmd
npx supabase functions deploy send-webhooks
```

**It worked if** the dashboard's **Edge Functions** page lists all six.

### Function secrets

Nothing is required for the functions to run safely: they refuse calls from other
websites and refuse workers without the token. Set these only when you have the values:

| Secret | When to set it |
|---|---|
| `RESEND_API_KEY` and `EMAIL_FROM` | when Resend is ready, to actually send email |
| `HIRIZA_APP_URL` | only to allow an extra site address, for example a Netlify preview |
| `APP_BASE_URL` | only if email links must use a different address than the site |

Example (the quotes are needed because of `<` and `>`):

```cmd
npx supabase secrets set "EMAIL_FROM=Hiriza <no-reply@mail.yourdomain.com>"
```

```cmd
npx supabase secrets list
```

`secrets list` shows names only, never values. Do not create secrets that start with
`SUPABASE_`; Supabase provides `SUPABASE_URL`, `SUPABASE_ANON_KEY` and
`SUPABASE_SERVICE_ROLE_KEY` itself. You do **not** need `EMAIL_WORKER_SECRET` or
`WORKER_SECRET`: the scheduled jobs use a token kept in Supabase Vault (Step 8).

---

## Step 5 — Set up login (Supabase Auth)

In the staging dashboard under **Authentication**:

1. **URL configuration:** set **Site URL** to the staging website address, and add two
   **Redirect URLs**: `https://<your-staging-site>/reset-password` and
   `https://<your-staging-site>/**`.
2. **Email provider:** make sure **Confirm email** is on.
3. **Phone provider:** turn on phone sign-in and connect your SMS provider. Company
   onboarding sends the owner a code by SMS and cannot be finished without it.
4. **Email sending:** Supabase's built-in sender only reaches your own team and sends
   very few emails. When Resend is ready, set custom SMTP (host `smtp.resend.com`,
   user `resend`, password = a Resend API key) with a sender on your verified domain.
5. **Security:** review the rate limits and turn on leaked-password protection if your
   plan has it.

---

## Step 6 — Check file storage is private

In **Storage**, the buckets `resumes`, `avatars`, `org-logos` and `org-documents` must
all be **not public**. The migrations create them private; this only confirms it.

---

## Step 7 — Put the staging website online

On Netlify, create a staging site from this project (build command `npm run build`,
publish folder `dist`; `netlify.toml` already sets these, Node 22.22.0 and the security
headers). Add these environment variables, then deploy:

| Variable | Value |
|---|---|
| `VITE_SUPABASE_URL` | the staging Project URL |
| `VITE_SUPABASE_ANON_KEY` | the staging **publishable / anon** key |
| `VITE_ENABLE_PHONE_OTP` | `true` only if students should also sign up by SMS; otherwise `false` |

`public/_redirects` makes every address open the app.

**It worked if** the home page loads and `/login` shows "Log in to Hiriza". If it says
"The backend isn't connected yet", a `VITE_` value is missing; fix it and redeploy.

---

## Step 8 — First administrator and background jobs

1. Sign up on the staging site with the administrator's email address and confirm it.
2. In the dashboard **SQL Editor** (in your browser, no `psql`), open
   `supabase/bootstrap_admin.example.sql`, replace the email address and run it.
3. Sign in at `/admin/login`.
4. Open **Admin › Settings › Background jobs** and press **Turn on background jobs**.
   Do this from the real staging site address, because that address is recorded:
   the server functions accept browser calls only from it, and email links use it.

**It worked if** the card shows **State: On** and three jobs: send queued emails, deliver
webhooks, and expire job posts. After a minute or two, press **Refresh**: each job shows
a last run. If the card reports missing extensions, enable `pg_cron` and `pg_net`
(Step 2) and press the button again.

Until Resend is configured, emails stay **pending** on the card. That is expected, and
emails older than 7 days are dropped rather than sent late.

---

## Step 9 — Acceptance walkthrough on staging

Use three private browser windows: an **admin**, an **employer** and a **job seeker**,
each with an email address you can read. Tick each line.

**Accounts**
- [ ] Sign up as an employer; confirm the email; log out and in again.
- [ ] **Forgot your password?** works end to end; an old reset link is refused.

**Company set-up and verification**
- [ ] Onboarding asks for the owner's phone, sends an SMS code, and accepts it.
- [ ] Verification is refused until the required profile fields are saved (industry,
      size, founding year, website, LinkedIn page, registered address, identifier type
      and number). PAN alone is not accepted.
- [ ] As admin, approve the company in **Companies**.

**Vacancies and privacy**
- [ ] Draft a vacancy; a phone number, email address or WhatsApp link in the text is
      refused; `Python 3.11` and `2026-2027` are accepted.
- [ ] Submit it; as admin, approve it in **Job moderation**; it goes live.
- [ ] Signed out and as a job seeker, the vacancy shows only **Confidential employer**.
- [ ] Pause and resume it; it leaves and returns to search.

**Applying and applicants**
- [ ] Apply as the job seeker; a double click makes only one application.
- [ ] As the employer, email and phone are hidden until you shortlist.
- [ ] Open the resume: it opens (a five-minute link) and the job seeker can see the access.
- [ ] Schedule an interview; the job seeker suggests other times; the employer accepts one.

**Team and isolation**
- [ ] Invite a colleague, change their role, remove them.
- [ ] A second company cannot see the first company's vacancies, applicants or team.

**Server function protection**
- [ ] Admin › Accounts can create an interviewer account (the browser-called functions
      accept the staging site).
- [ ] Admin › Settings › Background jobs shows recent successful runs.

When every box is ticked, staging is accepted. Record the date and tester in
`PHASE_REGISTER.md`.

---

## Step 10 — Apply the same release to production (`qgfmaaelvasgfhaihhkn`)

Only after staging is accepted. Production already has `0001`–`0031`.

1. In the production dashboard, confirm **`pg_cron`** and **`pg_net`** are enabled
   (Database → Extensions).
2. Link the CLI to production:

```cmd
npx supabase link --project-ref qgfmaaelvasgfhaihhkn
```

```cmd
npx supabase db push --dry-run
```

**Check before going on:** it must list **only** `0032`, `0033` and `0034`. If it lists
anything older, stop: do not push, and ask for help.

```cmd
npx supabase db push
```

```cmd
npx supabase migration list
```

**It worked if** `0001`–`0034` show in both columns.

3. If the production website is already live, first allow its address so the new
   functions accept it from the moment they are deployed (use the real address, with
   `https://` and no path):

```cmd
npx supabase secrets set HIRIZA_APP_URL=https://YOUR-PRODUCTION-SITE-ADDRESS
```

   Then deploy the six functions again (the same six commands as Step 4); they now go
   to production because the CLI is linked to it.
4. Set any production secrets you have (Step 4 table). Never reuse staging values.
5. Set production **Authentication** settings as in Step 5, with the production site
   address.
6. Deploy the production website with the production `VITE_` values (Step 7).
7. Sign in to the production site as an administrator and press **Turn on background
   jobs** (Step 8, item 4) from the production address.
8. Repeat the most important walkthrough lines from Step 9 on production.

---

## Troubleshooting

| What you see | Most likely cause | Fix |
|---|---|---|
| "The backend isn't connected yet" | a `VITE_` value is missing or a placeholder | set it on Netlify and **redeploy** |
| "Origin not allowed" when creating accounts, opening resumes or in the AI interview | background jobs were never turned on from this site address | Step 8, item 4, from this exact address; or add the address to `HIRIZA_APP_URL` |
| Background jobs card: missing extensions | `pg_cron` / `pg_net` are off | enable them, press the button again |
| Emails stay **pending** | Resend is not configured yet | set `RESEND_API_KEY` and `EMAIL_FROM` |
| Emails go **dead** | sender domain not verified in Resend, or a bad address | fix it in Resend |
| Company onboarding never receives the SMS | no SMS provider in Supabase Auth | Step 5, item 3 |
| Reset link opens the home page | `/reset-password` missing from Redirect URLs | Step 5 |
| `db push --dry-run` on production lists old migrations | the CLI is linked to the wrong project, or the history differs | stop; run `npx supabase migration list` and ask for help |
| A Slack/Teams destination shows **Paused** | 10 deliveries failed in a row | replace the URL or turn it back on in Settings |
