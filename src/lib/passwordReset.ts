/**
 * Helpers for the self-service password reset (Supabase Auth recovery emails).
 * Pure functions so they can be unit-tested without a browser or a backend.
 */

/** Path the recovery email links back to. Must be in Supabase Auth → URL Configuration → Redirect URLs. */
export const RESET_PASSWORD_PATH = '/reset-password';

/** Seconds a person waits before asking for another reset email from the same page. */
export const RESET_REQUEST_COOLDOWN_SECONDS = 60;

/** Builds the redirect URL from the page's own origin, never from user input. */
export function resetRedirectUrl(origin: string): string {
  return origin.replace(/\/+$/, '') + RESET_PASSWORD_PATH;
}

/**
 * Supabase reports an unusable recovery link in the URL fragment or query, for example
 * `#error=access_denied&error_code=otp_expired&error_description=Email+link+is+invalid+or+has+expired`.
 * Returns a plain message for the person, or null when the URL carries no error.
 */
export function recoveryLinkProblem(hash: string, search = ''): string | null {
  const params = new URLSearchParams(hash.replace(/^#/, ''));
  const query = new URLSearchParams(search.replace(/^\?/, ''));
  const code = params.get('error_code') ?? query.get('error_code');
  const error = params.get('error') ?? query.get('error');
  if (!code && !error) return null;
  if (code === 'otp_expired') return 'This reset link has expired or was already used. Ask for a new one.';
  return 'This reset link is not valid. Ask for a new one.';
}

/** Whole seconds left before another request is allowed, never negative. */
export function cooldownRemaining(lastSentAt: number | null, now: number): number {
  if (lastSentAt === null) return 0;
  const left = RESET_REQUEST_COOLDOWN_SECONDS - Math.floor((now - lastSentAt) / 1000);
  return left > 0 ? left : 0;
}
