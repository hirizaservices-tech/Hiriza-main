import { z } from 'zod';
import { COMPANY_SIZES } from '../types/domain';
import { phoneSchema } from './validation';

/**
 * Client-side validation for the Company Side.
 *
 * Every rule here exists a second time as a CHECK constraint or an explicit
 * guard inside a SECURITY DEFINER function in supabase/migrations. This copy is
 * for telling someone what is wrong while they type; the database copy is what
 * actually protects the data.
 */

const optionalText = (max: number, label = 'This') =>
  z
    .string()
    .trim()
    .max(max, `${label} can be up to ${max} characters.`)
    .optional()
    .or(z.literal(''));

const optionalUrl = (label: string) =>
  z
    .string()
    .trim()
    .max(300, 'Use 300 characters or fewer.')
    .refine(
      (v) => v === '' || /^https?:\/\/\S+\.\S+/i.test(v),
      `Enter a full ${label} starting with https://`,
    )
    .optional()
    .or(z.literal(''));

// ---------------------------------------------------------------------------
// Registration
// ---------------------------------------------------------------------------

export const workSignUpSchema = z
  .object({
    fullName: z
      .string()
      .trim()
      .min(2, 'Enter your full name.')
      .max(120, 'Use 120 characters or fewer.'),
    organizationName: z
      .string()
      .trim()
      .min(2, 'Enter your organization name.')
      .max(160, 'Use 160 characters or fewer.'),
    designation: z
      .string()
      .trim()
      .min(2, 'Enter your job title, for example Talent Partner.')
      .max(120, 'Use 120 characters or fewer.'),
    contactPhone: phoneSchema,
    workEmail: z
      .string()
      .trim()
      .toLowerCase()
      .email('Enter a valid work email address.'),
    password: z
      .string()
      .min(8, 'Use at least 8 characters.')
      .regex(/[A-Za-z]/, 'Include at least one letter.')
      .regex(/\d/, 'Include at least one number.'),
    acceptedTerms: z.literal(true, { message: 'Accept the terms to continue.' }),
  })
  .strict();

export type WorkSignUpInput = z.infer<typeof workSignUpSchema>;

/**
 * Free mailbox providers. A work account can register with one of these, but
 * the database prevents it from receiving verified company status. The UI
 * explains this before signup; the server remains authoritative.
 */
const FREE_EMAIL_DOMAINS = new Set([
  'gmail.com',
  'googlemail.com',
  'yahoo.com',
  'yahoo.co.in',
  'ymail.com',
  'outlook.com',
  'hotmail.com',
  'live.com',
  'msn.com',
  'aol.com',
  'icloud.com',
  'me.com',
  'proton.me',
  'protonmail.com',
  'rediffmail.com',
  'zoho.com',
  'zohomail.in',
  'mail.com',
  'gmx.com',
  'gmx.net',
  'yandex.com',
  'tutanota.com',
  'fastmail.com',
]);

export function isFreeEmailDomain(email: string): boolean {
  const at = email.lastIndexOf('@');
  if (at === -1) return false;
  return FREE_EMAIL_DOMAINS.has(email.slice(at + 1).trim().toLowerCase());
}

// ---------------------------------------------------------------------------
// Organization profile
// ---------------------------------------------------------------------------

export const organizationProfileSchema = z.object({
  name: z.string().trim().min(2, 'Enter your organization name.').max(160, 'Use 160 characters or fewer.'),
  legalName: optionalText(200, 'The legal name'),
  tagline: optionalText(200, 'The tagline'),
  description: optionalText(4000, 'The description'),
  industry: optionalText(120, 'The industry'),
  companySize: z.enum(COMPANY_SIZES).nullable().optional(),
  foundedYear: z
    .union([
      z
        .number()
        .int()
        .min(1800, 'Enter a year from 1800 onwards.')
        .max(new Date().getFullYear(), 'That year is in the future.'),
      z.null(),
    ])
    .optional(),
  websiteUrl: optionalUrl('website address'),
  linkedinUrl: optionalUrl('LinkedIn address'),
  careersUrl: optionalUrl('careers page address'),
  contactEmail: z
    .string()
    .trim()
    .toLowerCase()
    .max(200, 'Use 200 characters or fewer.')
    .refine((v) => v === '' || /^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(v), 'Enter a valid email address.')
    .optional()
    .or(z.literal('')),
  contactPhone: optionalText(30, 'The phone number'),
});


export type OrganizationProfileInput = z.infer<typeof organizationProfileSchema>;

/**
 * Fields that must be present before an Indian company can request verified
 * status. The server repeats every check in migration 0030; this schema exists
 * only to surface actionable errors in the Company Profile UI.
 */
export const companyVerificationProfileSchema = z.object({
  industry: z.string().trim().min(1, 'Enter your company industry.').max(120),
  companySize: z.enum(COMPANY_SIZES),
  foundedYear: z.number().int().min(1800).max(new Date().getFullYear()),
  websiteUrl: z.string().trim().max(300).refine(
    (value) => /^https?:\/\/\S+\.\S+/i.test(value),
    'Enter your company website, starting with https://',
  ),
  linkedinUrl: z.string().trim().max(300).refine(
    (value) => /^https?:\/\/\S+\.\S+/i.test(value),
    'Enter your company LinkedIn page, starting with https://',
  ),
  businessIdType: z.enum(['cin', 'llpin', 'gstin', 'udyam', 'other']),
  registrationNumber: z.string().trim().min(3, 'Enter your business registration number.').max(80),
  registeredAddressLine1: z.string().trim().min(1, 'Enter registered office address line 1.').max(200),
  registeredCity: z.string().trim().min(1, 'Enter registered office city.').max(120),
  registeredState: z.string().trim().min(1, 'Enter registered office state.').max(120),
  registeredPostalCode: z.string().trim().regex(/^[A-Za-z0-9 -]{3,12}$/, 'Enter a valid postal code.'),
});

export type CompanyVerificationProfileInput = z.infer<typeof companyVerificationProfileSchema>;

export const verificationDetailsSchema = z.object({
  registrationNumber: z
    .string()
    .trim()
    .min(3, 'Enter your business registration number.')
    .max(80, 'Use 80 characters or fewer.'),
  taxId: optionalText(80, 'The tax identifier'),
  websiteUrl: z
    .string()
    .trim()
    .refine((v) => /^https?:\/\/\S+\.\S+/i.test(v), 'Enter your company website, starting with https://'),
});

export const DOCUMENT_MAX_BYTES = 10 * 1024 * 1024;
export const LOGO_MAX_BYTES = 2 * 1024 * 1024;

export function validateDocumentFile(file: { type: string; size: number; name: string }): string | null {
  const allowed = ['application/pdf', 'image/jpeg', 'image/png'];
  if (!allowed.includes(file.type)) return 'Upload a PDF, JPG or PNG file.';
  if (file.size > DOCUMENT_MAX_BYTES) return 'The file is larger than 10 MB.';
  if (file.size === 0) return 'The file is empty.';
  return null;
}

export function validateLogoFile(file: { type: string; size: number; name: string }): string | null {
  const allowed = ['image/jpeg', 'image/png', 'image/webp', 'image/svg+xml'];
  if (!allowed.includes(file.type)) return 'Upload a PNG, JPG, WebP or SVG image.';
  if (file.size > LOGO_MAX_BYTES) return 'The image is larger than 2 MB.';
  if (file.size === 0) return 'The image is empty.';
  return null;
}

// ---------------------------------------------------------------------------
// Vacancies
// ---------------------------------------------------------------------------

export const jobDraftSchema = z
  .object({
    title: z
      .string()
      .trim()
      .min(3, 'Enter a job title of at least 3 characters.')
      .max(160, 'Use 160 characters or fewer.'),
    description: z
      .string()
      .trim()
      .min(30, 'Describe the role in at least 30 characters.')
      .max(20000, 'Use 20,000 characters or fewer.'),
    responsibilities: optionalText(8000, 'The responsibilities'),
    requirements: optionalText(8000, 'The requirements'),
    benefits: optionalText(4000, 'The benefits'),
    careerTrackId: z.string().uuid().nullable().optional(),
    employmentType: z.enum([
      'full_time',
      'part_time',
      'internship',
      'contract',
      'temporary',
      'apprenticeship',
    ]),
    workArrangement: z.enum(['on_site', 'hybrid', 'remote']),
    experienceLevel: z.enum(['intern', 'entry', 'mid', 'senior', 'lead']),
    locationCity: optionalText(120, 'The city'),
    locationState: optionalText(120, 'The state or region'),
    locationArea: optionalText(120, 'The area'),
    locationCountry: optionalText(120, 'The country'),
    additionalLocations: z.array(z.object({
      city: z.string().trim().min(1).max(120),
      state: z.string().trim().max(120).nullable(),
      area: z.string().trim().max(120).nullable(),
      country: z.string().trim().min(2).max(120),
    })).max(10, 'Add up to 10 additional locations.'),
    minExperienceYears: z
      .union([z.number().int().min(0, 'Enter 0 or more.').max(50, 'Enter 50 or fewer.'), z.null()])
      .optional(),
    maxExperienceYears: z.union([z.number().int().min(0, 'Enter 0 or more.').max(50, 'Enter 50 or fewer.'), z.null()]).optional(),
    hiringRounds: z.union([z.number().int().min(1).max(20), z.null()]).optional(),
    workingDays: optionalText(120, 'Working days'),
    joiningUrgency: optionalText(120, 'Joining urgency'),
    salaryMin: z.union([z.number().min(0, 'Enter a positive amount.'), z.null()]).optional(),
    salaryMax: z.union([z.number().min(0, 'Enter a positive amount.'), z.null()]).optional(),
    salaryCurrency: z
      .string()
      .trim()
      .toUpperCase()
      .refine((v) => v === '' || /^[A-Z]{3}$/.test(v), 'Use a 3-letter currency code, such as INR.')
      .optional()
      .or(z.literal('')),
    salaryPeriod: z.enum(['hour', 'month', 'year']).nullable().optional(),
    salaryIsPublic: z.boolean(),
    openings: z
      .number()
      .int()
      .min(1, 'There has to be at least one opening.')
      .max(999, 'Enter 999 or fewer.'),
    skills: z.array(z.string().trim().min(1).max(60)).max(30, 'List up to 30 skills.'),
    applicationDeadline: z
      .string()
      .trim()
      .refine((v) => v === '' || /^\d{4}-\d{2}-\d{2}$/.test(v), 'Enter the date as YYYY-MM-DD.')
      .optional()
      .or(z.literal('')),
    hiringManagerId: z.string().uuid().nullable().optional(),
  })
  .refine(
    (v) =>
      v.salaryMin == null ||
      v.salaryMax == null ||
      v.salaryMax >= v.salaryMin,
    { message: 'The top of the range cannot be below the bottom.', path: ['salaryMax'] },
  )
  .refine((v) => v.maxExperienceYears == null || v.minExperienceYears == null || v.maxExperienceYears >= v.minExperienceYears, {
    message: 'Maximum experience cannot be below minimum experience.', path: ['maxExperienceYears'],
  })
  .refine((v) => v.workArrangement === 'remote' || (v.locationCity ?? '') !== '', {
    message: 'Add a city, or set the arrangement to remote.',
    path: ['locationCity'],
  });

export type JobDraftInput = z.infer<typeof jobDraftSchema>;

/** Parse one additional location per line: City, State/Region, Area, Country. */
export interface AdditionalJobLocation {
  city: string;
  state: string | null;
  area: string | null;
  country: string;
}

export function parseAdditionalLocations(input: string): AdditionalJobLocation[] {
  const lines = input.split(/\r?\n/).map((line) => line.trim()).filter(Boolean);
  return lines.map((line) => {
    const parts = line.split(',').map((part) => part.trim());
    if (parts.length !== 4 || !parts[0] || !parts[3]) {
      throw new Error(`Use "City, State/Region, Area, Country" for: ${line}`);
    }
    return { city: parts[0].slice(0, 120), state: parts[1] || null, area: parts[2] || null, country: parts[3].slice(0, 120) };
  });
}

/** A deadline has to be in the future to publish. Drafts may hold a past date. */
export function deadlineIsPublishable(deadline: string | null | undefined, today = new Date()): boolean {
  if (!deadline) return true;
  const d = new Date(`${deadline}T23:59:59`);
  if (Number.isNaN(d.getTime())) return false;
  const start = new Date(today);
  start.setHours(0, 0, 0, 0);
  return d >= start;
}

export const screeningQuestionSchema = z
  .object({
    prompt: z
      .string()
      .trim()
      .min(3, 'Write the question.')
      .max(500, 'Use 500 characters or fewer.'),
    kind: z.enum(['short_text', 'long_text', 'yes_no', 'single_choice', 'number']),
    options: z.array(z.string().trim().min(1).max(120)),
    isRequired: z.boolean(),
    knockoutExpected: z.boolean().nullable().optional(),
  })
  .refine((q) => q.kind !== 'single_choice' || q.options.length >= 2, {
    message: 'A multiple-choice question needs at least two options.',
    path: ['options'],
  });

export const screeningSetSchema = z
  .array(screeningQuestionSchema)
  .max(5, 'Add up to 5 screening questions.');

// ---------------------------------------------------------------------------
// Team, interviews, messages
// ---------------------------------------------------------------------------

export const inviteSchema = z.object({
  email: z.string().trim().toLowerCase().email('Enter a valid email address.'),
  role: z.enum(['company_admin', 'recruiter', 'hiring_manager', 'interviewer', 'analyst'], {
    message: 'Choose a role.',
  }),
  jobTitle: optionalText(120, 'The job title'),
});

export const interviewSchema = z
  .object({
    scheduledAt: z.string().trim().min(1, 'Choose a date and time.'),
    roundName: z
      .string()
      .trim()
      .min(1, 'Name this round.')
      .max(120, 'Use 120 characters or fewer.'),
    mode: z.enum(['video', 'phone', 'on_site']),
    durationMinutes: z
      .number()
      .int()
      .min(10, 'An interview is at least 10 minutes.')
      .max(480, 'Enter 480 minutes or fewer.'),
    meetingUrl: optionalUrl('meeting link'),
    location: optionalText(300, 'The address'),
    instructions: optionalText(2000, 'The instructions'),
    interviewerIds: z.array(z.string().uuid()),
  })
  .refine((v) => v.mode !== 'video' || (v.meetingUrl ?? '') !== '', {
    message: 'Add the meeting link for a video interview.',
    path: ['meetingUrl'],
  })
  .refine((v) => v.mode !== 'on_site' || (v.location ?? '') !== '', {
    message: 'Add the address for an on-site interview.',
    path: ['location'],
  })
  .refine((v) => new Date(v.scheduledAt).getTime() > Date.now(), {
    message: 'Choose a time in the future.',
    path: ['scheduledAt'],
  });

export const evaluationSchema = z
  .object({
    overallScore: z
      .union([z.number().int().min(1, 'Score from 1 to 10.').max(10, 'Score from 1 to 10.'), z.null()])
      .optional(),
    recommendation: z
      .enum(['strong_yes', 'yes', 'neutral', 'no', 'strong_no'])
      .nullable()
      .optional(),
    strengths: optionalText(4000, 'The strengths'),
    concerns: optionalText(4000, 'The concerns'),
    notes: optionalText(8000, 'The notes'),
    submit: z.boolean(),
  })
  .refine((v) => !v.submit || v.recommendation != null, {
    message: 'Choose a recommendation before submitting.',
    path: ['recommendation'],
  });

export const messageSchema = z
  .string()
  .trim()
  .min(1, 'Write a message first.')
  .max(8000, 'Use 8,000 characters or fewer.');

export const rejectionSchema = z.object({
  reason: z
    .string()
    .trim()
    .min(3, 'Record a reason, for your own records.')
    .max(1000, 'Use 1,000 characters or fewer.'),
  candidateMessage: optionalText(2000, 'The message to the candidate'),
});

export const poolSchema = z.object({
  name: z.string().trim().min(1, 'Name this shortlist.').max(120, 'Use 120 characters or fewer.'),
  description: optionalText(1000, 'The description'),
  colour: z
    .string()
    .trim()
    .refine((v) => v === '' || /^#[0-9a-fA-F]{6}$/.test(v), 'Use a colour like #176b88.')
    .optional()
    .or(z.literal('')),
});

/** Turns a comma or newline separated list of skills into a clean, de-duplicated array. */
export function parseSkills(input: string): string[] {
  const seen = new Set<string>();
  const out: string[] = [];
  for (const raw of input.split(/[,\n]/)) {
    const skill = raw.trim().slice(0, 60);
    if (!skill) continue;
    const key = skill.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(skill);
    if (out.length >= 30) break;
  }
  return out;
}
