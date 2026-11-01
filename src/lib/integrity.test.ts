import { describe, expect, it } from 'vitest';
import {
  AwayMonitor, FaceMonitor, INTEGRITY_LABELS, PASTE_MIN_CHARS, createReporter, shouldRecordPaste, summarizeIntegrity, type IntegrityEvent,
} from './integrity';

const collect = () => { const events: IntegrityEvent[] = []; return { events, emit: (e: IntegrityEvent) => events.push(e) }; };

describe('summarizeIntegrity', () => {
  it('lists known kinds with counts, most frequent first, and ignores zeros and unknown kinds', () => {
    const s = summarizeIntegrity({ paste: 1, tab_hidden: 3, camera_lost: 0, screenshot: 9 });
    expect(s.map((x) => [x.kind, x.count])).toEqual([['tab_hidden', 3], ['paste', 1]]);
    expect(s[0].label).toBe(INTEGRITY_LABELS.tab_hidden);
    expect(summarizeIntegrity(null)).toEqual([]);
    expect(summarizeIntegrity({})).toEqual([]);
  });
});

describe('shouldRecordPaste', () => {
  it('ignores tiny pastes and notes larger ones', () => {
    expect(shouldRecordPaste(PASTE_MIN_CHARS - 1)).toBe(false);
    expect(shouldRecordPaste(PASTE_MIN_CHARS)).toBe(true);
    expect(shouldRecordPaste(600)).toBe(true);
  });
});

describe('AwayMonitor', () => {
  it('ignores a short glance away and notes a longer absence with its duration', () => {
    const { events, emit } = collect();
    const m = new AwayMonitor(emit);
    m.hidden(0); m.visible(1000);
    expect(events).toEqual([]);
    m.hidden(5000); m.visible(9200);
    expect(events).toEqual([{ kind: 'tab_hidden', durationMs: 4200 }]);
  });
  it('counts a tab switch once even though the window blur fires first', () => {
    const { events, emit } = collect();
    const m = new AwayMonitor(emit);
    m.blurred(0); m.hidden(10); m.visible(8000); m.focused(8010);
    expect(events).toEqual([{ kind: 'tab_hidden', durationMs: 7990 }]);
  });
  it('notes a long window blur but not a short one', () => {
    const { events, emit } = collect();
    const m = new AwayMonitor(emit);
    m.blurred(0); m.focused(1000);
    expect(events).toEqual([]);
    m.blurred(2000); m.focused(7000);
    expect(events).toEqual([{ kind: 'window_blur', durationMs: 5000 }]);
  });
  it('ignores blur that happens while the tab is already hidden', () => {
    const { events, emit } = collect();
    const m = new AwayMonitor(emit);
    m.hidden(0); m.blurred(100); m.visible(5000); m.focused(5100);
    expect(events).toEqual([{ kind: 'tab_hidden', durationMs: 5000 }]);
  });
  it('reports an absence still in progress when the interview ends', () => {
    const { events, emit } = collect();
    const m = new AwayMonitor(emit);
    m.hidden(1000);
    m.finish(6000);
    expect(events).toEqual([{ kind: 'tab_hidden', durationMs: 5000 }]);
  });
});

describe('FaceMonitor', () => {
  it('notes a face missing only after it has been gone for the threshold', () => {
    const { events, emit } = collect();
    const m = new FaceMonitor(emit);
    m.observe(0, 1); m.observe(500, 0); m.observe(4000, 0); m.observe(4500, 1);
    expect(events).toEqual([]);
    m.observe(10000, 0); m.observe(16000, 1);
    expect(events).toEqual([{ kind: 'face_missing', durationMs: 6000 }]);
  });
  it('does not count flickering detection as missing', () => {
    const { events, emit } = collect();
    const m = new FaceMonitor(emit);
    for (let t = 0; t < 20000; t += 1000) m.observe(t, t % 2000 === 0 ? 0 : 1);
    m.finish(20000);
    expect(events).toEqual([]);
  });
  it('notes more than one face for a sustained time, with the highest count seen', () => {
    const { events, emit } = collect();
    const m = new FaceMonitor(emit);
    m.observe(0, 1); m.observe(1000, 2); m.observe(2000, 3); m.observe(4500, 2); m.observe(5000, 1);
    expect(events).toEqual([{ kind: 'multiple_faces', durationMs: 4000, detail: 3 }]);
  });
  it('ignores a second face that appears briefly', () => {
    const { events, emit } = collect();
    const m = new FaceMonitor(emit);
    m.observe(0, 1); m.observe(1000, 2); m.observe(2000, 1);
    expect(events).toEqual([]);
  });
  it('reports a condition still in progress at the end', () => {
    const { events, emit } = collect();
    const m = new FaceMonitor(emit);
    m.observe(0, 0);
    m.finish(8000);
    expect(events).toEqual([{ kind: 'face_missing', durationMs: 8000 }]);
  });
});

describe('createReporter', () => {
  it('sends events, clamps numbers, and stops after the cap', async () => {
    const sent: IntegrityEvent[] = [];
    const r = createReporter(async (e) => { sent.push(e); }, 3);
    r.report({ kind: 'tab_hidden', durationMs: 99_999_999 });
    r.report({ kind: 'paste', detail: -5 });
    r.report({ kind: 'paste', detail: 12.6 });
    r.report({ kind: 'paste', detail: 10 });
    await Promise.resolve();
    expect(sent).toHaveLength(3);
    expect(r.count()).toBe(3);
    expect(sent[0].durationMs).toBe(3_600_000);
    expect(sent[1].detail).toBe(0);
    expect(sent[2].detail).toBe(13);
  });
  it('never throws, even when sending fails', async () => {
    const r = createReporter(async () => { throw new Error('offline'); });
    expect(() => r.report({ kind: 'camera_lost' })).not.toThrow();
    await new Promise((res) => setTimeout(res, 0));
  });
});
