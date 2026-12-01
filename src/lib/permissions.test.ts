import { describe, expect, it } from 'vitest';
import {
  CAPABILITY_MATRIX,
  canManageRole,
  canPublish,
  canSearchCandidates,
  capabilitiesOf,
  roleCan,
  type Capability,
} from './permissions';
import { ORG_ROLE_ORDER, type OrgRole } from '../types/domain';

/**
 * These expectations are written out longhand, straight from the specification,
 * rather than derived from CAPABILITY_MATRIX. A test that recomputed the matrix
 * from itself would pass no matter what the matrix said.
 *
 * The same table is asserted against the database in
 * supabase/tests/08_organization_tests.sql (T94), so the SQL and the TypeScript
 * are both pinned to this one source of truth.
 */
const EXPECTED: Record<Capability, OrgRole[]> = {
  'org.delete': ['owner'],
  'org.transfer': ['owner'],
  'org.profile': ['owner', 'company_admin'],
  'org.members': ['owner', 'company_admin'],
  'org.settings': ['owner', 'company_admin'],
  'audit.view': ['owner', 'company_admin'],
  'job.write': ['owner', 'company_admin', 'recruiter'],
  'job.publish': ['owner', 'company_admin', 'recruiter'],
  'applicant.view': ['owner', 'company_admin', 'recruiter', 'hiring_manager'],
  'applicant.decide': ['owner', 'company_admin', 'recruiter', 'hiring_manager'],
  'candidate.search': ['owner', 'company_admin', 'recruiter'],
  'pool.write': ['owner', 'company_admin', 'recruiter', 'hiring_manager'],
  'interview.manage': ['owner', 'company_admin', 'recruiter', 'hiring_manager'],
  'interview.evaluate': ['owner', 'company_admin', 'recruiter', 'hiring_manager', 'interviewer'],
  'evaluation.read.all': ['owner', 'company_admin', 'recruiter', 'hiring_manager'],
  'message.send': ['owner', 'company_admin', 'recruiter', 'hiring_manager'],
  'analytics.view': ['owner', 'company_admin', 'recruiter', 'hiring_manager', 'analyst'],
};

describe('organization capability matrix', () => {
  it('grants exactly the roles the specification lists, and no others', () => {
    for (const capability of Object.keys(EXPECTED) as Capability[]) {
      for (const role of ORG_ROLE_ORDER) {
        const expected = EXPECTED[capability].includes(role);
        expect(roleCan(role, capability), `${role} / ${capability}`).toBe(expected);
      }
    }
  });

  it('covers every capability, with no extras', () => {
    expect(Object.keys(CAPABILITY_MATRIX).sort()).toEqual(Object.keys(EXPECTED).sort());
  });

  it('grants nothing to a missing role', () => {
    for (const capability of Object.keys(EXPECTED) as Capability[]) {
      expect(roleCan(null, capability)).toBe(false);
      expect(roleCan(undefined, capability)).toBe(false);
    }
  });

  it('grants nothing for an unknown capability', () => {
    expect(roleCan('owner', 'totally.made.up' as Capability)).toBe(false);
  });
});

describe('role boundaries that matter most', () => {
  it('keeps an analyst away from every candidate detail', () => {
    expect(roleCan('analyst', 'analytics.view')).toBe(true);
    expect(roleCan('analyst', 'applicant.view')).toBe(false);
    expect(roleCan('analyst', 'candidate.search')).toBe(false);
    expect(roleCan('analyst', 'message.send')).toBe(false);
    expect(roleCan('analyst', 'pool.write')).toBe(false);
    expect(roleCan('analyst', 'interview.evaluate')).toBe(false);
  });

  it('limits an interviewer to evaluating, with no pipeline and no colleagues’ notes', () => {
    expect(roleCan('interviewer', 'interview.evaluate')).toBe(true);
    expect(roleCan('interviewer', 'evaluation.read.all')).toBe(false);
    expect(roleCan('interviewer', 'interview.manage')).toBe(false);
    expect(roleCan('interviewer', 'applicant.view')).toBe(false);
    expect(roleCan('interviewer', 'analytics.view')).toBe(false);
    expect(roleCan('interviewer', 'job.write')).toBe(false);
  });

  it('stops a hiring manager writing vacancies or managing the team', () => {
    expect(roleCan('hiring_manager', 'applicant.decide')).toBe(true);
    expect(roleCan('hiring_manager', 'interview.manage')).toBe(true);
    expect(roleCan('hiring_manager', 'job.write')).toBe(false);
    expect(roleCan('hiring_manager', 'candidate.search')).toBe(false);
    expect(roleCan('hiring_manager', 'org.members')).toBe(false);
  });

  it('stops a recruiter managing the team or the organization', () => {
    expect(roleCan('recruiter', 'job.write')).toBe(true);
    expect(roleCan('recruiter', 'candidate.search')).toBe(true);
    expect(roleCan('recruiter', 'org.members')).toBe(false);
    expect(roleCan('recruiter', 'org.profile')).toBe(false);
    expect(roleCan('recruiter', 'audit.view')).toBe(false);
  });

  it('reserves deletion and ownership transfer for the owner alone', () => {
    expect(roleCan('owner', 'org.delete')).toBe(true);
    expect(roleCan('company_admin', 'org.delete')).toBe(false);
    expect(roleCan('company_admin', 'org.transfer')).toBe(false);
  });
});

describe('verification gates', () => {
  it('blocks publishing until the organization is verified, whatever the role', () => {
    expect(canPublish('owner', false)).toBe(false);
    expect(canPublish('recruiter', false)).toBe(false);
    expect(canPublish('owner', true)).toBe(true);
    expect(canPublish('recruiter', true)).toBe(true);
    // Verification alone is not enough either.
    expect(canPublish('analyst', true)).toBe(false);
    expect(canPublish('interviewer', true)).toBe(false);
    expect(canPublish(null, true)).toBe(false);
  });

  it('blocks candidate search until the organization is verified', () => {
    expect(canSearchCandidates('recruiter', false)).toBe(false);
    expect(canSearchCandidates('recruiter', true)).toBe(true);
    expect(canSearchCandidates('hiring_manager', true)).toBe(false);
    expect(canSearchCandidates('analyst', true)).toBe(false);
  });
});

describe('capabilitiesOf', () => {
  it('gives the owner everything', () => {
    expect(capabilitiesOf('owner').sort()).toEqual(Object.keys(EXPECTED).sort());
  });

  it('gives an analyst exactly one capability', () => {
    expect(capabilitiesOf('analyst')).toEqual(['analytics.view']);
  });

  it('gives an interviewer exactly one capability', () => {
    expect(capabilitiesOf('interviewer')).toEqual(['interview.evaluate']);
  });
});

describe('canManageRole', () => {
  it('lets only the owner manage company admins', () => {
    expect(canManageRole('owner', 'company_admin')).toBe(true);
    expect(canManageRole('company_admin', 'company_admin')).toBe(false);
    expect(canManageRole('company_admin', 'owner')).toBe(false);
  });

  it('lets a company admin manage the narrower roles', () => {
    expect(canManageRole('company_admin', 'recruiter')).toBe(true);
    expect(canManageRole('company_admin', 'analyst')).toBe(true);
  });

  it('refuses roles without team management', () => {
    expect(canManageRole('recruiter', 'analyst')).toBe(false);
    expect(canManageRole(null, 'analyst')).toBe(false);
  });
});
