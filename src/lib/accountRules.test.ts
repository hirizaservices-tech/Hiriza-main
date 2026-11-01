import { describe, expect, it } from 'vitest';
import { validateNewAccount } from '../../supabase/functions/_shared/accountRules.ts';

const ok = { email: 'Hiring@Acme.com ', fullName: ' Acme Corp ', role: 'company', password: 'Sturdy-pass-123' };

describe('validateNewAccount', () => {
  it('normalises and accepts a valid account', () => {
    const r = validateNewAccount(ok);
    expect(r.ok).toBe(true);
    if (r.ok) {
      expect(r.value.email).toBe('hiring@acme.com');
      expect(r.value.fullName).toBe('Acme Corp');
    }
  });
  it('allows only interviewer, company, and startup', () => {
    for (const role of ['interviewer', 'company', 'startup']) expect(validateNewAccount({ ...ok, role }).ok).toBe(true);
    for (const role of ['admin', 'student', '', 'superuser']) {
      const r = validateNewAccount({ ...ok, role });
      expect(r.ok).toBe(false);
      if (!r.ok) expect(r.errors.role).toBeDefined();
    }
  });
  it('rejects bad emails and names', () => {
    expect(validateNewAccount({ ...ok, email: 'nope' }).ok).toBe(false);
    expect(validateNewAccount({ ...ok, email: 'a b@c.com' }).ok).toBe(false);
    expect(validateNewAccount({ ...ok, fullName: '   ' }).ok).toBe(false);
    expect(validateNewAccount({ ...ok, fullName: 'x'.repeat(121) }).ok).toBe(false);
  });
  it('enforces password strength', () => {
    expect(validateNewAccount({ ...ok, password: 'short1' }).ok).toBe(false);
    expect(validateNewAccount({ ...ok, password: 'allletterspassword' }).ok).toBe(false);
    expect(validateNewAccount({ ...ok, password: '1234567890123' }).ok).toBe(false);
    expect(validateNewAccount({ ...ok, password: 'x1'.repeat(40) }).ok).toBe(false);
  });
});
