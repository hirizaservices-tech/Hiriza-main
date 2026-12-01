# HIRIZA — Integration Contract

The Company Side and the Candidate Side are two halves of **one** platform, on
one Supabase project, one authentication system and one database. This document
is the agreement between them. If you change anything described here, change it
on both sides in the same commit.

The rule that makes this work: **shared data lives in exactly one table, and the
two sides read it through different policies.** There is no second copy of a
candidate, no parallel job list, and no second application-status vocabulary.

---

## 1. Identity and roles

### Platform role — `public.user_roles.role` (`public.app_role`)

One role per account. Written only by trusted server-side code; the browser has
no write access to this table at all.

| Role | Who | Home |
|---|---|---|
| `student` | Job seeker / candidate | `/student` |
| `company` | Work account (employer) | `/company` |
| `interviewer` | Hiriza panel interviewer | `/interviewer` |
| `startup` | Startup account | `/startup` |
| `admin` | Hiriza administrator | `/admin` |

### Account status — `public.profiles.account_status`

`active` · `pending` · `suspended` · `deactivated`

### Account kind — `public.profiles.account_kind` (new in 0008)

`personal` · `work`. Recorded at registration **for reporting only**. It confers
no privilege whatsoever.

### Registration contract

`public.handle_new_user()` runs on `auth.users` insert and reads exactly two keys
from `raw_user_meta_data`: `account_kind` and `full_name`. **It never reads a
role.** A signup that asks for `"account_kind": "admin"` gets a company account,
nothing more. Tested in `supabase/tests/08_organization_tests.sql` (T81).

| Signup | Role | Status | Result |
|---|---|---|---|
| no metadata, or `account_kind: personal` | `student` | `active` | Candidate Side works immediately. **Unchanged from before 0008.** |
| `account_kind: work` | `company` | `pending` | Can sign in, create an organization, submit verification. **Nothing else.** |

> **Email verification alone grants no company privilege.** A work account stays
> `pending`, and powerless, until an administrator approves its business through
> `admin_review_organization()`.

---

## 2. Organization membership — the real authorization boundary

A work account's access is decided by its **membership of an organization**,
never by the `company` role claim.

```
auth.users ──1:1──> profiles ──1:N──> organization_members ──N:1──> organizations
                                            │
                                            └── role: org_role
```

### Organization roles — `public.org_role`

`owner` · `company_admin` · `recruiter` · `hiring_manager` · `interviewer` · `analyst`

### Capability matrix

One definition, in three places that are each tested against the same written
expectations:

| Where | What it is for |
|---|---|
| `public.org_role_can(org_role, text)` in migration 0008 | **The authority.** Every RLS policy and write function reads it. |
| `src/lib/permissions.ts` | Decides what the interface shows. Decides nothing else. |
| `supabase/tests/08_organization_tests.sql` (T94) and `src/lib/permissions.test.ts` | Pin both copies to the same table. |

| Capability | owner | company_admin | recruiter | hiring_manager | interviewer | analyst |
|---|:-:|:-:|:-:|:-:|:-:|:-:|
| `org.delete`, `org.transfer` | ✔ | | | | | |
| `org.profile`, `org.members`, `org.settings`, `audit.view` | ✔ | ✔ | | | | |
| `job.write`, `job.publish` | ✔ | ✔ | ✔ | | | |
| `candidate.search` | ✔ | ✔ | ✔ | | | |
| `applicant.view`, `applicant.decide`, `pool.write` | ✔ | ✔ | ✔ | ✔ | | |
| `interview.manage`, `evaluation.read.all`, `message.send` | ✔ | ✔ | ✔ | ✔ | | |
| `interview.evaluate` | ✔ | ✔ | ✔ | ✔ | ✔ | |
| `analytics.view` | ✔ | ✔ | ✔ | ✔ | | ✔ |

Two capabilities need **verification as well as the role**, re-checked
server-side every time:

* `job.publish` → `company_set_job_status(..., 'published')` requires
  `is_org_verified(org)`.
* `candidate.search` → `company_search_candidates()` and
  `company_get_candidate()` both require `is_org_verified(org)`.

### Helper functions (all `SECURITY DEFINER`)

| Function | Answers |
|---|---|
| `is_work_account()` | May this account finish onboarding? Grants no data access. |
| `is_active_company_user()` | Active company account? |
| `org_role_of(org)` | The caller's active role in one organization, or null. |
| `is_org_member(org)` | Is the caller an active member? |
| `is_org_verified(org)` | Is the business approved? |
| `org_can(org, capability)` | Role check, used by policies and functions. |
| `require_org_capability(org, capability)` | Raises `GZ001` with a readable message. |
| `candidate_is_discoverable(candidate)` | The consent gate. See §5. |

---

## 3. Jobs — one table, two audiences

`public.jobs`, status `public.job_status`: `draft` · `pending_review` · `rejected` · `published` · `paused` · `expired` · `closed` (0016/0017)

```
company writes  →  company_upsert_job() / company_set_job_status()
                        │
                        ▼
                   public.jobs
                        │
candidate reads ←  search_jobs() / get_job()
```

A vacancy is discoverable **only** when `status = 'published'` **and**
`expires_at > now()` (`job_is_live()`) **and** its organization is `verified`
**and** the deadline has not passed. Pausing it removes it from discovery in the
same instant.

Since 0017 companies cannot publish directly: `company_submit_job()` puts a
vacancy in `pending_review`; an administrator's `admin_review_job()` approves it
(live for 45 days) or sends it back to `rejected` with a note. A material edit to
a live vacancy returns it to review. `company_renew_job()` adds 45 days.
`get_job()` honours the organization's privacy settings (0020) for candidates.

| Who | Sees |
|---|---|
| Anyone, signed in or not | Published vacancies from verified employers |
| The owning team | All of its own vacancies, any status |
| A candidate who already applied | The advert for their own application, whatever its status |

That last row matters: pausing a vacancy must not hide the advert from the
people already in its pipeline. Tested at T135b.

Shared enums: `employment_type`, `work_arrangement`, `experience_level`,
`screening_answer_kind`.

---

## 4. Applications — the shared pipeline

`public.applications`, status `public.application_status`:

```
submitted → in_review → shortlisted → interview → offer → hired
                                                        ↘ rejected   (always available)
                                                        ↘ withdrawn  (candidate only)
```

**One enum for both sides.** The company sets it, the candidate reads it.

### Allowed transitions — `public.application_transition_allowed(from, to, side)`

Mirrored in `applicationTransitionAllowed()` in `src/types/domain.ts`, and the
same table is asserted from both sides (SQL T124, TypeScript
`companyValidation.test.ts`).

* **Candidate:** `withdrawn` only, and only while the application is live.
* **Company:** no stage skipping; `rejected` always available; a rejected
  application may be reopened to `in_review` or `shortlisted`; `hired` and
  `withdrawn` are final.

### Who sees what on one application

| Field | Company | Candidate |
|---|:-:|:-:|
| `status`, `applied_at`, `status_changed_at` | ✔ | ✔ |
| `cover_note`, screening answers, resume | ✔ | ✔ (their own) |
| `candidate_message` | ✔ | ✔ — this is the field for talking to them |
| `internal_rating`, `rejection_reason` | ✔ | ✖ |
| `application_notes` | ✔ | ✖ |
| `application_status_history` | ✔ | ✔ (their own) |

### Writes

| Function | Side | Notes |
|---|---|---|
| `apply_to_job(job, cover_note, answers)` | candidate | Checks open, verified, deadline, not-already-applied, resume present, required answers. Snapshots `resume_path`. A failed knockout answer rejects immediately with a reason. |
| `withdraw_application(app, reason)` | candidate | Own application only. |
| `company_set_application_status(app, status, note, candidate_message)` | company | Needs `applicant.decide`; rejection needs a reason; writes history and audit. |
| `company_bulk_set_status(apps[], status, note)` | company | Per-row; rows that cannot move are **reported**, not silently skipped. |

---

## 5. Candidate discovery — the consent gate

> A company may see a candidate's details in **exactly two** situations.
>
> 1. **The candidate applied to one of its vacancies.** Applying is consent for
>    that employer to read that application.
> 2. **The candidate turned employer visibility on** and is discoverable.
>
> Outside those two, a company gets nothing. Not even a name.

`public.candidate_is_discoverable(candidate)` is **true only when all** of:

1. the newest row in `employer_visibility_consents` has `granted = true`;
2. the account is an active `student`;
3. a career track is chosen;
4. at least one **real** (`is_demo = false`) assessment result exists.

Every path that reaches a candidate the organization has no application from goes
through this one function, so **withdrawing consent takes effect everywhere at
once** (T155).

### What discovery releases, and what it does not

| | Discovery | After they apply |
|---|:-:|:-:|
| Name, headline, education, skills, scores | ✔ | ✔ |
| Projects, experience, profile links | ✔ | ✔ |
| **Email and phone** | ✖ | ✔ once **shortlisted** (0018) |
| **Resume** | ✖ (unless shortlisted, see below) | ✔ |

`company_get_candidate()`, `company_get_application()` and
`company_list_applications()` release email and phone only through
`candidate_contact_released(org, candidate)`: the organization is verified and an
application from the candidate is at `shortlisted`, `interview`, `offer` or
`hired`. Rejection or withdrawal withholds them again. Each returns
`contact_released` so the interface can say plainly why they are missing.

### Resume access

`public.resume_access_reason(org, candidate)` returns the grounds, or null:

* `application` — they applied to this organization.
* `talent_pool` — they are on its shortlist **and** still discoverable **and**
  the organization is verified **and** the caller has `candidate.search`.
* otherwise null.

`company_request_resume()` authorizes **and writes `document_access_log`** before
any URL exists. So a refused access is never logged as a success, and an access
that happens is always logged — and `my_discovery_status()` shows the candidate
exactly who opened their resume and why.

---

## 6. Interviews

`public.company_interviews` is an employer-scheduled meeting for one
application. It is **separate from** the AI interview assessments in migrations
0003/0006, which remain a Hiriza assessment.

| Role | Sees |
|---|---|
| `interview.manage` holders | The whole organization's calendar |
| `interviewer` | **Only the rounds they are assigned to** |
| The candidate | Time, format, link, address, instructions, cancellation reason |
| The candidate | **Never** an evaluation or an internal note |

Evaluations (`interview_evaluations`): one per interviewer per interview. An
interviewer reads **only their own** unless their role holds
`evaluation.read.all`, so assessments stay independent (T150).

Scheduling an interview also moves the application to `interview` when that
transition is legal, so the calendar and the pipeline cannot disagree.

---

## 7. Messaging and notifications

`conversations` + `messages`. A conversation can only be opened with someone the
organization has grounds to contact (applied, or discoverable), so this is not a
cold-outreach channel into the candidate pool.

**Notifications are never written by a client.** Every row in
`public.notifications` comes from a trigger on the row that actually changed:

| Trigger on | Notifies |
|---|---|
| `applications` insert | The employing team (`applicant.view` holders) |
| `applications` status update | The candidate, in their own words |
| `company_interviews` insert/update | The candidate and the assigned interviewers |
| `interview_assignments` insert | The newly assigned interviewer |
| `messages` insert | The other side |
| `organizations.verification_status` update | The whole team |
| `interview_evaluations.submitted_at` | `evaluation.read.all` holders |

A notification therefore cannot exist without a real event behind it.

---

## 8. Error convention

Database functions raise **SQLSTATE `GZ001`** for messages written for the
person, which the client is safe to display verbatim. `rpcMessage()` in
`src/company/useRpc.ts` shows `GZ001` text as-is, turns `42501` into a generic
permission message, and replaces anything else with a neutral sentence rather
than leaking a Postgres string.

---

## 9. Storage buckets

| Bucket | Private | Layout | Who may read |
|---|:-:|---|---|
| `resumes` | ✔ | `<candidate_id>/…` | The candidate; an organization with `resume_access_reason` grounds |
| `avatars` | ✔ | `<user_id>/…` | The owner |
| `org-logos` | ✔ | `<org_id>/…` | Members of that organization |
| `org-documents` | ✔ | `<org_id>/…` | That organization's `org.profile` holders, and administrators |

---

## 10. Changing the shared schema

1. Add a **new, versioned** migration. Never edit an applied one.
2. Keep it backward compatible. Existing Candidate Side behaviour must not
   change; `supabase/tests/01`–`07` exist to prove that and must still pass.
3. Update `src/types/domain.ts` in the same change, so TypeScript points at
   every call site that needs attention.
4. Add executable tests for any new policy or permission boundary.
5. Run `./supabase/tests/run.sh` and `npm run check`.

### Never

* Trust a role, an organization id or a capability sent by the browser.
* Put the service-role key anywhere a `VITE_` variable can reach.
* Create a second candidate table, a second job list, or a second status enum.
* Let a client write to `notifications`, `audit_logs`, `application_status_history`
  or `user_roles`.


---

## 11. Additions in 0018–0021 (Company Side phases 7–10)

| Function | Caller | Purpose |
|---|---|---|
| `candidate_respond_interview(interview, response, note)` | candidate | `accepted` / `declined` / `reschedule_requested` (note required for the last two). Moving the interview resets it to `pending`. |
| `my_interviews()` | candidate | Now also returns `candidate_response*` and `can_respond`. |
| `company_list_interviews(...)` | company | Now also returns `candidate_response*`. |
| `company_get_application(app)` | company | Adds `eligibility` (advisory) and `interviews`. |
| `org_resend_invitation(inv)`, `org_list_invitations(org, include_closed)`, `org_leave_organization(org)` | company | Team management (0019). Only the owner manages company admins (`can_manage_role`). |
| `company_get_settings(org)`, `company_update_settings(org, patch)` | company | Preferences and privacy controls (0020). |
| `my_notification_preferences()`, `set_my_notification_preference(category, in_app, email)` | any signed-in user | Personal switches; `security` and `account` are locked on. |
| `company_create_account_request`, `company_cancel_account_request`, `company_list_account_requests` | company | Requests handled by Hiriza. |
| `admin_list_account_requests`, `admin_update_account_request` | admin | |
| `my_account_overview()` | any signed-in user | Own account facts. |
| `admin_email_outbox_summary()`, `admin_retry_email(id)` | admin | Email delivery health (0021). |
| `email_claim_batch`, `email_mark_sent`, `email_mark_failed` | **service role only** | Used by the `send-email` Edge Function. |

`push_notification()` (internal) honours in-app preferences and, for company
members, queues the email copy. Job-seeker accounts receive no new emails.

---

## 12. Table API exposure (0022)

The Data API exposes only these columns, to everyone RLS lets see the row:

| Table | Not exposed (use the RPC) |
|---|---|
| `jobs` | `salary_min`, `salary_max`, `created_by`, `hiring_manager_id`, `risk_flags`, review/approval columns, `renewal_count` → `get_job()` (team block), `company_list_jobs()` |
| `organizations` | contact, tax and registration numbers, legal name, registered address, verification note/reviewer, `website_url`, `company_size` → `company_get_profile()`, `get_job()` |
| `applications` | `internal_rating`, `rejection_reason` → `company_get_application()` |
| `application_status_history` | `note`, `changed_by` → `company_get_application()`, `my_applications()` |
| `company_interviews` | `internal_note`, `created_by` → `company_list_interviews()` |
| `verification_submissions` | `snapshot`, `signals`, `decided_by` → `company_verification_history()`, `admin_get_organization_review()` |
| `job_screening_questions` | not readable by visitors or candidates → `get_job()` |

Selecting an excluded column fails with `permission denied` rather than returning null.

---

## 13. Additions in 0024–0027

| Function | Caller | Change |
|---|---|---|
| `candidate_respond_interview(interview, response, note, slots timestamptz[] default null)` | candidate | 4th argument replaces the 3-argument version. Up to 3 slots, ≥1 h ahead, ≤60 days. For `reschedule_requested`, a note **or** a slot is required; `declined` still needs a note. |
| `my_interviews()`, `company_list_interviews(...)`, `company_get_application()` | both | add `candidate_suggested_slots`. |
| `company_upsert_job()` | company | accepts `auto_reject_ineligible` (boolean). `get_job()` returns it in the team block. Not a material edit. |
| `apply_to_job()` | candidate | rejects at once when the vacancy has `auto_reject_ineligible` and experience or education is definitely `not_met`; sets `candidate_message`. |
| `company_list_webhooks`, `company_save_webhook`, `company_delete_webhook`, `company_test_webhook`, `company_rotate_webhook_secret` | company, `org.settings` | team-chat destinations. URLs are never returned. |
| `webhook_claim_batch`, `webhook_mark_sent`, `webhook_mark_failed` | **service role only** | used by `send-webhooks`. |

Webhook payloads never include candidate personal data.
