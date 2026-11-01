// Browser speech helpers, written against small interfaces so they can be tested with fakes.
// Nothing here records or uploads audio. In Chrome and Edge the browser itself sends speech to its own
// speech service to turn it into text; Hiriza only ever receives the text the student chooses to send.

export interface RecognitionResultLike { isFinal: boolean; length: number; [index: number]: { transcript: string } }
export interface RecognitionEventLike { resultIndex: number; results: ArrayLike<RecognitionResultLike> }
export interface RecognitionLike {
  lang: string; continuous: boolean; interimResults: boolean; maxAlternatives: number;
  onresult: ((e: RecognitionEventLike) => void) | null;
  onerror: ((e: { error: string }) => void) | null;
  onend: (() => void) | null;
  start(): void; stop(): void; abort(): void;
}
export type RecognitionCtor = new () => RecognitionLike;

export interface VoiceLike { name: string; lang: string; default?: boolean; localService?: boolean }
export interface UtteranceLike {
  text: string; lang: string; rate: number; voice: VoiceLike | null;
  onend: (() => void) | null; onerror: ((e: { error: string }) => void) | null;
}
export interface SynthLike { speak(u: UtteranceLike): void; cancel(): void; getVoices(): VoiceLike[] }

export const SPEECH_LANGUAGES = [
  { code: 'en-IN', label: 'English (India)' },
  { code: 'en-GB', label: 'English (UK)' },
  { code: 'en-US', label: 'English (US)' },
] as const;

export function getRecognitionCtor(w: { SpeechRecognition?: RecognitionCtor; webkitSpeechRecognition?: RecognitionCtor }): RecognitionCtor | null {
  return w.SpeechRecognition ?? w.webkitSpeechRecognition ?? null;
}

/** Join what was already typed, the finalised speech, and the live (interim) guess into one clean string. */
export function mergeTranscript(base: string, finals: string, interim: string): string {
  return [base, finals, interim].map((p) => p.trim()).filter(Boolean).join(' ').replace(/\s+/g, ' ');
}

export function speechErrorMessage(code: string): string {
  switch (code) {
    case 'not-allowed':
    case 'service-not-allowed': return 'The microphone is blocked. Allow microphone access in your browser, or type your answer instead.';
    case 'audio-capture': return 'No microphone was found. Check that one is connected, or type your answer instead.';
    case 'network': return 'Speech recognition needs an internet connection and isn’t reaching its service. You can type your answer instead.';
    case 'language-not-supported': return 'This browser doesn’t support speech recognition for that language. Try another language or type your answer.';
    case 'restart-loop': return 'Speech recognition keeps stopping. Please type your answer instead.';
    default: return 'Speech recognition stopped unexpectedly. You can try again or type your answer.';
  }
}

/** Errors that mean "keep going": silence and manual aborts are normal. Everything else stops dictation. */
const BENIGN_ERRORS = new Set(['no-speech', 'aborted']);

export type DictationState = 'idle' | 'listening';

export interface DictationOptions {
  lang: string;
  onText: (finals: string, interim: string) => void;
  onState: (state: DictationState) => void;
  onError: (code: string) => void;
  /** Injected so tests don't wait. */
  now?: () => number;
}

/**
 * Keeps speech recognition running across the pauses where browsers stop it on their own,
 * accumulates the finalised text, and reports live guesses separately.
 */
export class DictationController {
  private rec: RecognitionLike | null = null;
  private want = false;
  private finals = '';
  private restarts: number[] = [];

  constructor(private readonly Ctor: RecognitionCtor, private readonly opts: DictationOptions) {}

  get listening(): boolean { return this.want; }

  start(): void {
    if (this.want) return;
    this.want = true;
    this.begin();
  }

  stop(): void {
    this.want = false;
    try { this.rec?.stop(); } catch { /* already stopped */ }
    this.opts.onState('idle');
  }

  /** Forget the accumulated text (after an answer is sent). */
  reset(): void { this.finals = ''; }

  private begin(): void {
    const rec = new this.Ctor();
    rec.lang = this.opts.lang;
    rec.continuous = true;
    rec.interimResults = true;
    rec.maxAlternatives = 1;

    rec.onresult = (e) => {
      let interim = '';
      for (let i = e.resultIndex; i < e.results.length; i++) {
        const r = e.results[i];
        const text = r[0]?.transcript ?? '';
        if (r.isFinal) this.finals = `${this.finals} ${text}`.trim();
        else interim += text;
      }
      this.opts.onText(this.finals, interim.trim());
    };

    rec.onerror = (e) => {
      if (BENIGN_ERRORS.has(e.error)) return;
      this.want = false;
      this.opts.onState('idle');
      this.opts.onError(e.error);
    };

    rec.onend = () => {
      if (!this.want) { this.opts.onState('idle'); return; }
      // The browser stopped by itself (for example after silence). Start again, but not in a tight loop.
      const t = (this.opts.now ?? Date.now)();
      this.restarts = this.restarts.filter((x) => t - x < 3000);
      this.restarts.push(t);
      if (this.restarts.length > 6) {
        this.want = false;
        this.opts.onState('idle');
        this.opts.onError('restart-loop');
        return;
      }
      this.begin();
    };

    this.rec = rec;
    try {
      rec.start();
      this.opts.onState('listening');
    } catch {
      this.want = false;
      this.opts.onState('idle');
      this.opts.onError('audio-capture');
    }
  }
}

/** Choose a voice: exact language, then same language family, then any English voice, otherwise the browser default. */
export function pickVoice(voices: VoiceLike[], lang: string): VoiceLike | null {
  const family = lang.split('-')[0].toLowerCase();
  return (
    voices.find((v) => v.lang.replace('_', '-').toLowerCase() === lang.toLowerCase())
    ?? voices.find((v) => v.lang.toLowerCase().startsWith(family))
    ?? voices.find((v) => v.lang.toLowerCase().startsWith('en'))
    ?? null
  );
}

/** Some browsers cut off long utterances, so read in sentence-sized pieces. */
export function splitForSpeech(text: string, maxLen = 180): string[] {
  const clean = text.replace(/\s+/g, ' ').trim();
  if (!clean) return [];
  const sentences = clean.match(/[^.!?]+[.!?]+["')\]]*|[^.!?]+$/g) ?? [clean];
  const out: string[] = [];
  let current = '';
  for (const raw of sentences) {
    const s = raw.trim();
    if (!s) continue;
    if (s.length > maxLen) {
      if (current) { out.push(current); current = ''; }
      for (let i = 0; i < s.length; i += maxLen) out.push(s.slice(i, i + maxLen).trim());
      continue;
    }
    if (current && (current + ' ' + s).length > maxLen) { out.push(current); current = s; }
    else current = current ? `${current} ${s}` : s;
  }
  if (current) out.push(current);
  return out;
}

/** Reads text aloud, piece by piece. Starting a new reading cancels the old one. */
export class Speaker {
  private token = 0;

  constructor(
    private readonly synth: SynthLike,
    private readonly makeUtterance: (text: string) => UtteranceLike,
    private readonly opts: { lang: string; rate: number },
  ) {}

  speak(text: string): Promise<void> {
    this.cancel();
    const my = ++this.token;
    const pieces = splitForSpeech(text);
    const voice = pickVoice(this.synth.getVoices(), this.opts.lang);

    return new Promise<void>((resolve) => {
      const next = (i: number) => {
        if (my !== this.token || i >= pieces.length) { resolve(); return; }
        const u = this.makeUtterance(pieces[i]);
        u.lang = this.opts.lang; u.rate = this.opts.rate; u.voice = voice;
        u.onend = () => next(i + 1);
        u.onerror = () => resolve();   // 'interrupted' and 'canceled' land here after cancel()
        this.synth.speak(u);
      };
      next(0);
    });
  }

  cancel(): void {
    this.token++;
    this.synth.cancel();
  }
}
