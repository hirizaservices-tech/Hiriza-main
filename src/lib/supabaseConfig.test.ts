import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { describeConfigProblem, resolveSupabaseConfig, type SupabaseConfigProblem } from './supabaseConfig';

// Shaped like real values, but not real credentials.
const URL_OK = 'https://abcdefghijklmnopqrst.supabase.co';
const PUBLISHABLE = 'sb_publishable_0123456789abcdefABCDEF';
const b64url = (o: object) => Buffer.from(JSON.stringify(o)).toString('base64url');
const jwt = (payload: object) => `${b64url({ alg: 'HS256', typ: 'JWT' })}.${b64url(payload)}.signature`;
const ANON_JWT = jwt({ iss: 'supabase', role: 'anon' });
const SERVICE_JWT = jwt({ iss: 'supabase', role: 'service_role' });

const reason = (env: Parameters<typeof resolveSupabaseConfig>[0]) => {
  const c = resolveSupabaseConfig(env);
  return c.configured ? 'configured' : c.reason;
};

/** Reads one VITE_ value out of .env.example the way Vite's dotenv parsing would. */
function exampleValue(name: string): string {
  const text = readFileSync(join(__dirname, '../../.env.example'), 'utf8');
  const line = text.split(/\r?\n/).find((l) => l.startsWith(`${name}=`));
  if (!line) throw new Error(`${name} missing from .env.example`);
  return line.slice(name.length + 1).trim();
}

describe('resolveSupabaseConfig', () => {
  it('treats missing values as not configured', () => {
    expect(reason({})).toBe('missing_url');
    expect(reason({ VITE_SUPABASE_URL: URL_OK })).toBe('missing_key');
  });

  it('treats empty and whitespace-only values as missing', () => {
    expect(reason({ VITE_SUPABASE_URL: '', VITE_SUPABASE_ANON_KEY: PUBLISHABLE })).toBe('missing_url');
    expect(reason({ VITE_SUPABASE_URL: '   ', VITE_SUPABASE_ANON_KEY: PUBLISHABLE })).toBe('missing_url');
    expect(reason({ VITE_SUPABASE_URL: URL_OK, VITE_SUPABASE_ANON_KEY: '  ' })).toBe('missing_key');
  });

  it('recognises the exact placeholders shipped in .env.example (regression: they were treated as configured)', () => {
    const url = exampleValue('VITE_SUPABASE_URL');
    const key = exampleValue('VITE_SUPABASE_ANON_KEY');
    expect(reason({ VITE_SUPABASE_URL: url, VITE_SUPABASE_ANON_KEY: key })).toBe('placeholder_url');
    expect(reason({ VITE_SUPABASE_URL: URL_OK, VITE_SUPABASE_ANON_KEY: key })).toBe('placeholder_key');
  });

  it('recognises other common placeholder spellings', () => {
    for (const url of [
      'https://YOUR-PROJECT.supabase.co',
      'https://your_project.supabase.co',
      'https://<your-project-id>.supabase.co',
    ]) {
      expect(reason({ VITE_SUPABASE_URL: url, VITE_SUPABASE_ANON_KEY: PUBLISHABLE })).toBe('placeholder_url');
    }
    for (const key of ['eyJhbGciOi...', '<anon key>', 'YOUR-SUPABASE-ANON-KEY']) {
      expect(reason({ VITE_SUPABASE_URL: URL_OK, VITE_SUPABASE_ANON_KEY: key })).toBe('placeholder_key');
    }
  });

  it('rejects malformed URLs instead of letting createClient() throw at startup', () => {
    for (const url of ['abcdefghijklmnopqrst.supabase.co', 'ftp://example.com', 'https://', 'http//x.supabase.co', 'https://exa mple.com']) {
      expect(reason({ VITE_SUPABASE_URL: url, VITE_SUPABASE_ANON_KEY: PUBLISHABLE })).toBe('invalid_url');
    }
  });

  it('refuses secret and service-role keys in the browser', () => {
    expect(reason({ VITE_SUPABASE_URL: URL_OK, VITE_SUPABASE_ANON_KEY: 'sb_secret_0123456789abcdef' })).toBe('secret_key');
    expect(reason({ VITE_SUPABASE_URL: URL_OK, VITE_SUPABASE_ANON_KEY: SERVICE_JWT })).toBe('secret_key');
  });

  it('accepts a valid hosted project with a publishable key or a legacy anon JWT', () => {
    expect(resolveSupabaseConfig({ VITE_SUPABASE_URL: URL_OK, VITE_SUPABASE_ANON_KEY: PUBLISHABLE })).toEqual({
      configured: true,
      url: URL_OK,
      anonKey: PUBLISHABLE,
    });
    expect(reason({ VITE_SUPABASE_URL: URL_OK, VITE_SUPABASE_ANON_KEY: ANON_JWT })).toBe('configured');
  });

  it('accepts a local Supabase stack and custom domains, and trims surrounding whitespace', () => {
    expect(reason({ VITE_SUPABASE_URL: 'http://127.0.0.1:54321', VITE_SUPABASE_ANON_KEY: ANON_JWT })).toBe('configured');
    expect(reason({ VITE_SUPABASE_URL: 'https://api.example.com/', VITE_SUPABASE_ANON_KEY: PUBLISHABLE })).toBe('configured');
    const c = resolveSupabaseConfig({ VITE_SUPABASE_URL: `  ${URL_OK}\n`, VITE_SUPABASE_ANON_KEY: ` ${PUBLISHABLE} ` });
    expect(c).toEqual({ configured: true, url: URL_OK, anonKey: PUBLISHABLE });
  });

  it('has a message for every problem, and never echoes the key', () => {
    const all: SupabaseConfigProblem[] = ['missing_url', 'missing_key', 'placeholder_url', 'placeholder_key', 'invalid_url', 'secret_key'];
    for (const r of all) {
      const msg = describeConfigProblem(r);
      expect(msg.length).toBeGreaterThan(10);
      expect(msg).not.toContain('sb_secret_');
    }
  });
});
