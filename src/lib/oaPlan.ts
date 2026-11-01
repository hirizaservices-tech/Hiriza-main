export interface OaPlan { easy: number; medium: number; hard: number }

/** Mirrors the database's oa_plan(): how many questions of each difficulty one attempt uses. */
export function oaPlan(count: number, easyPct: number, mediumPct: number): OaPlan {
  const easy = Math.round((count * easyPct) / 100);
  const medium = Math.round((count * mediumPct) / 100);
  return { easy, medium, hard: count - easy - medium };
}

/** Quick check on pasted settings. Returns a message, or null when valid. */
export function planProblem(plan: OaPlan): string | null {
  return plan.hard < 0 ? 'Easy and medium add up to more than 100%.' : null;
}

export function formatClock(totalSeconds: number): string {
  const s = Math.max(0, Math.floor(totalSeconds));
  const m = Math.floor(s / 60);
  return `${String(m).padStart(2, '0')}:${String(s % 60).padStart(2, '0')}`;
}
