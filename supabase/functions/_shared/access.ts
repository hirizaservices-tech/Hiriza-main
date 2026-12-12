// Shared access rules for HIRIZA Edge Functions (migration 0033).
//
//  * Browser-called functions (admin-create-user, company-resume-url, interview-turn,
//    score-ai-interview) answer only the HIRIZA site's own origin. The allowed origins
//    come from the HIRIZA_APP_URL secret (comma-separated) and/or the site address an
//    administrator recorded with "Turn on background jobs" (hiriza_app_settings()).
//    With neither, browser calls are refused rather than opened to every website.
//    Requests without an Origin header (servers, curl) are not browsers; they still
//    need a valid Supabase session.
//  * Workers (send-email, send-webhooks) accept a bearer token that matches either the
//    EMAIL_WORKER_SECRET / WORKER_SECRET secret or the token kept in Supabase Vault
//    (checked by worker_token_valid(), callable by the service role only).
// Pure functions are unit-tested under Node (src/lib/edgeAccess.test.ts).

export const BASE_CORS: Record<string, string> = {
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

/** Normalises "https://a.example/, https://b.example" into distinct origins; drops anything not http(s). */
export function parseOrigins(raw: string | null | undefined): string[] {
  const out: string[] = [];
  for (const part of (raw ?? '').split(',')) {
    const v = part.trim();
    if (!v) continue;
    try {
      const u = new URL(v);
      if (u.protocol !== 'https:' && u.protocol !== 'http:') continue;
      if (!out.includes(u.origin)) out.push(u.origin);
    } catch {
      // not a URL: ignore
    }
  }
  return out;
}

export interface CorsDecision {
  /** false: refuse the request with 403. */
  allowed: boolean;
  /** headers for every response, including errors, so the browser can read the reason. */
  headers: Record<string, string>;
}

export function decideCors(requestOrigin: string | null, allowed: string[]): CorsDecision {
  if (!requestOrigin) return { allowed: true, headers: { ...BASE_CORS } };
  let origin: string;
  try {
    origin = new URL(requestOrigin).origin;
  } catch {
    return { allowed: false, headers: { ...BASE_CORS } };
  }
  if (allowed.includes(origin)) {
    return { allowed: true, headers: { ...BASE_CORS, 'Access-Control-Allow-Origin': origin, Vary: 'Origin' } };
  }
  return { allowed: false, headers: { ...BASE_CORS, Vary: 'Origin' } };
}

export function bearerToken(header: string | null): string | null {
  const m = /^Bearer\s+(\S+)$/.exec(header ?? '');
  return m ? m[1] : null;
}

export function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

/**
 * True when the token matches the configured secret (24+ characters) or, failing that,
 * the database says it is the Vault worker token.
 */
export async function workerAuthorized(
  token: string | null,
  envSecret: string | null | undefined,
  checkInDatabase: (token: string) => Promise<boolean>,
): Promise<boolean> {
  if (!token) return false;
  const secret = envSecret ?? '';
  if (secret.length >= 24 && safeEqual(token, secret)) return true;
  try {
    return await checkInDatabase(token);
  } catch {
    return false;
  }
}

type RpcClient = { rpc: (fn: string, args?: Record<string, unknown>) => PromiseLike<{ data: unknown; error: unknown }> };

let cachedOrigin: { value: string | null; at: number } | null = null;

/** Site origin recorded by an administrator (hiriza_app_settings), cached for a minute. */
export async function recordedAppOrigin(db: RpcClient): Promise<string | null> {
  if (cachedOrigin && Date.now() - cachedOrigin.at < 60_000) return cachedOrigin.value;
  let value: string | null = null;
  try {
    const { data, error } = await db.rpc('hiriza_app_settings');
    if (!error && data && typeof (data as { app_origin?: unknown }).app_origin === 'string') {
      value = parseOrigins((data as { app_origin: string }).app_origin)[0] ?? null;
    }
  } catch {
    value = null;
  }
  cachedOrigin = { value, at: Date.now() };
  return value;
}

/** Allowed browser origins: the HIRIZA_APP_URL secret plus the recorded site origin. */
export async function allowedOrigins(envValue: string | null | undefined, db: RpcClient | null): Promise<string[]> {
  const fromEnv = parseOrigins(envValue);
  const recorded = db ? await recordedAppOrigin(db) : null;
  return recorded && !fromEnv.includes(recorded) ? [...fromEnv, recorded] : fromEnv;
}

/** Base URL for links in emails and chat messages: APP_BASE_URL, else the recorded origin. */
export async function appBaseUrl(envValue: string | null | undefined, db: RpcClient): Promise<string | null> {
  const fromEnv = parseOrigins(envValue)[0];
  return fromEnv ?? (await recordedAppOrigin(db));
}
