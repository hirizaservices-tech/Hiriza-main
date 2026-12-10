import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import { TRACKS } from './config/tracks';

// Load the application only after clearing Vite's Supabase variables. This uses
// the real configuration resolver and keeps this no-backend suite independent
// of a developer's local .env/.env.local file.
let render: (path: string) => string = () => {
  throw new Error('The app test renderer was not initialized.');
};

beforeAll(async () => {
  vi.stubEnv('VITE_SUPABASE_URL', '');
  vi.stubEnv('VITE_SUPABASE_ANON_KEY', '');
  vi.stubEnv('VITE_ENABLE_PHONE_OTP', 'false');
  vi.resetModules();

  const [{ default: App }, { AuthProvider }] = await Promise.all([
    import('./App'),
    import('./auth/AuthProvider'),
  ]);

  render = (path: string) => renderToStaticMarkup(
    <MemoryRouter initialEntries={[path]}>
      <AuthProvider>
        <App />
      </AuthProvider>
    </MemoryRouter>,
  );
});

afterAll(() => vi.unstubAllEnvs());

describe('landing page content rules', () => {
  it('uses the current headline and slogan and not the old one', () => {
    const html = render('/');
    expect(html).toContain('Learn. Grow.');
    expect(html).toContain('Get Hired.');
    expect(html).toContain('Build Careers.');
    expect(html).toContain('Power Ventures.');
    expect(html).not.toContain('Grow Skills');
  });
  it('shows exactly the five initial tracks', () => {
    const html = render('/');
    expect(TRACKS.map((t) => t.name)).toEqual([
      'AI/ML Engineer', 'Software Development Engineer', 'Data Science', 'VLSI Engineer', 'Cybersecurity Engineer',
    ]);
    for (const t of TRACKS) expect(html).toContain(t.name);
    expect(html).not.toMatch(/UI\/UX/i);
  });
  it('has no course features or fabricated claims', () => {
    const html = render('/');
    expect(html).not.toMatch(/\bcourses?\b/i);
    expect(html).not.toMatch(/testimonial/i);
  });
  it('labels the hero record as sample data', () => {
    const html = render('/');
    expect(html).toContain('Sample, not real data');
  });
  it('marks unbuilt steps as in development', () => {
    const html = render('/');
    expect(html).toContain('In development');
  });
});

describe('without a configured backend', () => {
  it('login explains the missing backend instead of faking sign-in', () => {
    const html = render('/login');
    expect(html).toContain('The backend isn’t connected yet');
    expect(html).not.toContain('type="password"');
  });
  it('protected routes never render dashboard content', () => {
    for (const path of [
      '/student', '/student/profile', '/student/online-assessment', '/student/ai-interview',
      '/student/human-interview', '/student/scores',
      '/student/session/11111111-1111-1111-1111-111111111111',
      // Candidate Side additions for the Company Side integration.
      '/student/jobs', '/student/jobs/11111111-1111-1111-1111-111111111111',
      '/student/applications', '/student/interviews', '/student/messages',
      '/admin', '/admin/accounts', '/admin/companies', '/admin/settings', '/admin/question-bank',
      '/admin/api-keys', '/admin/ai-interviews', '/admin/human-interviews', '/admin/scores',
      '/admin/audit',
      // Company Side.
      '/company', '/company/onboarding', '/company/jobs', '/company/jobs/new',
      '/company/applicants', '/company/team', '/company/profile', '/company/settings',
      '/startup', '/interviewer',
    ]) {
      const html = render(path);
      expect(html, path).toContain('The backend isn’t connected yet');
      expect(html, path).not.toContain('Profile picture');
      expect(html, path).not.toContain('Administration');
      expect(html, path).not.toContain('API keys');
    }
  });

  /**
   * The Company Side must never render a recruitment workspace to an
   * unauthenticated visitor. Without a backend there is no session at all, so
   * these pages have to stop at the guard rather than showing a shell.
   */
  it('company routes show no recruitment data without a backend', () => {
    for (const path of [
      '/company', '/company/jobs', '/company/applicants', '/company/team',
      '/company/profile', '/company/settings',
    ]) {
      const html = render(path);
      expect(html, path).not.toContain('Find candidates');
      expect(html, path).not.toContain('Hiring funnel');
      expect(html, path).not.toContain('Post a job');
      expect(html, path).not.toContain('Talent pool');
    }
  });

  it('deferred Company V2/V3 routes remain unavailable in the MVP', () => {
    for (const path of [
      '/company/candidates',
      '/company/talent-pool',
      '/company/interviews',
      '/company/messages',
      '/company/analytics',
    ]) {
      expect(render(path), path).toContain('We can’t find that page');
    }
  });

  it('unknown routes show a not-found page', () => {
    expect(render('/nope')).toContain('We can’t find that page');
  });
});
