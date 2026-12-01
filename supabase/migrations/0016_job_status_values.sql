-- Hiriza Company Side, Phase 6 (part 1 of 2): new enum values.
--
-- Kept in its own migration on purpose. PostgreSQL does not allow a value added
-- with ALTER TYPE ... ADD VALUE to be USED in the same transaction, and Supabase
-- runs each migration file in one transaction. Migration 0017 uses these values.

-- Job lifecycle: draft -> pending_review -> published -> paused/expired -> closed,
-- with rejected as the moderator's "send back" outcome.
alter type public.job_status add value if not exists 'pending_review' after 'draft';
alter type public.job_status add value if not exists 'rejected' after 'pending_review';
alter type public.job_status add value if not exists 'expired' after 'closed';

-- Notifications for moderation, expiry, security and account requests (Phases 6, 9, 10).
alter type public.notification_kind add value if not exists 'job_submitted';
alter type public.notification_kind add value if not exists 'job_approved';
alter type public.notification_kind add value if not exists 'job_rejected';
alter type public.notification_kind add value if not exists 'job_expiring';
alter type public.notification_kind add value if not exists 'job_expired';
alter type public.notification_kind add value if not exists 'job_closed';
alter type public.notification_kind add value if not exists 'security_alert';
alter type public.notification_kind add value if not exists 'account_request';
alter type public.notification_kind add value if not exists 'interview_response';
