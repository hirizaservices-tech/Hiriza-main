import { describe, expect, it } from 'vitest';
import {
  deadlineIsPublishable,
  interviewSchema,
  isFreeEmailDomain,
  inviteSchema,
  jobDraftSchema,
  evaluationSchema,
  companyVerificationProfileSchema,
  organizationProfileSchema,
  parseSkills,
  parseAdditionalLocations,
  screeningSetSchema,
  screeningQuestionSchema,
  validateDocumentFile,
  validateLogoFile,
  workSignUpSchema,
  rejectionSchema,
} from './companyValidation';
import { applicationTransitionAllowed } from '../types/domain';

const baseJob = {
  title: 'Graduate Software Engineer',
  description: 'Join the platform team and help build our robotics control plane from scratch.',
  employmentType: 'full_time' as const,
  workArrangement: 'hybrid' as const,
  experienceLevel: 'entry' as const,
  locationCity: 'Pune',
  locationCountry: 'India',
  salaryIsPublic: true,
  openings: 3,
  skills: ['Python'],
  additionalLocations: [],
};

describe('work account registration', () => {
  it('accepts a complete form', () => {
    const r = workSignUpSchema.safeParse({
      fullName: 'Ava Owner',
      organizationName: 'Acme Robotics',
      designation: 'Head of Talent',
      contactPhone: '+919876543210',
      workEmail: 'Ava@Acme.TEST',
      password: 'strongpass1',
      acceptedTerms: true,
    });
    expect(r.success).toBe(true);
    if (r.success) expect(r.data.workEmail).toBe('ava@acme.test');
  });

  it('requires the terms to be accepted', () => {
    const r = workSignUpSchema.safeParse({
      fullName: 'Ava Owner',
      organizationName: 'Acme Robotics',
      designation: 'Head of Talent',
      contactPhone: '+919876543210',
      workEmail: 'ava@acme.test',
      password: 'strongpass1',
      acceptedTerms: false,
    });
    expect(r.success).toBe(false);
  });

  it('rejects a password with no digit', () => {
    const r = workSignUpSchema.safeParse({
      fullName: 'Ava Owner',
      organizationName: 'Acme Robotics',
      designation: 'Head of Talent',
      contactPhone: '+919876543210',
      workEmail: 'ava@acme.test',
      password: 'onlyletters',
      acceptedTerms: true,
    });
    expect(r.success).toBe(false);
  });

  it('requires a designation for a work account', () => {
    const r = workSignUpSchema.safeParse({
      fullName: 'Ava Owner',
      organizationName: 'Acme Robotics',
      designation: '',
      contactPhone: '+919876543210',
      workEmail: 'ava@acme.test',
      password: 'strongpass1',
      acceptedTerms: true,
    });
    expect(r.success).toBe(false);
  });

  it('requires a valid international phone number', () => {
    const base = {
      fullName: 'Ava Owner',
      organizationName: 'Acme Robotics',
      designation: 'Head of Talent',
      contactPhone: '+919876543210',
      workEmail: 'ava@acme.test',
      password: 'strongpass1',
      acceptedTerms: true,
    };
    expect(workSignUpSchema.safeParse({ ...base, contactPhone: '' }).success).toBe(false);
    expect(workSignUpSchema.safeParse({ ...base, contactPhone: '+919876543210' }).success).toBe(true);
    expect(workSignUpSchema.safeParse({ ...base, contactPhone: '+91 98765 43210' }).success).toBe(false);
    expect(workSignUpSchema.safeParse({ ...base, contactPhone: 'call me' }).success).toBe(false);
  });

  it('flags a free mailbox as advisory only, never as an error', () => {
    expect(isFreeEmailDomain('someone@gmail.com')).toBe(true);
    expect(isFreeEmailDomain('someone@ACME.test')).toBe(false);
    expect(isFreeEmailDomain('not-an-email')).toBe(false);
    // It is advice, not validation: the form still parses.
    const r = workSignUpSchema.safeParse({
      fullName: 'Ava Owner',
      organizationName: 'Acme Robotics',
      designation: 'Head of Talent',
      contactPhone: '+919876543210',
      workEmail: 'ava@gmail.com',
      password: 'strongpass1',
      acceptedTerms: true,
    });
    expect(r.success).toBe(true);
  });
});

describe('organization profile', () => {
  it('accepts a minimal profile', () => {
    expect(organizationProfileSchema.safeParse({ name: 'Acme Robotics' }).success).toBe(true);
  });

  it('rejects a website without a scheme', () => {
    const r = organizationProfileSchema.safeParse({ name: 'Acme', websiteUrl: 'acme.test' });
    expect(r.success).toBe(false);
  });

  it('accepts an empty website, because it is optional until verification', () => {
    expect(organizationProfileSchema.safeParse({ name: 'Acme', websiteUrl: '' }).success).toBe(true);
  });

  it('rejects a founding year in the future', () => {
    const next = new Date().getFullYear() + 1;
    expect(organizationProfileSchema.safeParse({ name: 'Acme', foundedYear: next }).success).toBe(false);
  });
});

describe('company verification profile requirements', () => {
  const complete = {
    industry: 'Software',
    companySize: '1-10',
    foundedYear: 2020,
    websiteUrl: 'https://example.in',
    linkedinUrl: 'https://www.linkedin.com/company/example',
    businessIdType: 'udyam',
    registrationNumber: 'UDYAM-GJ-01-0000001',
    registeredAddressLine1: '12 SG Highway',
    registeredCity: 'Ahmedabad',
    registeredState: 'Gujarat',
    registeredPostalCode: '380015',
  } as const;

  it('accepts a complete India company verification profile', () => {
    expect(companyVerificationProfileSchema.safeParse(complete).success).toBe(true);
  });

  it('rejects a missing LinkedIn page', () => {
    expect(companyVerificationProfileSchema.safeParse({ ...complete, linkedinUrl: '' }).success).toBe(false);
  });

  it('rejects PAN as the required company identifier', () => {
    expect(companyVerificationProfileSchema.safeParse({ ...complete, businessIdType: 'pan' }).success).toBe(false);
  });

  it('rejects an invalid postal code', () => {
    expect(companyVerificationProfileSchema.safeParse({ ...complete, registeredPostalCode: '!!' }).success).toBe(false);
  });

  it('rejects a future founding year', () => {
    expect(companyVerificationProfileSchema.safeParse({ ...complete, foundedYear: new Date().getFullYear() + 1 }).success).toBe(false);
  });
});

describe('job draft', () => {
  it('accepts a complete draft', () => {
    expect(jobDraftSchema.safeParse(baseJob).success).toBe(true);
  });

  it('rejects a description that is too thin to be useful', () => {
    const r = jobDraftSchema.safeParse({ ...baseJob, description: 'Too short.' });
    expect(r.success).toBe(false);
  });

  it('rejects a salary range that runs backwards', () => {
    const r = jobDraftSchema.safeParse({ ...baseJob, salaryMin: 1_400_000, salaryMax: 900_000 });
    expect(r.success).toBe(false);
    if (!r.success) expect(r.error.issues[0].path).toEqual(['salaryMax']);
  });

  it('accepts a range the right way round, and one with no top', () => {
    expect(jobDraftSchema.safeParse({ ...baseJob, salaryMin: 900_000, salaryMax: 1_400_000 }).success).toBe(true);
    expect(jobDraftSchema.safeParse({ ...baseJob, salaryMin: 900_000, salaryMax: null }).success).toBe(true);
  });

  it('requires a city unless the role is remote', () => {
    expect(jobDraftSchema.safeParse({ ...baseJob, locationCity: '' }).success).toBe(false);
    expect(
      jobDraftSchema.safeParse({ ...baseJob, locationCity: '', workArrangement: 'remote' }).success,
    ).toBe(true);
  });

  it('rejects a bad currency code but accepts an empty one', () => {
    expect(jobDraftSchema.safeParse({ ...baseJob, salaryCurrency: 'Rupees' }).success).toBe(false);
    expect(jobDraftSchema.safeParse({ ...baseJob, salaryCurrency: 'inr' }).success).toBe(true);
    expect(jobDraftSchema.safeParse({ ...baseJob, salaryCurrency: '' }).success).toBe(true);
  });

  it('caps the skill list at 30', () => {
    const many = Array.from({ length: 31 }, (_, i) => `Skill ${i}`);
    expect(jobDraftSchema.safeParse({ ...baseJob, skills: many }).success).toBe(false);
  });

  it('requires at least one opening', () => {
    expect(jobDraftSchema.safeParse({ ...baseJob, openings: 0 }).success).toBe(false);
  });

  it('rejects a maximum experience below the minimum', () => {
    expect(jobDraftSchema.safeParse({ ...baseJob, minExperienceYears: 5, maxExperienceYears: 2 }).success).toBe(false);
  });

  it('rejects a maximum experience below the minimum', () => {
    expect(jobDraftSchema.safeParse({ ...baseJob, minExperienceYears: 5, maxExperienceYears: 2 }).success).toBe(false);
  });
});


describe('additional job locations', () => {
  it('parses city, state, area and country lines', () => {
    expect(parseAdditionalLocations('Pune, Maharashtra, Hinjawadi, India')).toEqual([
      { city: 'Pune', state: 'Maharashtra', area: 'Hinjawadi', country: 'India' },
    ]);
  });

  it('rejects malformed locations and more than ten locations', () => {
    expect(() => parseAdditionalLocations('Pune, India')).toThrow(/City, State\/Region, Area, Country/);
    const many = Array.from({ length: 11 }, (_, i) => `City ${i}, State, Area, India`).join('\n');
    expect(jobDraftSchema.safeParse({ ...baseJob, additionalLocations: parseAdditionalLocations(many) }).success).toBe(false);
  });
});

describe('publishing deadline', () => {
  const today = new Date('2026-06-15T10:00:00Z');

  it('allows no deadline at all', () => {
    expect(deadlineIsPublishable(null, today)).toBe(true);
    expect(deadlineIsPublishable(undefined, today)).toBe(true);
  });

  it('allows today and the future, and refuses the past', () => {
    expect(deadlineIsPublishable('2026-06-15', today)).toBe(true);
    expect(deadlineIsPublishable('2026-07-01', today)).toBe(true);
    expect(deadlineIsPublishable('2026-06-14', today)).toBe(false);
  });

  it('refuses a date it cannot read', () => {
    expect(deadlineIsPublishable('not-a-date', today)).toBe(false);
  });
});

describe('screening questions', () => {
  it('requires at least two options on a multiple-choice question', () => {
    const one = screeningQuestionSchema.safeParse({
      prompt: 'Pick one',
      kind: 'single_choice',
      options: ['only one'],
      isRequired: true,
    });
    expect(one.success).toBe(false);
    const two = screeningQuestionSchema.safeParse({
      prompt: 'Pick one',
      kind: 'single_choice',
      options: ['a', 'b'],
      isRequired: true,
    });
    expect(two.success).toBe(true);
  });

  it('does not require options on other kinds', () => {
    expect(
      screeningQuestionSchema.safeParse({
        prompt: 'Do you have the right to work here?',
        kind: 'yes_no',
        options: [],
        isRequired: true,
        knockoutExpected: true,
      }).success,
    ).toBe(true);
  });
});

describe('screening set limit', () => {
  it('accepts at most five screening questions', () => {
    const q = { prompt: 'Question?', kind: 'short_text' as const, options: [], isRequired: true };
    expect(screeningSetSchema.safeParse(Array.from({ length: 5 }, () => q)).success).toBe(true);
    expect(screeningSetSchema.safeParse(Array.from({ length: 6 }, () => q)).success).toBe(false);
  });
});

describe('screening set limit', () => {
  it('accepts at most five screening questions', () => {
    const q = { prompt: 'Question?', kind: 'short_text' as const, options: [], isRequired: true };
    expect(screeningSetSchema.safeParse(Array.from({ length: 5 }, () => q)).success).toBe(true);
    expect(screeningSetSchema.safeParse(Array.from({ length: 6 }, () => q)).success).toBe(false);
  });
});

describe('skill parsing', () => {
  it('splits, trims, and drops blanks', () => {
    expect(parseSkills('Python, React ,  , SQL')).toEqual(['Python', 'React', 'SQL']);
  });

  it('splits on newlines too', () => {
    expect(parseSkills('Python\nReact')).toEqual(['Python', 'React']);
  });

  it('de-duplicates ignoring case, keeping the first spelling', () => {
    expect(parseSkills('Python, python, PYTHON')).toEqual(['Python']);
  });

  it('caps at 30', () => {
    const input = Array.from({ length: 40 }, (_, i) => `s${i}`).join(',');
    expect(parseSkills(input).length).toBe(30);
  });

  it('returns nothing for an empty string', () => {
    expect(parseSkills('')).toEqual([]);
    expect(parseSkills('  ,  ')).toEqual([]);
  });
});

describe('invitations', () => {
  it('accepts a valid invitation', () => {
    expect(
      inviteSchema.safeParse({ email: 'ben@acme.test', role: 'recruiter', jobTitle: 'Talent Partner' })
        .success,
    ).toBe(true);
  });

  it('refuses to invite an owner, because ownership is transferred', () => {
    expect(inviteSchema.safeParse({ email: 'ben@acme.test', role: 'owner' }).success).toBe(false);
  });

  it('rejects a malformed address', () => {
    expect(inviteSchema.safeParse({ email: 'not-an-email', role: 'recruiter' }).success).toBe(false);
  });
});

describe('interview scheduling', () => {
  const future = new Date(Date.now() + 3 * 86_400_000).toISOString();
  const base = {
    scheduledAt: future,
    roundName: 'Technical round 1',
    durationMinutes: 60,
    interviewerIds: [],
  };

  it('requires a meeting link for a video interview', () => {
    expect(interviewSchema.safeParse({ ...base, mode: 'video', meetingUrl: '' }).success).toBe(false);
    expect(
      interviewSchema.safeParse({ ...base, mode: 'video', meetingUrl: 'https://meet.test/x' }).success,
    ).toBe(true);
  });

  it('requires an address for an on-site interview', () => {
    expect(interviewSchema.safeParse({ ...base, mode: 'on_site', location: '' }).success).toBe(false);
    expect(
      interviewSchema.safeParse({ ...base, mode: 'on_site', location: '4 Mill Road, Pune' }).success,
    ).toBe(true);
  });

  it('needs neither for a phone interview', () => {
    expect(interviewSchema.safeParse({ ...base, mode: 'phone' }).success).toBe(true);
  });

  it('refuses a time in the past', () => {
    const past = new Date(Date.now() - 86_400_000).toISOString();
    expect(interviewSchema.safeParse({ ...base, mode: 'phone', scheduledAt: past }).success).toBe(false);
  });

  it('bounds the duration', () => {
    expect(interviewSchema.safeParse({ ...base, mode: 'phone', durationMinutes: 5 }).success).toBe(false);
    expect(interviewSchema.safeParse({ ...base, mode: 'phone', durationMinutes: 500 }).success).toBe(false);
  });
});

describe('evaluations', () => {
  it('allows a draft with nothing filled in', () => {
    expect(evaluationSchema.safeParse({ submit: false }).success).toBe(true);
  });

  it('requires a recommendation to submit', () => {
    expect(evaluationSchema.safeParse({ submit: true }).success).toBe(false);
    expect(evaluationSchema.safeParse({ submit: true, recommendation: 'yes' }).success).toBe(true);
  });

  it('bounds the overall score', () => {
    expect(evaluationSchema.safeParse({ submit: false, overallScore: 0 }).success).toBe(false);
    expect(evaluationSchema.safeParse({ submit: false, overallScore: 11 }).success).toBe(false);
    expect(evaluationSchema.safeParse({ submit: false, overallScore: 8 }).success).toBe(true);
  });
});

describe('rejection', () => {
  it('insists on an internal reason', () => {
    expect(rejectionSchema.safeParse({ reason: '' }).success).toBe(false);
    expect(rejectionSchema.safeParse({ reason: 'Not enough backend experience.' }).success).toBe(true);
  });

  it('leaves the candidate-facing message optional', () => {
    expect(
      rejectionSchema.safeParse({ reason: 'Not a fit for this round.', candidateMessage: '' }).success,
    ).toBe(true);
  });
});

describe('file uploads', () => {
  it('accepts the document types verification needs', () => {
    expect(validateDocumentFile({ type: 'application/pdf', size: 1000, name: 'cert.pdf' })).toBeNull();
    expect(validateDocumentFile({ type: 'image/png', size: 1000, name: 'cert.png' })).toBeNull();
  });

  it('rejects the wrong type, an oversized file and an empty one', () => {
    expect(validateDocumentFile({ type: 'text/plain', size: 10, name: 'a.txt' })).toMatch(/PDF/);
    expect(
      validateDocumentFile({ type: 'application/pdf', size: 11 * 1024 * 1024, name: 'a.pdf' }),
    ).toMatch(/10 MB/);
    expect(validateDocumentFile({ type: 'application/pdf', size: 0, name: 'a.pdf' })).toMatch(/empty/);
  });

  it('accepts logo image types and rejects a PDF', () => {
    expect(validateLogoFile({ type: 'image/svg+xml', size: 500, name: 'logo.svg' })).toBeNull();
    expect(validateLogoFile({ type: 'application/pdf', size: 500, name: 'logo.pdf' })).toMatch(/PNG/);
    expect(validateLogoFile({ type: 'image/png', size: 3 * 1024 * 1024, name: 'logo.png' })).toMatch(/2 MB/);
  });
});

/**
 * The client-side transition table has to agree with
 * public.application_transition_allowed(), which is itself asserted against the
 * database in supabase/tests/09_jobs_applications_tests.sql (T124). The two
 * tests check the same expectations from both sides.
 */
describe('application transitions, mirrored from the database', () => {
  it('lets a candidate withdraw, and nothing else', () => {
    expect(applicationTransitionAllowed('submitted', 'withdrawn', 'candidate')).toBe(true);
    expect(applicationTransitionAllowed('offer', 'withdrawn', 'candidate')).toBe(true);
    expect(applicationTransitionAllowed('submitted', 'hired', 'candidate')).toBe(false);
    expect(applicationTransitionAllowed('submitted', 'shortlisted', 'candidate')).toBe(false);
    expect(applicationTransitionAllowed('withdrawn', 'submitted', 'candidate')).toBe(false);
    expect(applicationTransitionAllowed('rejected', 'withdrawn', 'candidate')).toBe(false);
  });

  it('treats hired and withdrawn as final for the company', () => {
    expect(applicationTransitionAllowed('hired', 'rejected', 'company')).toBe(false);
    expect(applicationTransitionAllowed('hired', 'offer', 'company')).toBe(false);
    expect(applicationTransitionAllowed('withdrawn', 'in_review', 'company')).toBe(false);
  });

  it('always allows rejection, and allows reopening a rejection', () => {
    expect(applicationTransitionAllowed('submitted', 'rejected', 'company')).toBe(true);
    expect(applicationTransitionAllowed('interview', 'rejected', 'company')).toBe(true);
    expect(applicationTransitionAllowed('offer', 'rejected', 'company')).toBe(true);
    expect(applicationTransitionAllowed('rejected', 'in_review', 'company')).toBe(true);
    expect(applicationTransitionAllowed('rejected', 'shortlisted', 'company')).toBe(true);
    expect(applicationTransitionAllowed('rejected', 'hired', 'company')).toBe(false);
  });

  it('refuses to skip a stage', () => {
    expect(applicationTransitionAllowed('submitted', 'offer', 'company')).toBe(false);
    expect(applicationTransitionAllowed('submitted', 'hired', 'company')).toBe(false);
    expect(applicationTransitionAllowed('in_review', 'hired', 'company')).toBe(false);
    expect(applicationTransitionAllowed('shortlisted', 'hired', 'company')).toBe(false);
  });

  it('allows each legitimate step forward and the sensible steps back', () => {
    expect(applicationTransitionAllowed('submitted', 'in_review', 'company')).toBe(true);
    expect(applicationTransitionAllowed('submitted', 'shortlisted', 'company')).toBe(true);
    expect(applicationTransitionAllowed('in_review', 'shortlisted', 'company')).toBe(true);
    expect(applicationTransitionAllowed('in_review', 'interview', 'company')).toBe(true);
    expect(applicationTransitionAllowed('shortlisted', 'interview', 'company')).toBe(true);
    expect(applicationTransitionAllowed('shortlisted', 'offer', 'company')).toBe(true);
    expect(applicationTransitionAllowed('shortlisted', 'in_review', 'company')).toBe(true);
    expect(applicationTransitionAllowed('interview', 'offer', 'company')).toBe(true);
    expect(applicationTransitionAllowed('interview', 'shortlisted', 'company')).toBe(true);
    expect(applicationTransitionAllowed('offer', 'hired', 'company')).toBe(true);
    expect(applicationTransitionAllowed('offer', 'interview', 'company')).toBe(true);
  });

  it('allows nothing to an unrecognised side', () => {
    expect(
      applicationTransitionAllowed('submitted', 'in_review', 'admin' as unknown as 'company'),
    ).toBe(false);
  });
});
