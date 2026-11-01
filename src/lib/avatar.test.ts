import { describe, expect, it } from 'vitest';
import { AVATAR_MAX_BYTES, initialsOf, validateAvatarFile } from './avatar';
import { validateApiKeyInput } from './apiKeys';
import { ADMIN_NAV, STUDENT_NAV } from '../config/nav';

describe('validateAvatarFile', () => {
  it('accepts small JPG, PNG, and WebP images', () => {
    for (const type of ['image/jpeg', 'image/png', 'image/webp']) expect(validateAvatarFile({ type, size: 1000 })).toBeNull();
  });
  it('rejects other types, empty files, and files over 2 MB', () => {
    expect(validateAvatarFile({ type: 'image/gif', size: 1000 })).not.toBeNull();
    expect(validateAvatarFile({ type: 'image/svg+xml', size: 1000 })).not.toBeNull();
    expect(validateAvatarFile({ type: 'application/pdf', size: 1000 })).not.toBeNull();
    expect(validateAvatarFile({ type: 'image/png', size: 0 })).not.toBeNull();
    expect(validateAvatarFile({ type: 'image/png', size: AVATAR_MAX_BYTES + 1 })).not.toBeNull();
    expect(validateAvatarFile({ type: 'image/png', size: AVATAR_MAX_BYTES })).toBeNull();
  });
});

describe('initialsOf', () => {
  it('uses first and last initials', () => {
    expect(initialsOf('Asha Patel')).toBe('AP');
    expect(initialsOf('  asha  kumar  patel ')).toBe('AP');
    expect(initialsOf('Asha')).toBe('A');
    expect(initialsOf('')).toBe('?');
    expect(initialsOf(null)).toBe('?');
  });
});

describe('validateApiKeyInput', () => {
  it('accepts a plausible key and rejects bad input', () => {
    expect(validateApiKeyInput('AIzaSy-0123456789-abcdefghij')).toBeNull();
    expect(validateApiKeyInput('')).not.toBeNull();
    expect(validateApiKeyInput('short')).not.toBeNull();
    expect(validateApiKeyInput('has a space inside of the key 1234')).not.toBeNull();
    expect(validateApiKeyInput('x'.repeat(301))).not.toBeNull();
  });
});

describe('navigation menus', () => {
  it('student menu has the required items and no courses', () => {
    const labels = STUDENT_NAV.map((n) => n.label);
    for (const l of ['Overview', 'Profile', 'Online assessment', 'AI interview', 'Human interview', 'Scores']) expect(labels).toContain(l);
    expect(labels.join(' ')).not.toMatch(/course/i);
  });
  it('admin menu has the key sections and no student-profile section', () => {
    const labels = ADMIN_NAV.map((n) => n.label);
    for (const l of ['API keys', 'AI interviews', 'Human interviews', 'Assessment scores', 'Audit log', 'Settings', 'Accounts']) expect(labels).toContain(l);
    expect(labels.join(' ')).not.toMatch(/course|student profile|students/i);
  });
  it('every route is unique', () => {
    for (const nav of [STUDENT_NAV, ADMIN_NAV]) expect(new Set(nav.map((n) => n.to)).size).toBe(nav.length);
  });
});
