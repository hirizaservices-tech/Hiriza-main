/**
 * The organization capability matrix, mirrored from public.org_role_can() in
 * supabase/migrations/0008_organizations.sql.
 *
 * THIS FILE DECIDES WHAT THE UI SHOWS. IT DECIDES NOTHING ELSE.
 *
 * Every privileged read and write is independently checked server-side, by the
 * same matrix, inside a SECURITY DEFINER function or a Row Level Security
 * policy. Hiding a button is a courtesy to the user, not a security control: a
 * tampered client that calls the function anyway is refused by the database.
 *
 * permissions.test.ts asserts this table matches the SQL one row for row, so
 * the two cannot quietly diverge.
 */
import type { OrgRole } from '../types/domain';

export type Capability =
  /** Delete the organization. */
  | 'org.delete'
  /** Transfer ownership to another member. */
  | 'org.transfer'
  /** Edit the public organization profile and submit business verification. */
  | 'org.profile'
  /** Invite, re-role, suspend and remove members. */
  | 'org.members'
  /** Change organization preferences. */
  | 'org.settings'
  /** Read the organization's own audit trail. */
  | 'audit.view'
  /** Create, edit, duplicate and close vacancies. */
  | 'job.write'
  /** Publish a vacancy. Also requires a VERIFIED organization, checked server-side. */
  | 'job.publish'
  /** See applications, resumes and screening answers. */
  | 'applicant.view'
  /** Move an application through the pipeline. */
  | 'applicant.decide'
  /** Search discoverable candidates. Also requires a VERIFIED organization. */
  | 'candidate.search'
  /** Save candidates to a shortlist. */
  | 'pool.write'
  /** Schedule, reschedule, cancel and assign interviews. */
  | 'interview.manage'
  /** Write an evaluation for an interview you are assigned to. */
  | 'interview.evaluate'
  /** Read evaluations written by other people. */
  | 'evaluation.read.all'
  /** Message candidates. */
  | 'message.send'
  /** Read reports and hiring numbers. */
  | 'analytics.view';

const OWNER_ONLY: readonly OrgRole[] = ['owner'];
const ADMINS: readonly OrgRole[] = ['owner', 'company_admin'];
const RECRUITERS: readonly OrgRole[] = ['owner', 'company_admin', 'recruiter'];
const PIPELINE: readonly OrgRole[] = ['owner', 'company_admin', 'recruiter', 'hiring_manager'];
const EVALUATORS: readonly OrgRole[] = [
  'owner',
  'company_admin',
  'recruiter',
  'hiring_manager',
  'interviewer',
];
const REPORT_READERS: readonly OrgRole[] = [
  'owner',
  'company_admin',
  'recruiter',
  'hiring_manager',
  'analyst',
];

/** Must stay identical to the CASE expression in public.org_role_can(). */
export const CAPABILITY_MATRIX: Record<Capability, readonly OrgRole[]> = {
  'org.delete': OWNER_ONLY,
  'org.transfer': OWNER_ONLY,
  'org.profile': ADMINS,
  'org.members': ADMINS,
  'org.settings': ADMINS,
  'audit.view': ADMINS,
  'job.write': RECRUITERS,
  'job.publish': RECRUITERS,
  'applicant.view': PIPELINE,
  'applicant.decide': PIPELINE,
  'candidate.search': RECRUITERS,
  'pool.write': PIPELINE,
  'interview.manage': PIPELINE,
  'interview.evaluate': EVALUATORS,
  'evaluation.read.all': PIPELINE,
  'message.send': PIPELINE,
  'analytics.view': REPORT_READERS,
};

/** Does this organization role hold this capability? */
export function roleCan(role: OrgRole | null | undefined, capability: Capability): boolean {
  if (!role) return false;
  const allowed = CAPABILITY_MATRIX[capability];
  return allowed ? allowed.includes(role) : false;
}

/** Every capability a role holds, for the role explainer on the team page. */
export function capabilitiesOf(role: OrgRole): Capability[] {
  return (Object.keys(CAPABILITY_MATRIX) as Capability[]).filter((c) => roleCan(role, c));
}

/**
 * Publishing a vacancy and searching candidates need a verified organization as
 * well as the capability. Both conditions are re-checked server-side.
 */
export function canPublish(role: OrgRole | null, verified: boolean): boolean {
  return roleCan(role, 'job.publish') && verified;
}

export function canSearchCandidates(role: OrgRole | null, verified: boolean): boolean {
  return roleCan(role, 'candidate.search') && verified;
}

/**
 * Mirrors can_manage_role() (migration 0019): company admins and the owner are
 * managed by the owner only. Anyone with org.members manages the other roles.
 */
export function canManageRole(myRole: OrgRole | null | undefined, target: OrgRole): boolean {
  if (!roleCan(myRole, 'org.members')) return false;
  if (target === 'owner' || target === 'company_admin') return myRole === 'owner';
  return true;
}
