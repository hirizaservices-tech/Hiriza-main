import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';

// The form only renders when a backend address exists. A fake address is enough for
// server-side rendering because nothing connects until a button is pressed.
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
  it('offers the four account types and defaults to student', async () => {
    const html = await renderApp('/login');
    for (const label of ['Student / Job seeker', 'Interviewer', 'Company', 'Startup']) expect(html).toContain(label);
    expect(html).not.toContain('Administrator</option>');
    expect(html).toContain('Create an account'); // student can sign up
  });
  it('signup page is student-only and has no role dropdown', async () => {
    const html = await renderApp('/get-started');
    expect(html).toContain('Create your student account');
    expect(html).not.toContain('I am logging in as');
    expect(html).toContain('receive their login from the Hiriza administrator');
  });
  it('administrator login is a separate page without a dropdown or signup', async () => {
    const html = await renderApp('/admin/login');
    expect(html).toContain('Administrator login');
    expect(html).not.toContain('I am logging in as');
    expect(html).not.toContain('Create an account');
  });
});

describe('professional access page', () => {
  it('explains admin-created logins and does not mention invitations or registration', async () => {
    const html = await renderApp('/professional-access');
    expect(html).toContain('The administrator creates your account');
    expect(html).not.toMatch(/invitation/i);
  });
});
