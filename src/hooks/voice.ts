import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import {
  DictationController, Speaker, getRecognitionCtor, speechErrorMessage,
  type RecognitionCtor, type SynthLike, type UtteranceLike,
} from '../lib/speech';

type SpeechWindow = Window & { SpeechRecognition?: RecognitionCtor; webkitSpeechRecognition?: RecognitionCtor };

/** Speech-to-text. Hiriza receives only the text; the browser handles the audio. */
export function useDictation(lang: string, onText: (finals: string, interim: string) => void) {
  const Ctor = useMemo(() => (typeof window === 'undefined' ? null : getRecognitionCtor(window as SpeechWindow)), []);
  const [listening, setListening] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const controller = useRef<DictationController | null>(null);
  const onTextRef = useRef(onText);
  onTextRef.current = onText;

  useEffect(() => {
    if (!Ctor) return;
    controller.current = new DictationController(Ctor, {
      lang,
      onText: (finals, interim) => onTextRef.current(finals, interim),
      onState: (s) => setListening(s === 'listening'),
      onError: (code) => setError(speechErrorMessage(code)),
    });
    return () => { controller.current?.stop(); controller.current = null; };
  }, [Ctor, lang]);

  return {
    supported: Ctor !== null,
    listening,
    error,
    start: useCallback(() => { setError(null); controller.current?.start(); }, []),
    stop: useCallback(() => controller.current?.stop(), []),
    reset: useCallback(() => controller.current?.reset(), []),
  };
}

/** Text-to-speech for the interviewer's questions. */
export function useSpeaker(lang: string) {
  const supported = typeof window !== 'undefined' && 'speechSynthesis' in window;
  const speaker = useMemo(
    () => (supported
      ? new Speaker(window.speechSynthesis as unknown as SynthLike, (t) => new SpeechSynthesisUtterance(t) as unknown as UtteranceLike, { lang, rate: 0.95 })
      : null),
    [supported, lang],
  );
  const [speaking, setSpeaking] = useState(false);
  const run = useRef(0);

  const say = useCallback(async (text: string) => {
    if (!speaker) return;
    const mine = ++run.current;
    setSpeaking(true);
    await speaker.speak(text);
    if (mine === run.current) setSpeaking(false);   // a newer reading owns the flag
  }, [speaker]);

  const stop = useCallback(() => { run.current++; speaker?.cancel(); setSpeaking(false); }, [speaker]);
  useEffect(() => () => { speaker?.cancel(); }, [speaker]);

  return { supported, speaking, say, stop };
}
