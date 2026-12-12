import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';

/**
 * These tests cover the registration split the Company Side needs: a personal
 * (job seeker) account and a work (employer) account are created through the
 * same door but are not the same thing, and a work account must be told plainly
 * that confirming an email grants it nothing.
 *
 * The form only renders when a backend address exists. A fake address is enough
 * for server-side rendering because nothing connects until a button is pressed.
 */
async function renderApp(path: string): Promise<string> {
  vi.resetModules();
  vi.stubEnv('VITE_SUPABASE_URL', 'https://example-project.supabase.co');
  vi.stubEnv('VITE_SUPABASE_ANON_KEY', 'test-anon-key');
  const { default: App } = await import('./App');
  const { AuthProvider } = await import('./auth/AuthProvider');
  return renderToStaticMarkup(
    <MemoryRouter initialEntries={[path]}>
      <AuthProvider>
        <App />
      </AuthProvider>
    </MemoryRouter>,
  );
}

beforeEach(() => vi.unstubAllEnvs());
afterEach(() => vi.unstubAllEnvs());

describe('login page with a configured backend', () => {
  it('is one door for every kind of account, with no role to pick', async () => {
    const html = await renderApp('/login');
    expect(html).toContain('Log in to Hiriza');
    expect(html).toContain('type="password"');
    // The old role dropdown is gone: the server decides where each account goes.
    expect(html).not.toContain('I am logging in as');
    expect(html).toContain('We take you to the right place automatically');
  });

  it('points employers at the work account route', async () => {
    const html = await renderApp('/login');
    expect(html).toContain('Create a work account');
    expect(html).toContain('/get-started?kind=work');
  });
});

describe('signup distinguishes a personal account from a work account', () => {
  it('offers both kinds and defaults to the job seeker', async () => {
    const html = await renderApp('/get-started');
    expect(html).toContain('What kind of account?');
    expect(html).toContain('Job seeker');
    expect(html).toContain('Employer');
    expect(html).toContain('Create your account');
    // The job seeker form does not ask for an organization.
    expect(html).not.toContain('Organization name');
  });

  it('asks a work account for its organization and for authority to hire', async () => {
    const html = await renderApp('/get-started?kind=work');
    expect(html).toContain('Create a work account');
    expect(html).toContain('Organization name');
    expect(html).toContain('Email');
    expect(html).not.toContain('free-mail domains cannot receive verified company status');
    expect(html).toContain('I am authorised to hire for this organization');
  });

  it('tells a work account that email confirmation alone grants nothing', async () => {
    const html = await renderApp('/get-started?kind=work');
    expect(html).toContain('Verification comes next');
    expect(html).toMatch(/grants nothing on its own/i);
    expect(html).toMatch(/administrator approves/i);
  });

  it('never offers to create an administrator account', async () => {
    for (const path of ['/get-started', '/get-started?kind=work', '/login']) {
      const html = await renderApp(path);
      expect(html).not.toMatch(/create (an )?administrator/i);
    }
  });
});

describe('administrator login', () => {
  it('is a separate page with no account-type choice and no signup', async () => {
    const html = await renderApp('/admin/login');
    expect(html).toContain('Administrator login');
    expect(html).not.toContain('What kind of account?');
    expect(html).not.toContain('Create an account');
    expect(html).not.toContain('Create a work account');
  });
});

describe('professional access page', () => {
  it('explains that employers self-register and are then verified', async () => {
    const html = await renderApp('/professional-access');
    expect(html).toContain('Create a work account');
    expect(html).toMatch(/verify your business/i);
    expect(html).toMatch(/Gmail is supported/i);
    expect(html).toMatch(/does not grant company access on its own/i);
  });

  it('still explains that interviewer logins come from the administrator', async () => {
    const html = await renderApp('/professional-access');
    expect(html).toContain('Interviewer and startup logins');
    expect(html).toMatch(/administrator creates each\s+one/i);
  });
});
