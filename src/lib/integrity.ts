// Advisory integrity signals for the AI interview. Everything here runs in the student's browser, so it can be
// tampered with: these are notes for a human to read, never proof, and they never change a score by themselves.

export type IntegrityKind = 'tab_hidden' | 'window_blur' | 'camera_lost' | 'face_missing' | 'multiple_faces' | 'paste';

export interface IntegrityEvent { kind: IntegrityKind; durationMs?: number | null; detail?: number | null }

export const INTEGRITY_LABELS: Record<IntegrityKind, string> = {
  tab_hidden: 'Left the interview tab',
  window_blur: 'Switched to another window',
  camera_lost: 'Camera stopped or was blocked',
  face_missing: 'No face was seen for a while',
  multiple_faces: 'More than one face was seen',
  paste: 'Pasted text into an answer',
};

/** Turn stored counts into an ordered list for display. Unknown kinds and zero counts are dropped. */
export function summarizeIntegrity(counts: Record<string, number> | null | undefined): { kind: IntegrityKind; label: string; count: number }[] {
  const out: { kind: IntegrityKind; label: string; count: number }[] = [];
  for (const kind of Object.keys(INTEGRITY_LABELS) as IntegrityKind[]) {
    const count = Number(counts?.[kind] ?? 0);
    if (count > 0) out.push({ kind, label: INTEGRITY_LABELS[kind], count });
  }
  return out.sort((a, b) => b.count - a.count);
}

/** Tiny pastes (a word or two) are normal; only larger pastes are noted. */
export const PASTE_MIN_CHARS = 20;
export const shouldRecordPaste = (chars: number): boolean => chars >= PASTE_MIN_CHARS;

/**
 * Notes time spent away from the interview. Short glances are ignored. A window blur that is really the
 * tab being hidden is counted once, as "tab hidden".
 */
export class AwayMonitor {
  private hiddenAt: number | null = null;
  private blurAt: number | null = null;

  constructor(
    private readonly emit: (e: IntegrityEvent) => void,
    private readonly opts: { minHiddenMs: number; minBlurMs: number } = { minHiddenMs: 1500, minBlurMs: 3000 },
  ) {}

  hidden(now: number): void { this.blurAt = null; if (this.hiddenAt === null) this.hiddenAt = now; }
  visible(now: number): void {
    if (this.hiddenAt === null) return;
    const d = now - this.hiddenAt;
    this.hiddenAt = null;
    if (d >= this.opts.minHiddenMs) this.emit({ kind: 'tab_hidden', durationMs: d });
  }
  blurred(now: number): void { if (this.hiddenAt === null && this.blurAt === null) this.blurAt = now; }
  focused(now: number): void {
    if (this.blurAt === null) return;
    const d = now - this.blurAt;
    this.blurAt = null;
    if (d >= this.opts.minBlurMs) this.emit({ kind: 'window_blur', durationMs: d });
  }
  /** Report anything still in progress when the interview ends. */
  finish(now: number): void { this.visible(now); this.focused(now); }
}

/**
 * Turns a stream of "how many faces are in view" samples into events, using time thresholds so a single missed
 * frame is never counted. Events are emitted when the condition ends (or at finish) with how long it lasted.
 */
export class FaceMonitor {
  private missingSince: number | null = null;
  private multiSince: number | null = null;
  private maxFaces = 0;

  constructor(
    private readonly emit: (e: IntegrityEvent) => void,
    private readonly opts: { missingMs: number; multipleMs: number } = { missingMs: 5000, multipleMs: 3000 },
  ) {}

  observe(now: number, faces: number): void {
    if (faces === 0) { if (this.missingSince === null) this.missingSince = now; } else this.endMissing(now);
    if (faces >= 2) { if (this.multiSince === null) { this.multiSince = now; this.maxFaces = faces; } else this.maxFaces = Math.max(this.maxFaces, faces); } else this.endMulti(now);
  }

  finish(now: number): void { this.endMissing(now); this.endMulti(now); }

  private endMissing(now: number): void {
    if (this.missingSince === null) return;
    const d = now - this.missingSince;
    this.missingSince = null;
    if (d >= this.opts.missingMs) this.emit({ kind: 'face_missing', durationMs: d });
  }
  private endMulti(now: number): void {
    if (this.multiSince === null) return;
    const d = now - this.multiSince;
    const faces = this.maxFaces;
    this.multiSince = null; this.maxFaces = 0;
    if (d >= this.opts.multipleMs) this.emit({ kind: 'multiple_faces', durationMs: d, detail: faces });
  }
}

/** Sends events one at a time, never throws, and stops after a cap so a misbehaving page cannot flood the server. */
export function createReporter(send: (e: IntegrityEvent) => Promise<void>, maxEvents = 120): { report: (e: IntegrityEvent) => void; count: () => number } {
  let sent = 0;
  return {
    report(e) {
      if (sent >= maxEvents) return;
      sent += 1;
      const clamp = (n: number | null | undefined, max: number) => (n == null ? null : Math.max(0, Math.min(Math.round(n), max)));
      void send({ kind: e.kind, durationMs: clamp(e.durationMs, 3_600_000), detail: clamp(e.detail, 100_000) }).catch(() => { /* advisory only */ });
    },
    count: () => sent,
  };
}
