import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import App from './App';
import { AuthProvider } from './auth/AuthProvider';
import { TRACKS } from './config/tracks';

function render(path: string): string {
  return renderToStaticMarkup(
    <MemoryRouter initialEntries={[path]}>
      <AuthProvider>
        <App />
      </AuthProvider>
    </MemoryRouter>,
  );
}

describe('landing page content rules', () => {
  const html = render('/');
  it('uses the current slogan and not the old one', () => {
    expect(html).toContain('Build Careers.');
    expect(html).toContain('Power Ventures.');
    expect(html).not.toContain('Grow Skills');
  });
  it('shows exactly the five initial tracks', () => {
    expect(TRACKS.map((t) => t.name)).toEqual([
      'AI/ML Engineer', 'Software Development Engineer', 'Data Science', 'VLSI Engineer', 'Cybersecurity Engineer',
    ]);
    for (const t of TRACKS) expect(html).toContain(t.name);
    expect(html).not.toMatch(/UI\/UX/i);
  });
  it('has no course features or fabricated claims', () => {
    expect(html).not.toMatch(/\bcourses?\b/i);
    expect(html).not.toMatch(/testimonial/i);
  });
  it('labels the hero record as sample data', () => {
    expect(html).toContain('Sample, not real data');
  });
  it('marks unbuilt steps as in development', () => {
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
    for (const path of ['/student', '/student/profile', '/student/online-assessment', '/student/ai-interview', '/student/human-interview', '/student/scores', '/student/session/11111111-1111-1111-1111-111111111111', '/admin', '/admin/accounts', '/admin/settings', '/admin/question-bank', '/admin/api-keys', '/admin/ai-interviews', '/admin/human-interviews', '/admin/scores', '/admin/audit', '/company', '/startup', '/interviewer']) {
      const html = render(path);
      expect(html).toContain('The backend isn’t connected yet');
      expect(html).not.toContain('Profile picture');
      expect(html).not.toContain('Administration');
      expect(html).not.toContain('API keys');
    }
  });
  it('unknown routes show a not-found page', () => {
    expect(render('/nope')).toContain('We can’t find that page');
  });
});
