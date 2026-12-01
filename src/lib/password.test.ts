import { describe, expect, it } from 'vitest';
import { generatePassword } from './password';
import { validateNewAccount } from '../../supabase/functions/_shared/accountRules.ts';

describe('generatePassword', () => {
  it('has the requested length with letters and numbers', () => {
    for (let i = 0; i < 50; i++) {
      const pw = generatePassword(14);
      expect(pw).toHaveLength(14);
      expect(pw).toMatch(/[A-Za-z]/);
      expect(pw).toMatch(/\d/);
    }
  });
  it('does not repeat', () => {
    const set = new Set(Array.from({ length: 30 }, () => generatePassword()));
    expect(set.size).toBe(30);
  });
  it('always satisfies the account password rule', () => {
    for (let i = 0; i < 50; i++) {
      const r = validateNewAccount({ email: 'a@b.co', fullName: 'X', role: 'company', password: generatePassword() });
      expect(r.ok).toBe(true);
    }
  });
});
