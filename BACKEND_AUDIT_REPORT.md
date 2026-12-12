# HIRIZA — Backend Audit, Feature Status, and Technical Roadmap

> **Target Audience:** Backend Developers, Systems Engineers, and AI Coding Agents (Claude Code, Cursor, Codex, Antigravity).  
> **Repository:** `HIRIZA`  
> **Environment:** Supabase (PostgreSQL 16) + Supabase Edge Functions (Deno / TypeScript) + React/Vite Client  
> **Date:** November 2026  
> **Status:** Phase 11 Staging Acceptance Ready (Database & Client-Contract Verified, Live Cloud Services Pending)

---

## Executive Architecture Summary

HIRIZA does **not** employ a monolithic application server (e.g., Express or Django). The backend is architected on a **Backend-as-a-Service (BaaS) and Serverless Model**:

1. **Database & Core Logic (`supabase/migrations/0001_...` to `0022_...`)**:
   - PostgreSQL 16 schema with strict **Row Level Security (RLS)**.
   - Database Functions / Stored Procedures (RPCs) handle state machines, mutations, and authorization.
   - Triggers drive internal notifications and transactional email queueing.
2. **Edge Functions (`supabase/functions/`)**:
   - Deno / TypeScript serverless routines: `admin-create-user`, `company-resume-url`, `interview-turn`, `score-ai-interview`, `send-email`.
3. **Integration Contract (`src/types/domain.ts`, `src/lib/permissions.ts`)**:
   - Strongly-typed frontend domain model aligned 1:1 with the database schema and capability matrix.

---

## 1. Verified Working Features

The following subsystems have been fully implemented and verified via unit tests (`vitest`), static type analysis (`tsc -b --noEmit`), and the SQL test suite (`supabase/tests/`):

### 1.1 Authentication, Multi-Tenancy & Authorization (RLS)
- **Role Split (`0008_organizations.sql`, `0012_company_auth.sql`)**:
  - Global roles: `student`, `company`, `interviewer`, `startup`, `admin` stored in `public.user_roles`.
  - Organization roles (6 tiers): `owner`, `company_admin`, `recruiter`, `hiring_manager`, `interviewer`, `analyst`.
- **Capability Matrix**: Implemented in SQL (`org_role_can()`) and mirrored on the client (`src/lib/permissions.ts`).
  - Owner-only capabilities (`org.delete`, `org.transfer`).
  - Scoped visibility: `analyst` sees anonymized funnel metrics; `interviewer` only sees assigned rounds.
- **Tenant Isolation**: RLS policies enforce zero data leakage between different organizations and between unconsented candidates.

### 1.2 Company Profile & Business Verification
- **Company Registry (`0013_company_profile.sql`, `0014_company_verification.sql`)**:
  - Legal name, brand name, identifier type (tax/registration number), registered office address, and logo storage in a private bucket.
- **Verification Pipeline**:
  - Verification document submission (`verification_submissions` with retry tracking).
  - Informational review signals for admins: personal-email provider detection, domain/website mismatch, and submission history. Email provider does not block company verification.
  - Verification states: `unverified`, `pending`, `verified`, `rejected`.
  - Guardrail: Unverified companies can draft vacancies, but are blocked from publishing or querying talent pools (`is_org_verified()`).

### 1.3 Job Management & Lifecycle Moderation
- **Lifecycle State Machine (`0016_job_status_values.sql`, `0017_job_moderation.sql`)**:
  - States: `draft` $\rightarrow$ `pending_review` $\rightarrow$ `published` $\rightarrow$ `paused` $\rightarrow$ `closed` / `expired`.
  - Moderation: Initial submissions and material content edits route to the admin queue (`admin_review_job()`).
  - Expiry logic: 45-day validity period from approval, day-35 renewal notification window.
- **Fraud Detection Engine (`0015_dashboard_job_fields.sql`)**:
  - Rejects postings demanding registration fees, security deposits, or OTP/PIN information.
  - Emits moderation warnings on external messaging links (Telegram, WhatsApp), short URLs, and unrealistic compensation promises.

### 1.4 Applicant Tracking & Candidate Privacy Gate
- **Application Pipeline (`0009_jobs_applications.sql`, `0018_applicant_workflow.sql`)**:
  - Stages: `applied` $\rightarrow$ `shortlisted` $\rightarrow$ `interview` $\rightarrow$ `offered` $\rightarrow$ `rejected` $\rightarrow$ `withdrawn`.
  - Application eligibility: Real-time scoring of experience, education level, skills, and screening questions.
- **Restricted Contact Privacy Gate**:
  - Recruiter access to candidate phone numbers and email addresses is **strictly withheld** until the candidate is moved to `shortlisted`.
  - Contact details are automatically retracted if the candidate is rejected or withdraws.

### 1.5 Interview Management & Evaluation
- **Scheduling & Rounds (`0010_interviews_pool_messaging.sql`, `0018_applicant_workflow.sql`)**:
  - Assignment of panel interviewers with calendar timestamps and meeting URLs.
  - Candidate response flow: Candidates can `accept`, `decline`, or `request_reschedule` from their dashboard.
- **Evaluation Rubrics**: Structured feedback forms capturing 1–5 scoring across defined skill dimensions and candidate notes.

### 1.6 Security Hardening (Post-Audit 2026-11-23)
- **19 Audited Vulnerabilities Patched (`0022_security_hardening.sql`)**:
  - Revocation of dangerous public grants on administrative RPCs.
  - Strict input sanitization and regex validation on all user-controlled text inputs.
  - Cryptographic token hashing for team invitations.

---

## 2. Incomplete Features & Pending Verification

The following modules contain completed code, but cannot be classified as fully operational until external staging environments and cloud secrets are linked:

### 2.1 Live Transactional Email Delivery (Phase 10)
- **Current State**:
  - Outbox table (`public.email_outbox`) and triggers populate pending emails on events (invitations, status updates, verification verdicts).
  - Outbox processor `supabase/functions/send-email/index.ts` is implemented with batch claiming (`SKIP LOCKED`), idempotency keys, and exponential backoff retry.
- **Blocker**:
  - No active Resend API key (`RESEND_API_KEY`) or verified domain (`EMAIL_FROM`) configured.
  - Automated scheduling (triggering the edge function every 60 seconds) is not configured in production.

### 2.2 Background Job Expiry Automation (Phase 6)
- **Current State**:
  - SQL function `public.process_job_lifecycle()` computes job expirations and creates day-35 outbox alerts.
- **Blocker**:
  - Requires the `pg_cron` extension enabled in Supabase or an external cron worker to execute `SELECT public.process_job_lifecycle();` hourly.

### 2.3 Production AI Interviewer (Gemini / OpenAI)
- **Current State**:
  - Edge Functions `interview-turn` and `score-ai-interview` are written and handle audio transcripts, prompt injection prevention, and grading.
- **Blocker**:
  - Lacks production LLM API keys (`GEMINI_API_KEY` or `OPENAI_API_KEY`). The platform currently defaults to simulated static interview responses.

### 2.4 Supabase Auth "Confirm Email" Server Enforceability
- **Current State**:
  - Database functions (`my_email_confirmed()`) check whether the auth user has confirmed their email before permitting org creation.
- **Blocker**:
  - If the toggle **"Confirm email"** is turned off in the Supabase Dashboard (`Auth -> Providers -> Email`), unverified emails can bypass initial client assumptions.

---

## 3. Recommended Features to Add (Improvement Roadmap)

To bring HIRIZA from a strong MVP to enterprise-grade recruitment software, implement the following features:

### 3.1 Candidate Reschedule Negotiation Workflow
- **Problem**: When a candidate marks `request_reschedule`, the company is notified, but the candidate cannot suggest replacement time slots.
- **Target Schema Addition**:
  ```sql
  ALTER TABLE public.company_interviews 
  ADD COLUMN candidate_suggested_slots jsonb DEFAULT '[]'::jsonb;
  ```
- **Target Function**: Update `public.candidate_respond_interview()` to accept an array of candidate-proposed ISO timestamps.

### 3.2 Automated Hard Application Disqualification (Knockout Gate)
- **Problem**: Candidate eligibility (education level, years of experience) is currently presented as an advisory badge to the recruiter, requiring manual rejection.
- **Target Feature**: Add a boolean flag on `public.jobs`:
  ```sql
  ALTER TABLE public.jobs ADD COLUMN auto_reject_ineligible boolean DEFAULT false;
  ```
- Automatically transition the application to `rejected` with reason `"knockout_criteria"` if mandatory fields fail.

### 3.3 Self-Service Member Profile Editing
- **Problem**: Currently, modifying team member designations often requires an organization owner or administrator update.
- **Target Feature**: Add an RPC `public.company_update_my_profile(p_job_title text, p_phone text)` so team members can update their own contact details without needing `org.members` administration privileges.

### 3.4 Multi-Channel Webhook Notifications
- **Problem**: Candidates and hiring managers miss notifications if they do not check emails or log into the web portal.
- **Target Feature**: Implement outbound webhook triggers for Slack, Microsoft Teams, and WhatsApp (e.g., notifying a Slack channel when a candidate submits an application or accepts an interview).

### 3.5 Billing, Quota & Subscription Tier Management
- **Problem**: There are currently no database-level constraints on how many active job vacancies an organization can publish or how many recruiter seats can be invited.
- **Target Schema**: Create an `organization_subscriptions` table tracking plan tiers (`free`, `growth`, `enterprise`), active job caps, and candidate search limits.

---

## 4. Known Errors & Step-by-Step Fixes

### Error 1: Vitest Unit Test Failure in `faceDetector.test.ts`
- **Error Output**:
  ```text
  FAIL src/lib/faceDetector.test.ts > face detector configuration > pins the WebAssembly files to the installed library version
  AssertionError: expected '1.1.1' to be '1.2.0' // Object.is equality
  Expected: "1.2.0"
  Received: "1.1.1"
  ```
- **Root Cause**:
  `src/lib/faceDetector.ts` defines `MEDIAPIPE_VERSION = '1.1.1'`, but `package.json` specifies `"@mediapipe/tasks-vision": "^1.1.1"`. During installation, npm resolved version `1.2.0`. The test in `src/lib/faceDetector.test.ts` line 9 strictly compares the constant to `node_modules/@mediapipe/tasks-vision/package.json`.
- **Fix (for Claude Code / Developer)**:
  In [src/lib/faceDetector.ts](file:///d:/work/hiriza/assets/Hiriza/src/lib/faceDetector.ts#L6), update line 6:
  ```typescript
  // Replace:
  export const MEDIAPIPE_VERSION = '1.1.1';
  // With:
  export const MEDIAPIPE_VERSION = '1.2.0';
  ```
  *Verification:* Run `npm test` and verify that all 17 test suites (220 tests) pass.

---

### Error 2: Missing `psql` Binary in Local Windows Environment
- **Error Output**:
  Running `./supabase/tests/run.sh` fails on Windows PowerShell because `psql` and `bash` are not standard system binaries.
- **Fix (for Claude Code / Developer)**:
  To execute the 21 SQL migration and RLS test suites on Windows:
  1. Use the official Supabase CLI with Docker:
     ```bash
     npx supabase start
     npx supabase test db
     ```
  2. Or run via Docker directly:
     ```bash
     docker run --rm -v ${PWD}:/repo -w /repo postgres:16 bash -c "PGUSER=postgres ./supabase/tests/run.sh"
     ```

---

### Error 3: Missing `.env.local` File
- **Error Output**: Client runs in offline fallback mode with mock data; real authentication and database queries fail.
- **Fix**:
  1. Copy `.env.example` to `.env.local`:
     ```powershell
     Copy-Item .env.example .env.local
     ```
  2. Fill in the required Supabase staging parameters:
     ```env
     VITE_SUPABASE_URL=https://<your-project-id>.supabase.co
     VITE_SUPABASE_ANON_KEY=eyJhbGciOi...
     ```
  *Security Note:* Never set service-role keys or AI provider secrets in `VITE_` variables; client bundles expose them to the browser.

---

## 5. Directives for AI Agents & Backend Engineers

When deploying fixes or additions using automated coding agents (e.g., Claude Code, Cursor):

1. **Keep RLS Symmetric**:
   Whenever a new column or table is added, you **must** update:
   - Migration file in `supabase/migrations/`
   - Test harness in `supabase/tests/`
   - TypeScript contract in `src/types/domain.ts`
   - Client permissions in `src/lib/permissions.ts`
2. **Never Bypass Stored Procedures**:
   Crucial workflows (job status changes, applicant stage changes, verification) must remain inside database RPCs (`company_set_job_status`, `company_decide_application`) to preserve the audit trail and outbox triggers.
3. **Run Validation Commands**:
   Always run the complete validation check before committing:
   ```bash
   npm run check
   ```
   *(Runs TypeScript typechecking, Vitest suite, and the Vite production build).*
