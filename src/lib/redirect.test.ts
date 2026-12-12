import { describe, expect, it } from 'vitest';
import { safeNextPath } from './redirect';

describe('safeNextPath', () => {
  it('keeps in-app paths, including the invitation link the app itself builds', () => {
    expect(safeNextPath('/student/jobs')).toBe('/student/jobs');
    const join = `/company/join?token=${'a'.repeat(64)}`;
    expect(safeNextPath(decodeURIComponent(encodeURIComponent(join)))).toBe(join);
  });

  it('ignores missing or empty values so the role home is used', () => {
    expect(safeNextPath(null)).toBeNull();
    expect(safeNextPath(undefined)).toBeNull();
    expect(safeNextPath('')).toBeNull();
  });

  it('refuses anything that could leave the site', () => {
    for (const bad of ['https://evil.example', '//evil.example', '/\\evil.example', 'javascript:alert(1)', 'evil.example/x', '/ok\nSet-Cookie:x']) {
      expect(safeNextPath(bad)).toBeNull();
    }
  });
});
