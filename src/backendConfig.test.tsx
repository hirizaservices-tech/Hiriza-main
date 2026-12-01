import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { readFileSync } from 'node:fs';
import { join } from 'node:path';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';

/**
 * Regression: copying .env.example to .env.local without editing it used to count as
 * "configured" (the check looked for YOUR-PROJECT, the file says YOUR_PROJECT), so the app
 * showed a live login that could never work. It must show the not-connected state instead.
 */
function exampleValue(name: string): string {
  const text = readFileSync(join(__dirname, '../.env.example'), 'utf8');
  const line = text.split(/\r?\n/).find((l) => l.startsWith(`${name}=`));
  if (!line) throw new Error(`${name} missing from .env.example`);
  return line.slice(name.length + 1).trim();
}

async function load(url: string | undefined, key: string | undefined) {
  vi.resetModules();
  if (url !== undefined) vi.stubEnv('VITE_SUPABASE_URL', url);
  if (key !== undefined) vi.stubEnv('VITE_SUPABASE_ANON_KEY', key);
  const lib = await import('./lib/supabase');
  const { default: App } = await import('./App');
  const { AuthProvider } = await import('./auth/AuthProvider');
  const html = (path: string) =>
    renderToStaticMarkup(
      <MemoryRouter initialEntries={[path]}>
        <AuthProvider>
          <App />
        </AuthProvider>
      </MemoryRouter>,
    );
  return { lib, html };
}

beforeEach(() => vi.unstubAllEnvs());
afterEach(() => vi.unstubAllEnvs());

describe('backend configuration at startup', () => {
  it('keeps the unconfigured state when .env.example is copied unchanged', async () => {
    const { lib, html } = await load(exampleValue('VITE_SUPABASE_URL'), exampleValue('VITE_SUPABASE_ANON_KEY'));
    expect(lib.isBackendConfigured).toBe(false);
    expect(lib.supabase).toBeNull();
    expect(html('/student')).toContain('The backend isn’t connected yet');
  });

  it('does not crash the app on a malformed URL (createClient would throw)', async () => {
    const { lib, html } = await load('not a url', 'sb_publishable_0123456789abcdef');
    expect(lib.isBackendConfigured).toBe(false);
    expect(html('/student')).toContain('The backend isn’t connected yet');
  });

  it('still creates the client for a valid configuration', async () => {
    const { lib } = await load('https://abcdefghijklmnopqrst.supabase.co', 'sb_publishable_0123456789abcdef');
    expect(lib.isBackendConfigured).toBe(true);
    expect(lib.supabase).not.toBeNull();
  });
});
