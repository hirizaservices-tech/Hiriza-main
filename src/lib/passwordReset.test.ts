import { describe, expect, it } from 'vitest';
import { cooldownRemaining, recoveryLinkProblem, resetRedirectUrl } from './passwordReset';

describe('resetRedirectUrl', () => {
  it('points at the reset page on the same origin', () => {
    expect(resetRedirectUrl('https://app.hiriza.test')).toBe('https://app.hiriza.test/reset-password');
    expect(resetRedirectUrl('http://localhost:5173/')).toBe('http://localhost:5173/reset-password');
  });
});

describe('recoveryLinkProblem', () => {
  it('is quiet for a normal recovery link', () => {
    expect(recoveryLinkProblem('#access_token=x&type=recovery')).toBeNull();
    expect(recoveryLinkProblem('', '?code=abc')).toBeNull();
  });
  it('explains an expired or reused link', () => {
    expect(recoveryLinkProblem('#error=access_denied&error_code=otp_expired&error_description=x')).toContain('expired');
  });
  it('explains any other error, from the fragment or the query', () => {
    expect(recoveryLinkProblem('#error=server_error')).toContain('not valid');
    expect(recoveryLinkProblem('', '?error=access_denied&error_code=bad_jwt')).toContain('not valid');
  });
});

describe('cooldownRemaining', () => {
  it('counts down from 60 seconds', () => {
    expect(cooldownRemaining(null, 1000)).toBe(0);
    expect(cooldownRemaining(0, 1000)).toBe(59);
    expect(cooldownRemaining(0, 60_000)).toBe(0);
    expect(cooldownRemaining(0, 90_000)).toBe(0);
  });
});
