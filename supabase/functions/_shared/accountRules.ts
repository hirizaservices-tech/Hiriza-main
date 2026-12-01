// Pure TypeScript, no imports. Shared by the Edge Function (Deno) and the admin form (browser),
// so the rules for provisioning an account exist in exactly one place.

export const CREATABLE_ROLES = ['interviewer', 'company', 'startup'] as const;
export type CreatableRole = (typeof CREATABLE_ROLES)[number];

export interface NewAccountInput {
  email: string;
  fullName: string;
  role: string;
  password: string;
}

export type NewAccountResult =
  | { ok: true; value: { email: string; fullName: string; role: CreatableRole; password: string } }
  | { ok: false; errors: Record<string, string> };

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

export function validateNewAccount(input: NewAccountInput): NewAccountResult {
  const errors: Record<string, string> = {};
  const email = (input.email ?? '').trim().toLowerCase();
  const fullName = (input.fullName ?? '').trim();
  const password = input.password ?? '';

  if (!EMAIL.test(email) || email.length > 254) errors.email = 'Enter a valid email address.';
  if (fullName.length < 1 || fullName.length > 120) errors.fullName = 'Enter a name of 1 to 120 characters.';
  if (!(CREATABLE_ROLES as readonly string[]).includes(input.role)) {
    errors.role = 'Choose interviewer, company, or startup.';
  }
  if (password.length < 10 || password.length > 72) errors.password = 'Use 10 to 72 characters.';
  else if (!/[A-Za-z]/.test(password) || !/\d/.test(password)) errors.password = 'Include at least one letter and one number.';

  if (Object.keys(errors).length > 0) return { ok: false, errors };
  return { ok: true, value: { email, fullName, role: input.role as CreatableRole, password } };
}
