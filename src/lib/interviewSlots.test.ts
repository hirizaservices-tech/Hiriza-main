import { describe, expect, it } from 'vitest';
import { parseSuggestedSlots } from './interviewSlots';

const now = new Date('2026-12-01T10:00:00Z');

describe('parseSuggestedSlots', () => {
  it('ignores blank fields and returns sorted, distinct UTC times', () => {
    const r = parseSuggestedSlots(['2026-12-05T12:00:00Z', '', '2026-12-03T09:30:00Z', '2026-12-05T12:00:20Z'], now);
    expect(r.error).toBeNull();
    expect(r.slots).toEqual(['2026-12-03T09:30:00.000Z', '2026-12-05T12:00:00.000Z']);
  });
  it('refuses more than three times', () => {
    const r = parseSuggestedSlots(
      ['2026-12-03T09:00Z', '2026-12-04T09:00Z', '2026-12-05T09:00Z', '2026-12-06T09:00Z'], now);
    expect(r.error).toContain('at most three');
  });
  it('refuses times less than an hour away or more than 60 days away', () => {
    expect(parseSuggestedSlots(['2026-12-01T10:30:00Z'], now).error).toContain('an hour');
    expect(parseSuggestedSlots(['2027-02-15T10:00:00Z'], now).error).toContain('60 days');
  });
  it('refuses text that is not a date', () => {
    expect(parseSuggestedSlots(['next tuesday'], now).error).toContain('not a valid');
  });
  it('accepts no times at all (the note can carry the request)', () => {
    expect(parseSuggestedSlots(['', ''], now)).toEqual({ slots: [], error: null });
  });
});
