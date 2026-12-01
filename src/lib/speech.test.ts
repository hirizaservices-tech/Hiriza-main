import { beforeEach, describe, expect, it } from 'vitest';
import {
  DictationController, Speaker, getRecognitionCtor, mergeTranscript, pickVoice, speechErrorMessage, splitForSpeech,
  type RecognitionEventLike, type RecognitionLike, type SynthLike, type UtteranceLike, type VoiceLike,
} from './speech';

class FakeRec implements RecognitionLike {
  static all: FakeRec[] = [];
  static failStart = false;
  lang = ''; continuous = false; interimResults = false; maxAlternatives = 0;
  onresult: ((e: RecognitionEventLike) => void) | null = null;
  onerror: ((e: { error: string }) => void) | null = null;
  onend: (() => void) | null = null;
  started = false; stopped = false;
  constructor() { FakeRec.all.push(this); }
  start() { if (FakeRec.failStart) throw new Error('no mic'); this.started = true; }
  stop() { this.stopped = true; }
  abort() { this.stopped = true; }
  say(results: { text: string; final: boolean }[], resultIndex = 0) {
    this.onresult?.({ resultIndex, results: results.map((r) => ({ isFinal: r.final, length: 1, 0: { transcript: r.text } })) });
  }
}

function setup(now = () => 0) {
  const log: { finals: string; interim: string }[] = [];
  const states: string[] = [];
  const errors: string[] = [];
  const c = new DictationController(FakeRec, {
    lang: 'en-IN', onText: (finals, interim) => log.push({ finals, interim }), onState: (s) => states.push(s), onError: (e) => errors.push(e), now,
  });
  return { c, log, states, errors };
}

beforeEach(() => { FakeRec.all = []; FakeRec.failStart = false; });

describe('getRecognitionCtor', () => {
  it('prefers the standard constructor, falls back to the webkit one, and returns null when neither exists', () => {
    expect(getRecognitionCtor({ SpeechRecognition: FakeRec, webkitSpeechRecognition: class extends FakeRec {} })).toBe(FakeRec);
    const Webkit = class extends FakeRec {};
    expect(getRecognitionCtor({ webkitSpeechRecognition: Webkit })).toBe(Webkit);
    expect(getRecognitionCtor({})).toBeNull();
  });
});

describe('mergeTranscript', () => {
  it('joins the parts with single spaces and skips empty ones', () => {
    expect(mergeTranscript('I think', ' that APIs ', 'connect')).toBe('I think that APIs connect');
    expect(mergeTranscript('', '', '')).toBe('');
    expect(mergeTranscript('Hello', '', 'wor')).toBe('Hello wor');
    expect(mergeTranscript('a\n\nb', 'c', '')).toBe('a b c');
  });
});

describe('speechErrorMessage', () => {
  it('gives a helpful message that offers typing for every failure', () => {
    for (const code of ['not-allowed', 'service-not-allowed', 'audio-capture', 'network', 'language-not-supported', 'restart-loop', 'something-else']) {
      expect(speechErrorMessage(code)).toMatch(/type/i);
    }
    expect(speechErrorMessage('not-allowed')).toMatch(/microphone/i);
  });
});

describe('DictationController', () => {
  it('starts a continuous recognizer with interim results in the chosen language', () => {
    const { c, states } = setup();
    c.start();
    const r = FakeRec.all[0];
    expect([r.lang, r.continuous, r.interimResults, r.started]).toEqual(['en-IN', true, true, true]);
    expect(states).toEqual(['listening']);
    expect(c.listening).toBe(true);
  });
  it('reports finalised text and the live guess separately', () => {
    const { c, log } = setup();
    c.start();
    FakeRec.all[0].say([{ text: 'hello', final: true }, { text: 'wor', final: false }]);
    expect(log.at(-1)).toEqual({ finals: 'hello', interim: 'wor' });
    FakeRec.all[0].say([{ text: 'hello', final: true }, { text: 'world', final: true }, { text: ' how', final: false }], 1);
    expect(log.at(-1)).toEqual({ finals: 'hello world', interim: 'how' });
  });
  it('keeps listening when the browser stops by itself, and keeps the text it already has', () => {
    const { c, log, states } = setup();
    c.start();
    FakeRec.all[0].say([{ text: 'first part', final: true }]);
    FakeRec.all[0].onend?.();                       // browser ended after a pause
    expect(FakeRec.all).toHaveLength(2);
    expect(FakeRec.all[1].started).toBe(true);
    FakeRec.all[1].say([{ text: 'second part', final: true }]);
    expect(log.at(-1)?.finals).toBe('first part second part');
    expect(states.at(-1)).toBe('listening');
  });
  it('treats silence and manual aborts as normal', () => {
    const { c, errors } = setup();
    c.start();
    FakeRec.all[0].onerror?.({ error: 'no-speech' });
    FakeRec.all[0].onerror?.({ error: 'aborted' });
    expect(errors).toEqual([]);
    expect(c.listening).toBe(true);
  });
  it('stops and reports fatal errors such as a blocked microphone', () => {
    const { c, errors, states } = setup();
    c.start();
    FakeRec.all[0].onerror?.({ error: 'not-allowed' });
    expect(errors).toEqual(['not-allowed']);
    expect(c.listening).toBe(false);
    expect(states.at(-1)).toBe('idle');
    FakeRec.all[0].onend?.();                       // the end that follows an error must not restart anything
    expect(FakeRec.all).toHaveLength(1);
  });
  it('does not restart after stop()', () => {
    const { c, states } = setup();
    c.start();
    c.stop();
    FakeRec.all[0].onend?.();
    expect(FakeRec.all).toHaveLength(1);
    expect(FakeRec.all[0].stopped).toBe(true);
    expect(states.at(-1)).toBe('idle');
  });
  it('gives up instead of restarting in a tight loop', () => {
    const { c, errors } = setup(() => 1000);
    c.start();
    for (let i = 0; i < 10 && c.listening; i++) FakeRec.all[FakeRec.all.length - 1].onend?.();
    expect(errors).toEqual(['restart-loop']);
    expect(c.listening).toBe(false);
    expect(FakeRec.all.length).toBeLessThan(10);
  });
  it('reset() forgets the accumulated text', () => {
    const { c, log } = setup();
    c.start();
    FakeRec.all[0].say([{ text: 'one answer', final: true }]);
    c.reset();
    FakeRec.all[0].say([{ text: 'next', final: true }]);
    expect(log.at(-1)?.finals).toBe('next');
  });
  it('reports a missing microphone when starting fails', () => {
    FakeRec.failStart = true;
    const { c, errors } = setup();
    c.start();
    expect(errors).toEqual(['audio-capture']);
    expect(c.listening).toBe(false);
  });
});

describe('pickVoice', () => {
  const voices: VoiceLike[] = [
    { name: 'A', lang: 'fr-FR' }, { name: 'B', lang: 'en_US' }, { name: 'C', lang: 'en-GB' }, { name: 'D', lang: 'en-IN' },
  ];
  it('prefers an exact language match, then the same language family, then any English voice', () => {
    expect(pickVoice(voices, 'en-IN')?.name).toBe('D');
    expect(pickVoice(voices, 'en-AU')?.name).toBe('B');
    expect(pickVoice([{ name: 'A', lang: 'fr-FR' }, { name: 'C', lang: 'en-GB' }], 'hi-IN')?.name).toBe('C');
    expect(pickVoice([{ name: 'A', lang: 'fr-FR' }], 'en-IN')).toBeNull();
    expect(pickVoice([], 'en-IN')).toBeNull();
  });
  it('treats underscores in language tags like dashes', () => {
    expect(pickVoice(voices, 'en-US')?.name).toBe('B');
  });
});

describe('splitForSpeech', () => {
  it('keeps short text in one piece and drops empty text', () => {
    expect(splitForSpeech('Tell me about yourself.')).toEqual(['Tell me about yourself.']);
    expect(splitForSpeech('   ')).toEqual([]);
  });
  it('groups sentences without exceeding the limit', () => {
    const text = 'First sentence is here. Second sentence follows it. Third one ends the thought. Fourth is last.';
    const parts = splitForSpeech(text, 60);
    expect(parts.length).toBeGreaterThan(1);
    expect(parts.every((p) => p.length <= 60)).toBe(true);
    expect(parts.join(' ')).toBe(text);
  });
  it('breaks a single very long sentence', () => {
    const parts = splitForSpeech('word '.repeat(100).trim(), 50);
    expect(parts.every((p) => p.length <= 50)).toBe(true);
    expect(parts.join(' ').replace(/\s+/g, ' ')).toContain('word word');
  });
});

describe('Speaker', () => {
  function rig() {
    const spoken: UtteranceLike[] = [];
    let cancels = 0;
    const synth: SynthLike = { speak: (u) => { spoken.push(u); }, cancel: () => { cancels++; }, getVoices: () => [{ name: 'Indian', lang: 'en-IN' }] };
    const make = (text: string): UtteranceLike => ({ text, lang: '', rate: 1, voice: null, onend: null, onerror: null });
    const speaker = new Speaker(synth, make, { lang: 'en-IN', rate: 0.95 });
    return { spoken, speaker, cancels: () => cancels };
  }
  it('reads long text piece by piece with the chosen voice, language, and rate, then resolves', async () => {
    const { spoken, speaker } = rig();
    let done = false;
    const p = speaker.speak('This is the first sentence. ' + 'x'.repeat(200) + '. And a last one.').then(() => { done = true; });
    expect(spoken).toHaveLength(1);
    expect(spoken[0]).toMatchObject({ lang: 'en-IN', rate: 0.95, voice: { name: 'Indian' } });
    while (spoken.length < 4 && !done) { spoken[spoken.length - 1].onend?.(); await Promise.resolve(); if (spoken.length >= 4) break; }
    for (const u of spoken) u.onend?.();
    await p;
    expect(done).toBe(true);
    expect(spoken.length).toBeGreaterThan(1);
  });
  it('a new reading cancels the old one, which resolves instead of hanging', async () => {
    const { spoken, speaker, cancels } = rig();
    let firstDone = false;
    void speaker.speak('Old question text. More old text.').then(() => { firstDone = true; });
    void speaker.speak('New question.');
    spoken[0].onerror?.({ error: 'interrupted' });
    await Promise.resolve();
    expect(firstDone).toBe(true);
    expect(cancels()).toBeGreaterThanOrEqual(2);
    expect(spoken[spoken.length - 1].text).toBe('New question.');
  });
  it('cancel() stops further pieces', async () => {
    const { spoken, speaker } = rig();
    const p = speaker.speak('One sentence. Two sentence. ' + 'y'.repeat(200) + '.');
    const before = spoken.length;
    speaker.cancel();
    spoken[0].onend?.();           // late callback after cancel must not start the next piece
    await p;
    expect(spoken.length).toBe(before);
  });
});
