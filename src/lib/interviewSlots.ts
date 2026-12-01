/**
 * Candidate-suggested interview times (migration 0025). The same rules as
 * candidate_respond_interview(), checked in the browser first so mistakes show
 * next to the fields instead of after a round trip. The server checks again.
 */
export const MAX_SUGGESTED_SLOTS = 3;
const HOUR = 60 * 60 * 1000;
const DAY = 24 * HOUR;

/**
 * Turns the values of <input type="datetime-local"> (local wall-clock time, no zone)
 * into sorted, distinct UTC ISO strings, or explains what is wrong.
 */
export function parseSuggestedSlots(values: string[], now: Date): { slots: string[]; error: string | null } {
  const filled = values.map((v) => v.trim()).filter(Boolean);
  const times: number[] = [];
  for (const v of filled) {
    const t = new Date(v).getTime();
    if (Number.isNaN(t)) return { slots: [], error: 'One of the times is not a valid date and time.' };
    const minute = Math.floor(t / 60000) * 60000;
    if (!times.includes(minute)) times.push(minute);
  }
  times.sort((a, b) => a - b);
  if (times.length > MAX_SUGGESTED_SLOTS) return { slots: [], error: 'Suggest at most three times.' };
  if (times.some((t) => t < now.getTime() + HOUR)) {
    return { slots: [], error: 'Suggested times must be at least an hour from now.' };
  }
  if (times.some((t) => t > now.getTime() + 60 * DAY)) {
    return { slots: [], error: 'Suggested times must be within the next 60 days.' };
  }
  return { slots: times.map((t) => new Date(t).toISOString()), error: null };
}

/** Formats a stored slot for display in the viewer's own time zone. */
export function formatSlot(iso: string, locale?: string): string {
  return new Date(iso).toLocaleString(locale, {
    weekday: 'short', day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit',
  });
}
