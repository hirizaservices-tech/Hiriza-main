import { z } from 'zod';

const optionalText = (max: number) =>
  z.string().trim().max(max, `Use ${max} characters or fewer.`).optional().or(z.literal(''));

const optionalUrl = z
  .string()
  .trim()
  .max(300, 'Use 300 characters or fewer.')
  .refine((v) => v === '' || /^https?:\/\/\S+$/i.test(v), 'Enter a full link starting with http:// or https://')
  .optional();

export const emailSchema = z.string().trim().toLowerCase().email('Enter a valid email address.');

export const passwordSchema = z
  .string()
  .min(8, 'Use at least 8 characters.')
  .regex(/[A-Za-z]/, 'Include at least one letter.')
  .regex(/\d/, 'Include at least one number.');

/** International format, e.g. +919876543210 */
export const phoneSchema = z
  .string()
  .trim()
  .regex(/^\+[1-9]\d{7,14}$/, 'Enter your number with country code, for example +919876543210.');

export const otpSchema = z.string().trim().regex(/^\d{6}$/, 'Enter the 6-digit code.');

export const signUpSchema = z.object({ email: emailSchema, password: passwordSchema });

export const studentProfileSchema = z.object({
  fullName: z.string().trim().min(1, 'Enter your full name.').max(120, 'Use 120 characters or fewer.'),
  college: optionalText(160),
  degree: optionalText(120),
  branch: optionalText(120),
  graduationYear: z.union([
    z.number().int().min(2000, 'Enter a year from 2000 to 2040.').max(2040, 'Enter a year from 2000 to 2040.'),
    z.null(),
  ]),
  careerTrackId: z.string().uuid().nullable(),
  location: optionalText(120),
  bio: optionalText(1000),
  githubUrl: optionalUrl,
  linkedinUrl: optionalUrl,
  portfolioUrl: optionalUrl,
});
export type StudentProfileInput = z.infer<typeof studentProfileSchema>;

export const skillSchema = z.string().trim().min(1, 'Enter a skill.').max(60, 'Use 60 characters or fewer.');

export const projectSchema = z.object({
  title: z.string().trim().min(1, 'Enter a project title.').max(120, 'Use 120 characters or fewer.'),
  description: optionalText(1000),
  url: optionalUrl,
});

export const experienceSchema = z.object({
  organization: z.string().trim().min(1, 'Enter the organization.').max(120, 'Use 120 characters or fewer.'),
  roleTitle: z.string().trim().min(1, 'Enter your role.').max(120, 'Use 120 characters or fewer.'),
  description: optionalText(1000),
});

export const RESUME_MAX_BYTES = 5 * 1024 * 1024;

export function validateResumeFile(file: { type: string; size: number; name: string }): string | null {
  if (file.type !== 'application/pdf' || !/\.pdf$/i.test(file.name)) return 'Upload a PDF file.';
  if (file.size > RESUME_MAX_BYTES) return 'The file is larger than 5 MB.';
  if (file.size === 0) return 'The file is empty.';
  return null;
}

export const thresholdSchema = z
  .number('Enter a number.')
  .min(0, 'Enter a value from 0 to 100.')
  .max(100, 'Enter a value from 0 to 100.');

/** First user-facing message from a zod error, keyed by field name. */
export function fieldErrors(error: z.ZodError): Record<string, string> {
  const out: Record<string, string> = {};
  for (const issue of error.issues) {
    const key = String(issue.path[0] ?? 'form');
    if (!out[key]) out[key] = issue.message;
  }
  return out;
}
