import { describe, expect, it } from 'vitest';
import {
  allowedOrigins, appBaseUrl, bearerToken, decideCors, parseOrigins, safeEqual, workerAuthorized,
} from '../../supabase/functions/_shared/access';

const db = (origin: string | null, fail = false) => ({
  rpc: async () => (fail ? { data: null, error: { message: 'x' } } : { data: { app_origin: origin }, error: null }),
});

describe('parseOrigins', () => {
  it('normalises and de-duplicates origins and drops junk', () => {
    expect(parseOrigins(' https://a.example/path , https://a.example, http://localhost:5173/, ftp://x, nonsense ')).toEqual([
      'https://a.example', 'http://localhost:5173',
    ]);
    expect(parseOrigins(undefined)).toEqual([]);
  });
});

describe('decideCors', () => {
  const allowed = ['https://hiriza.example'];
  it('echoes an allowed origin only', () => {
    const d = decideCors('https://hiriza.example', allowed);
    expect(d.allowed).toBe(true);
    expect(d.headers['Access-Control-Allow-Origin']).toBe('https://hiriza.example');
  });
  it('refuses other websites and look-alikes', () => {
    expect(decideCors('https://evil.example', allowed).allowed).toBe(false);
    expect(decideCors('https://hiriza.example.evil.test', allowed).allowed).toBe(false);
    expect(decideCors('null', allowed).allowed).toBe(false);
    expect(decideCors('https://evil.example', allowed).headers['Access-Control-Allow-Origin']).toBeUndefined();
  });
  it('refuses every browser when nothing is configured', () => {
    expect(decideCors('https://hiriza.example', []).allowed).toBe(false);
  });
  it('lets non-browser callers through (they still need a session)', () => {
    expect(decideCors(null, []).allowed).toBe(true);
  });
});

describe('workerAuthorized', () => {
  const longSecret = 'x'.repeat(32);
  it('accepts the configured secret without asking the database', async () => {
    let asked = false;
    expect(await workerAuthorized(longSecret, longSecret, async () => { asked = true; return false; })).toBe(true);
    expect(asked).toBe(false);
  });
  it('falls back to the database token', async () => {
    expect(await workerAuthorized('vault-token', '', async (t) => t === 'vault-token')).toBe(true);
    expect(await workerAuthorized('wrong', '', async (t) => t === 'vault-token')).toBe(false);
  });
  it('ignores a short configured secret and fails closed on errors', async () => {
    expect(await workerAuthorized('short', 'short', async () => false)).toBe(false);
    expect(await workerAuthorized('t', '', async () => { throw new Error('db down'); })).toBe(false);
    expect(await workerAuthorized(null, longSecret, async () => true)).toBe(false);
  });
});

describe('bearerToken and safeEqual', () => {
  it('parses a bearer header', () => {
    expect(bearerToken('Bearer abc123')).toBe('abc123');
    expect(bearerToken('Basic abc')).toBeNull();
    expect(bearerToken(null)).toBeNull();
  });
  it('compares strings exactly', () => {
    expect(safeEqual('abc', 'abc')).toBe(true);
    expect(safeEqual('abc', 'abd')).toBe(false);
    expect(safeEqual('abc', 'abcd')).toBe(false);
  });
});

describe('allowedOrigins and appBaseUrl', () => {
  it('combines the secret with the recorded site origin', async () => {
    expect(await allowedOrigins('https://a.example', null)).toEqual(['https://a.example']);
  });
  it('prefers APP_BASE_URL and falls back to the recorded origin', async () => {
    expect(await appBaseUrl('https://links.example/', db(null))).toBe('https://links.example');
  });
  it('returns null when neither is known', async () => {
    expect(await appBaseUrl(undefined, db(null, true))).toBeNull();
  });
});
