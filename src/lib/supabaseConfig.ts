// Pure validation of the browser's Supabase settings. No import.meta and no client here, so
// every case (missing, empty, placeholder, malformed, valid) is unit-tested directly.

export interface SupabaseEnv {
  VITE_SUPABASE_URL?: string;
  VITE_SUPABASE_ANON_KEY?: string;
}

export type SupabaseConfig =
  | { configured: true; url: string; anonKey: string }
  | { configured: false; reason: SupabaseConfigProblem };

export type SupabaseConfigProblem =
  | 'missing_url'
  | 'missing_key'
  | 'placeholder_url'
  | 'placeholder_key'
  | 'invalid_url'
  | 'secret_key';

/**
 * Markers used by .env.example and by the setup instructions. A value containing any of these
 * was copied from a template and never filled in, so the app must stay in its unconfigured state
 * instead of trying to reach a host that does not exist.
 */
const PLACEHOLDER_MARKERS = [
  'your_project', // .env.example: https://YOUR_PROJECT.supabase.co
  'your-project', // https://YOUR-PROJECT.supabase.co, https://<your-project-id>.supabase.co
  'your_supabase', // .env.example: YOUR_SUPABASE_PUBLISHABLE_OR_ANON_KEY
  'your-supabase',
];

function looksLikePlaceholder(value: string): boolean {
  const v = value.toLowerCase();
  if (PLACEHOLDER_MARKERS.some((m) => v.includes(m))) return true;
  // Template brackets, e.g. https://<project>.supabase.co or <anon key>.
  if (v.includes('<') || v.includes('>')) return true;
  // A truncated example such as "eyJhbGciOi..." from the docs.
  if (v.endsWith('...') || v.includes('…')) return true;
  return false;
}

/**
 * Mirrors the check @supabase/supabase-js runs in createClient(), which THROWS on a bad URL.
 * Rejecting the value here keeps a typo in .env.local from crashing the whole app at startup.
 */
function isUsableUrl(value: string): boolean {
  if (!/^https?:\/\//i.test(value)) return false;
  try {
    const u = new URL(value);
    return Boolean(u.hostname);
  } catch {
    return false;
  }
}

/** Decodes the role claim of a legacy JWT key without verifying it (it is only a guard). */
function jwtRole(key: string): string | null {
  const parts = key.split('.');
  if (parts.length !== 3) return null;
  try {
    const b64 = parts[1].replace(/-/g, '+').replace(/_/g, '/');
    const padded = b64 + '='.repeat((4 - (b64.length % 4)) % 4);
    const payload = JSON.parse(atob(padded)) as { role?: unknown };
    return typeof payload.role === 'string' ? payload.role : null;
  } catch {
    return null;
  }
}

/**
 * A secret or service-role key bypasses Row Level Security. It must never be bundled into the
 * browser, so the app refuses to start with one instead of quietly running with full access.
 */
function isSecretKey(key: string): boolean {
  if (key.startsWith('sb_secret_')) return true;
  return jwtRole(key) === 'service_role';
}

export function resolveSupabaseConfig(env: SupabaseEnv): SupabaseConfig {
  const url = typeof env.VITE_SUPABASE_URL === 'string' ? env.VITE_SUPABASE_URL.trim() : '';
  const anonKey = typeof env.VITE_SUPABASE_ANON_KEY === 'string' ? env.VITE_SUPABASE_ANON_KEY.trim() : '';

  if (!url) return { configured: false, reason: 'missing_url' };
  if (looksLikePlaceholder(url)) return { configured: false, reason: 'placeholder_url' };
  if (!isUsableUrl(url)) return { configured: false, reason: 'invalid_url' };
  if (!anonKey) return { configured: false, reason: 'missing_key' };
  if (looksLikePlaceholder(anonKey)) return { configured: false, reason: 'placeholder_key' };
  if (isSecretKey(anonKey)) return { configured: false, reason: 'secret_key' };

  return { configured: true, url, anonKey };
}

/** Developer-facing explanation, logged once at startup. Never includes the key itself. */
export function describeConfigProblem(reason: SupabaseConfigProblem): string {
  switch (reason) {
    case 'missing_url':
      return 'VITE_SUPABASE_URL is not set. Copy .env.example to .env.local and fill it in.';
    case 'missing_key':
      return 'VITE_SUPABASE_ANON_KEY is not set. Copy .env.example to .env.local and fill it in.';
    case 'placeholder_url':
      return 'VITE_SUPABASE_URL still holds the placeholder from .env.example. Set your project URL.';
    case 'placeholder_key':
      return 'VITE_SUPABASE_ANON_KEY still holds the placeholder from .env.example. Set your publishable/anon key.';
    case 'invalid_url':
      return 'VITE_SUPABASE_URL is not a valid http(s) URL.';
    case 'secret_key':
      return 'VITE_SUPABASE_ANON_KEY is a secret/service-role key. Only the publishable/anon key may be used in the browser.';
  }
}
