import { describe, expect, it } from 'vitest';
import {
  emailSchema, fieldErrors, passwordSchema, phoneSchema, projectSchema, signUpSchema,
  studentProfileSchema, thresholdSchema, validateResumeFile,
} from './validation';

describe('auth validation', () => {
  it('rejects weak passwords', () => {
    expect(passwordSchema.safeParse('short1').success).toBe(false);
    expect(passwordSchema.safeParse('onlyletters').success).toBe(false);
    expect(passwordSchema.safeParse('12345678').success).toBe(false);
    expect(passwordSchema.safeParse('goodpass1').success).toBe(true);
  });
  it('normalises and validates email', () => {
    const r = signUpSchema.safeParse({ email: '  USER@Example.com ', password: 'goodpass1' });
    expect(r.success && r.data.email).toBe('user@example.com');
    expect(signUpSchema.safeParse({ email: 'STUDENT@gmail.com', password: 'goodpass1' }).success).toBe(true);
    expect(emailSchema.safeParse('STUDENT@gmail.com').success).toBe(true);
    expect(signUpSchema.safeParse({ email: 'nope', password: 'goodpass1' }).success).toBe(false);
  });
  it('requires E.164 phone numbers', () => {
    expect(phoneSchema.safeParse('+919876543210').success).toBe(true);
    expect(phoneSchema.safeParse('9876543210').success).toBe(false);
  });
});

describe('student profile validation', () => {
  const base = {
    fullName: 'Asha Patel', college: '', degree: '', branch: '', graduationYear: 2027,
    careerTrackId: null, location: '', bio: '', githubUrl: '', linkedinUrl: '', portfolioUrl: '',
  };
  it('accepts a minimal valid profile', () => {
    expect(studentProfileSchema.safeParse(base).success).toBe(true);
  });
  it('requires a name', () => {
    const r = studentProfileSchema.safeParse({ ...base, fullName: ' ' });
    expect(r.success).toBe(false);
    if (!r.success) expect(fieldErrors(r.error).fullName).toMatch(/full name/i);
  });
  it('rejects out-of-range graduation years', () => {
    expect(studentProfileSchema.safeParse({ ...base, graduationYear: 1999 }).success).toBe(false);
    expect(studentProfileSchema.safeParse({ ...base, graduationYear: 2041 }).success).toBe(false);
  });
  it('rejects links without http(s)', () => {
    expect(studentProfileSchema.safeParse({ ...base, githubUrl: 'github.com/asha' }).success).toBe(false);
    expect(studentProfileSchema.safeParse({ ...base, githubUrl: 'javascript:alert(1)' }).success).toBe(false);
    expect(studentProfileSchema.safeParse({ ...base, githubUrl: 'https://github.com/asha' }).success).toBe(true);
  });
  it('validates projects', () => {
    expect(projectSchema.safeParse({ title: '', description: '', url: '' }).success).toBe(false);
    expect(projectSchema.safeParse({ title: 'Chatbot', description: '', url: '' }).success).toBe(true);
  });
});

describe('resume validation', () => {
  it('accepts a small PDF', () => {
    expect(validateResumeFile({ type: 'application/pdf', size: 1000, name: 'cv.pdf' })).toBeNull();
  });
  it('rejects wrong type, large, and empty files', () => {
    expect(validateResumeFile({ type: 'image/png', size: 1000, name: 'cv.png' })).not.toBeNull();
    expect(validateResumeFile({ type: 'application/pdf', size: 6 * 1024 * 1024, name: 'cv.pdf' })).not.toBeNull();
    expect(validateResumeFile({ type: 'application/pdf', size: 0, name: 'cv.pdf' })).not.toBeNull();
    expect(validateResumeFile({ type: 'application/pdf', size: 100, name: 'cv.exe' })).not.toBeNull();
  });
});

describe('eligibility threshold validation', () => {
  it('only accepts 0 to 100', () => {
    expect(thresholdSchema.safeParse(70).success).toBe(true);
    expect(thresholdSchema.safeParse(-1).success).toBe(false);
    expect(thresholdSchema.safeParse(101).success).toBe(false);
    expect(thresholdSchema.safeParse(Number.NaN).success).toBe(false);
  });
});
