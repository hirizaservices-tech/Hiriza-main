import { describe, expect, it } from 'vitest';
import { completionPercent, profileChecklist, type CompletionInput } from './profileCompletion';

const empty: CompletionInput = {
  fullName: '', college: '', degree: '', branch: '', graduationYear: null, careerTrackId: null,
  skillCount: 0, projectCount: 0, hasResume: false, hasLink: false,
};

describe('profile completion', () => {
  it('is 0% for an empty profile', () => {
    expect(completionPercent(profileChecklist(empty))).toBe(0);
  });
  it('is 100% when everything is filled', () => {
    const full: CompletionInput = {
      fullName: 'A', college: 'B', degree: 'C', branch: 'D', graduationYear: 2027,
      careerTrackId: 'x', skillCount: 3, projectCount: 1, hasResume: true, hasLink: true,
    };
    expect(completionPercent(profileChecklist(full))).toBe(100);
  });
  it('needs three skills to count', () => {
    const items = profileChecklist({ ...empty, skillCount: 2 });
    expect(items.find((i) => i.key === 'skills')?.done).toBe(false);
  });
  it('requires both degree and branch', () => {
    const items = profileChecklist({ ...empty, degree: 'B.Tech' });
    expect(items.find((i) => i.key === 'degree')?.done).toBe(false);
  });
});
