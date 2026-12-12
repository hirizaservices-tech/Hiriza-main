import { describe, expect, it } from 'vitest';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { jobSearchTarget } from './pages/landing/Hero';
import { jobLink } from './pages/landing/LatestJobs';

const css = readFileSync(resolve(import.meta.dirname, 'index.css'), 'utf8');

// Hiriza_Final_Color_Palette.pdf ("Trust Violet Pro"), page 8 developer handoff.
const PALETTE: Record<string, string> = {
  '--violet': '#6D3AD6', '--violet-hover': '#5A2DB5', '--violet-pressed': '#3F2080', '--violet-100': '#E4DAFA', '--violet-50': '#F3EEFD',
  '--magenta': '#C026C8', '--ink': '#0B1230', '--body': '#4A5068', '--muted': '#626880',
  '--bg': '#FFFFFF', '--bg-soft': '#F8F6FE', '--bg-lavender': '#F3EEFD', '--border': '#E2DCF3', '--border-strong': '#CFC8E6',
  '--pass': '#4FB5A5', '--pass-hover': '#419487', '--pass-100': '#CAE9E4', '--pass-800': '#2B6B60',
  '--gap': '#F2A65A', '--gap-hover': '#C6884A', '--gap-100': '#FBE4CE', '--gap-800': '#8A5420',
  '--error': '#B42332', '--error-fill': '#C8323F', '--error-bg': '#FDE8EA',
  '--disabled-bg': '#ECEAF3', '--disabled-text': '#9A98AD',
};

const rule = (selector: string) => {
  const i = css.indexOf(`${selector} {`);
  if (i < 0) throw new Error(`missing rule ${selector}`);
  return css.slice(i, css.indexOf('}', i));
};

describe('Trust Violet Pro design tokens', () => {
  it('defines every official colour with its exact hex value in :root', () => {
    const root = css.slice(css.indexOf(':root {'), css.indexOf('}', css.indexOf(':root {')));
    for (const [name, hex] of Object.entries(PALETTE)) expect(root, name).toContain(`${name}: ${hex};`);
    expect(root).toContain('--brand-gradient: linear-gradient(135deg, #C026C8, #6D3AD6);');
  });
  it('keeps the legacy utility names mapped onto the palette', () => {
    expect(css).toContain('--color-brand: #6D3AD6;');
    expect(css).toContain('--color-ink: #0B1230;');
    expect(css).toContain('--color-line: #E2DCF3;');
    expect(css).toContain('--color-success: #2B6B60;'); // text use, so the dark teal
  });
  it('primary is the gradient pill with white text, hover and pressed in violet', () => {
    expect(rule('.btn-primary')).toContain('background: var(--brand-gradient)');
    expect(rule('.btn-primary:hover:not(:disabled)')).toContain('#5A2DB5');
    expect(rule('.btn-primary:active:not(:disabled)')).toContain('#3F2080');
  });
  it('teal and apricot buttons use ink text, never white', () => {
    expect(rule('.btn-pass')).toContain('color: #0B1230');
    expect(rule('.btn-gap')).toContain('color: #0B1230');
  });
  it('chips use the dark text on light tint pairs from the PDF', () => {
    expect(css).toMatch(/\.chip-good, \.chip-pass \{ color: var\(--pass-800\); background: var\(--pass-100\); \}/);
    expect(css).toMatch(/\.chip-warn, \.chip-gap \{ color: var\(--gap-800\); background: var\(--gap-100\); \}/);
  });
  it('inputs focus with a violet border and the 3px rgba(109,58,214,.25) ring', () => {
    expect(css).toContain('--focus-ring: 0 0 0 3px rgba(109, 58, 214, .25);');
    expect(rule('.input:focus, .field-control:focus')).toContain('border-color: var(--violet)');
  });
  it('puts component classes in a cascade layer so Tailwind utilities (md:hidden …) win', () => {
    expect(css).toMatch(/@layer components \{\s*\/\* --- Buttons/);
  });
  it('enforces light-only theme with no dark mode rules', () => {
    expect(css).toContain('color-scheme: light;');
    expect(css).not.toContain('.dark');
  });
});

describe('landing links into the candidate workspace', () => {
  it('sends a signed-in candidate straight to the job search', () => {
    expect(jobSearchTarget('data analyst', 'student', true)).toBe('/student/jobs?q=data%20analyst');
    expect(jobSearchTarget('   ', 'student', true)).toBe('/student/jobs');
  });
  it('sends everyone else through login and back again', () => {
    expect(jobSearchTarget('sql', null, false)).toBe('/login?next=%2Fstudent%2Fjobs%3Fq%3Dsql');
    expect(jobSearchTarget('sql', 'company', true)).toBe('/login?next=%2Fstudent%2Fjobs%3Fq%3Dsql');
  });
  it('caps the query length', () => {
    expect(jobSearchTarget('x'.repeat(500), 'student', true)).toBe(`/student/jobs?q=${'x'.repeat(120)}`);
  });
  it('builds job links the same way', () => {
    expect(jobLink('abc', 'student', true)).toBe('/student/jobs/abc');
    expect(jobLink(null, null, false)).toBe('/login?next=%2Fstudent%2Fjobs');
  });
});
