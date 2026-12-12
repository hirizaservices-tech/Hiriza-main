import { describe, expect, it } from 'vitest';
import { readFileSync, existsSync } from 'node:fs';
import { resolve } from 'node:path';

const root = resolve(import.meta.dirname, '..');
const read = (path: string) => readFileSync(resolve(root, path), 'utf8');

describe('Hiriza release structure', () => {
  it('uses the Vite source entry declared in the HTML shell', () => {
    expect(read('index.html')).toContain('/src/main.tsx');
    expect(existsSync(resolve(root, 'src/main.tsx'))).toBe(true);
    expect(existsSync(resolve(root, 'public/favicon.svg'))).toBe(true);
  });
  it('keeps the product name and current positioning', () => {
    expect(read('index.html')).toMatch(/<title>Hiriza/);
    // Trust Violet Pro landing (palette PDF p.1): "Learn. Grow. Get Hired." headline,
    // the company line kept in the footer, and the sample card still labelled as sample.
    const hero = read('src/pages/landing/Hero.tsx');
    expect(hero).toContain('Learn. Grow.');
    expect(hero).toContain('Get Hired.');
    expect(hero).toContain('Sample, not real data');
    expect(read('src/components/SiteFooter.tsx')).toContain('Build Careers. Power Ventures.');
  });
  it('keeps the five supported career tracks', () => {
    const tracks = read('src/config/tracks.ts');
    for (const name of ['AI/ML Engineer', 'Software Development Engineer', 'Data Science', 'VLSI Engineer', 'Cybersecurity Engineer']) expect(tracks).toContain(name);
  });
  it('ships reduced-motion support and CSS route/reveal animations', () => {
    const css = read('src/index.css');
    expect(css).toContain('prefers-reduced-motion: reduce');
    expect(css).toContain('@keyframes page-arrive');
    expect(css).toContain('.reveal[data-visible="true"]');
  });
  it('does not depend on experimental React ViewTransition exports', () => {
    const files = ['src/components/transitions/PageTransition.tsx', 'src/components/transitions/SharedTransition.tsx', 'src/components/transitions/DirectionalTransition.tsx'];
    for (const file of files) expect(read(file)).not.toMatch(/import\s*\{[^}]*ViewTransition/);
    expect(read('src/components/transitions/PageTransition.tsx')).toContain('data-navigation-direction={direction}');
  });
  it('includes the Supabase shared modules, Edge Functions, and ordered migrations used by active pages', () => {
    for (const file of [
      'supabase/functions/_shared/accountRules.ts',
      'supabase/functions/_shared/interview.ts',
      'supabase/functions/_shared/llm.ts',
      'supabase/functions/admin-create-user/index.ts',
      'supabase/functions/interview-turn/index.ts',
      'supabase/functions/score-ai-interview/index.ts',
      'supabase/migrations/0001_foundation.sql',
      'supabase/migrations/0007_voice_camera_integrity.sql',
    ]) expect(existsSync(resolve(root, file))).toBe(true);
  });
  it('keeps the npm scripts free of missing script targets', () => {
    const pkg = JSON.parse(read('package.json'));
    expect(pkg.scripts['bundle:function']).toBeUndefined();
    expect(pkg.scripts.build).toContain('vite build');
    expect(pkg.scripts.test).toBe('vitest run');
  });
  it('keeps the Supabase browser configuration example free of real credentials', () => {
    const env = read('.env.example');
    expect(env).toContain('VITE_SUPABASE_URL=https://YOUR_PROJECT.supabase.co');
    expect(env).toContain('YOUR_SUPABASE_PUBLISHABLE_OR_ANON_KEY');
    expect(env).not.toMatch(/eyJ[a-zA-Z0-9_-]{20,}/);
  });
});
