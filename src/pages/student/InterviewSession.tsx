import { useCallback, useEffect, useMemo, useRef, useState, type ClipboardEvent, type KeyboardEvent } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { formatClock } from '../../lib/oaPlan';
import { functionMessage } from '../../lib/errors';
import { CameraPanel } from '../../components/CameraPanel';
import { useDictation, useSpeaker } from '../../hooks/voice';
import { SPEECH_LANGUAGES, mergeTranscript } from '../../lib/speech';
import { AwayMonitor, createReporter, shouldRecordPaste, type IntegrityEvent } from '../../lib/integrity';
import { MAX_ANSWER_CHARS, STAGES, TOTAL_QUESTIONS, positionFor } from '../../../supabase/functions/_shared/interview.ts';
import { InterviewReportView, type InterviewResult, type ReportTurn } from './InterviewReport';
import type { Eligibility } from './EligibilityPanel';

interface Payload {
  status: 'in_progress' | 'submitted' | 'scoring' | 'scored' | 'failed';
  expires_at: string | null;
  server_now: string;
  turns: ReportTurn[];
  result: InterviewResult | null;
  camera_consent: boolean;
  integrity: Record<string, number>;
}
interface TurnReply {
  done: boolean; question?: string; turnNo?: number; questionNo?: number; stage?: string; stageLabel?: string; simulated?: boolean; closing?: string;
}

export default function InterviewSession() {
  const { sessionId = '' } = useParams();
  const [data, setData] = useState<Payload | null>(null);
  const [turns, setTurns] = useState<ReportTurn[]>([]);
  const [eligibility, setEligibility] = useState<Eligibility | null>(null);
  const [draft, setDraft] = useState('');
  const [remaining, setRemaining] = useState<number | null>(null);
  const [thinking, setThinking] = useState(false);
  const [scoring, setScoring] = useState(false);
  const [simulated, setSimulated] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [missing, setMissing] = useState(false);
  const [pendingRetry, setPendingRetry] = useState(false);
  const offset = useRef(0);
  const started = useRef(false);
  const scoreStarted = useRef(false);
  const bottom = useRef<HTMLDivElement>(null);

  // Voice
  const [voiceOn, setVoiceOn] = useState(false);
  const [lang, setLang] = useState<string>(SPEECH_LANGUAGES[0].code);
  const baseDraft = useRef('');
  const lastSpoken = useRef<number | null>(null);
  const speaker = useSpeaker(lang);
  const dictation = useDictation(lang, (finals, interim) => setDraft(mergeTranscript(baseDraft.current, finals, interim)));

  // Advisory integrity notes (never change a score). Sent one at a time; failures are ignored.
  const report = useMemo(() => createReporter(async (e: IntegrityEvent) => {
    if (!supabase) return;
    await supabase.rpc('record_integrity_event', { p_session: sessionId, p_kind: e.kind, p_duration_ms: e.durationMs ?? null, p_detail: e.detail ?? null });
  }), [sessionId]);

  const load = useCallback(async (): Promise<Payload | null> => {
    if (!supabase) return null;
    const { data: d, error: err } = await supabase.rpc('get_ai_interview', { p_session_id: sessionId });
    if (err) { if (err.code === 'GZ001') setMissing(true); else setError('We couldn’t load this interview. Check your connection and try again.'); return null; }
    const p = d as Payload;
    offset.current = Date.parse(p.server_now) - Date.now();
    setData(p); setTurns(p.turns);
    return p;
  }, [sessionId]);

  useEffect(() => { void load(); }, [load]);

  useEffect(() => { bottom.current?.scrollIntoView({ behavior: 'smooth', block: 'end' }); }, [turns.length, thinking]);

  /** Ask the server for the next question (or send an answer). The server decides everything about the plan. */
  const callTurn = useCallback(async (answer: string | null) => {
    if (!supabase) return;
    setThinking(true); setError(null); setPendingRetry(false);
    const { data: reply, error: err } = await supabase.functions.invoke('interview-turn', { body: { sessionId, answer } });
    setThinking(false);
    if (err) {
      const m = await functionMessage(err, 'We couldn’t reach the interviewer. Your answers so far are saved.');
      setError(m.text);
      if (m.status === 409) { await load(); return; }
      setPendingRetry(true);
      return;
    }
    const r = reply as TurnReply;
    if (r.simulated !== undefined) setSimulated(r.simulated);
    if (r.done) { await load(); return; }
    if (r.question && r.turnNo) {
      setTurns((t) => (t.some((x) => x.turn_no === r.turnNo) ? t : [...t, { turn_no: r.turnNo!, role: 'interviewer', stage: r.stage ?? null, content: r.question! }]));
    }
  }, [sessionId, load]);

  // Start: when an interview has no questions yet, ask for the first one.
  useEffect(() => {
    if (data?.status === 'in_progress' && data.turns.length === 0 && !started.current) { started.current = true; void callTurn(null); }
  }, [data, callTurn]);

  // Clock. The deadline is enforced by the server; this only displays it and reloads when it reaches zero.
  useEffect(() => {
    if (data?.status !== 'in_progress' || !data.expires_at) return;
    const end = Date.parse(data.expires_at);
    const tick = () => {
      const left = Math.round((end - (Date.now() + offset.current)) / 1000);
      setRemaining(left);
      if (left <= 0) void load();
    };
    tick();
    const id = window.setInterval(tick, 1000);
    return () => window.clearInterval(id);
  }, [data?.status, data?.expires_at, load]);

  // Once the interview is closed, ask for the report exactly once.
  const score = useCallback(async () => {
    if (!supabase) return;
    setScoring(true); setError(null);
    const { error: err } = await supabase.functions.invoke('score-ai-interview', { body: { sessionId } });
    setScoring(false);
    if (err) { const m = await functionMessage(err, 'We couldn’t prepare your report right now. Your answers are saved.'); setError(m.text); }
    await load();
  }, [sessionId, load]);

  useEffect(() => {
    if ((data?.status === 'submitted' || data?.status === 'failed') && !scoreStarted.current) { scoreStarted.current = true; void score(); }
  }, [data?.status, score]);

  useEffect(() => {
    if (data?.status === 'scored' && supabase) {
      void supabase.rpc('get_my_eligibility').then(({ data: e }) => { if (e) setEligibility(e as Eligibility); });
    }
  }, [data?.status]);

  // Notice when the student leaves the interview tab or window.
  useEffect(() => {
    if (data?.status !== 'in_progress') return;
    const monitor = new AwayMonitor((e) => report.report(e));
    const onVisibility = () => (document.hidden ? monitor.hidden(Date.now()) : monitor.visible(Date.now()));
    const onBlur = () => monitor.blurred(Date.now());
    const onFocus = () => monitor.focused(Date.now());
    document.addEventListener('visibilitychange', onVisibility);
    window.addEventListener('blur', onBlur);
    window.addEventListener('focus', onFocus);
    return () => {
      monitor.finish(Date.now());
      document.removeEventListener('visibilitychange', onVisibility);
      window.removeEventListener('blur', onBlur);
      window.removeEventListener('focus', onFocus);
    };
  }, [data?.status, report]);

  // Read each new question aloud when voice is on.
  useEffect(() => {
    const lastTurn = turns[turns.length - 1];
    if (!voiceOn || thinking || !lastTurn || lastTurn.role !== 'interviewer' || lastSpoken.current === lastTurn.turn_no) return;
    lastSpoken.current = lastTurn.turn_no;
    dictation.stop();
    void speaker.say(lastTurn.content);
  }, [turns, thinking, voiceOn, speaker, dictation]);

  function toggleVoice() {
    if (voiceOn) { speaker.stop(); dictation.stop(); setVoiceOn(false); return; }
    setVoiceOn(true);
    const lastTurn = turns[turns.length - 1];
    if (lastTurn?.role === 'interviewer') { lastSpoken.current = lastTurn.turn_no; void speaker.say(lastTurn.content); }   // starts from the click, which browsers require
  }

  function toggleMic() {
    if (dictation.listening) { dictation.stop(); return; }
    speaker.stop();
    baseDraft.current = draft;
    dictation.reset();
    dictation.start();
  }

  function onPaste(e: ClipboardEvent<HTMLTextAreaElement>) {
    const chars = e.clipboardData?.getData('text').length ?? 0;
    if (shouldRecordPaste(chars)) report.report({ kind: 'paste', detail: chars });
  }

  async function send() {
    const text = draft.trim();
    if (!text || thinking) return;
    const last = turns[turns.length - 1];
    if (!last || last.role !== 'interviewer') return;
    dictation.stop(); dictation.reset(); speaker.stop();
    setTurns((t) => [...t, { turn_no: last.turn_no + 1, role: 'candidate', stage: null, content: text }]);
    setDraft('');
    await callTurn(text);
  }

  function onKey(e: KeyboardEvent<HTMLTextAreaElement>) {
    if (e.key === 'Enter' && !e.shiftKey) { e.preventDefault(); void send(); }
  }

  /** After a failed call, re-read the saved transcript so nothing is sent twice. */
  async function retry() {
    setError(null);
    const p = await load();
    if (!p || p.status !== 'in_progress') return;
    const last = p.turns[p.turns.length - 1];
    if (!last || last.role === 'candidate') await callTurn(null);   // the answer was saved; only the next question is missing
  }

  if (missing) {
    return (
      <div>
        <h1 className="text-2xl font-bold">We can’t find that interview</h1>
        <p className="mt-2"><Link to="/student/ai-interview" className="text-brand underline">Back to the AI interview</Link></p>
      </div>
    );
  }
  if (!data) return <div>{error ? <Notice tone="error">{error}</Notice> : <p className="text-muted" role="status">Loading…</p>}</div>;

  if (data.status === 'scored' && data.result) {
    return <InterviewReportView result={data.result} eligibility={eligibility} turns={turns} integrity={data.integrity} />;
  }

  if (data.status !== 'in_progress') {
    return (
      <div>
        <h1 className="text-3xl font-bold">AI interview finished</h1>
        <div className="mt-6 max-w-2xl"><Notice tone="info">{scoring || data.status === 'scoring' ? 'Preparing your report. This can take up to a minute.' : 'Your interview is complete.'}</Notice></div>
        {error && <div className="mt-4 max-w-2xl"><Notice tone="error">{error}</Notice></div>}
        {!scoring && data.status !== 'scoring' && (
          <button className="btn-primary mt-4" onClick={() => { scoreStarted.current = true; void score(); }}>Get my report</button>
        )}
        {data.status === 'scoring' && !scoring && <button className="btn-secondary mt-4" onClick={() => void load()}>Check again</button>}
        <p className="mt-6 text-sm"><Link to="/student/ai-interview" className="text-brand underline">Back to the AI interview</Link></p>
      </div>
    );
  }

  const interviewerTurns = turns.filter((t) => t.role === 'interviewer').length;
  const last = turns[turns.length - 1];
  const awaiting = last?.role === 'interviewer' && !thinking;
  const pos = positionFor(Math.max(1, interviewerTurns));
  const low = remaining !== null && remaining <= 300;

  return (
    <div>
      <div className="sticky top-14 z-10 -mx-5 flex flex-wrap items-center justify-between gap-3 border-b border-line bg-mist px-5 py-3 md:top-0 md:-mx-10 md:px-10">
        <div>
          <h1 className="text-xl font-bold">AI interview</h1>
          <p className="text-sm text-muted">Question {Math.min(interviewerTurns, TOTAL_QUESTIONS)} of {TOTAL_QUESTIONS}{pos ? ` · ${pos.stageLabel}` : ''}</p>
        </div>
        <div className={`rounded-xl px-4 py-2 font-display text-2xl font-bold ${low ? 'bg-amber text-ink' : 'bg-white text-navy'}`} aria-label="Time remaining">
          {remaining === null ? '--:--' : formatClock(remaining)}
        </div>
      </div>

      <ol className="mt-3 flex max-w-3xl flex-wrap gap-2 text-xs" aria-label="Interview stages">
        {STAGES.map((s) => (
          <li key={s.id} className={`rounded-full px-3 py-1 font-medium ${pos?.stage === s.id ? 'bg-brand text-white' : 'bg-white text-muted'}`}>{s.label}</li>
        ))}
      </ol>

      <div className="mt-4 max-w-3xl space-y-3">
        <Notice tone="info">The interviewer is an AI, and the report at the end is an AI assessment. You can answer by typing or, in Chrome and Edge, by voice. While the interview is open, Hiriza notes when you leave this tab, paste text, or the camera stops. These notes are for human review and never change your score automatically.</Notice>
        {simulated && <Notice tone="warn">Simulated interview: the questions follow a fixed script because no AI provider is set up. Your report will be marked simulated and won’t count toward eligibility.</Notice>}
        {error && (
          <Notice tone="error">
            {error}{' '}
            {pendingRetry && <button className="font-medium underline" onClick={() => void retry()}>Try again</button>}
          </Notice>
        )}
      </div>

      <div className="mt-6 grid gap-6 lg:grid-cols-[minmax(0,1fr)_15rem]">
        <div>
          <div className="max-w-3xl space-y-4" aria-live="polite">
            {turns.map((t) => (
              <div key={t.turn_no} className={`flex ${t.role === 'candidate' ? 'justify-end' : 'justify-start'}`}>
                <div className={`max-w-[85%] rounded-2xl px-4 py-3 text-sm leading-relaxed ${t.role === 'candidate' ? 'bg-brand-50 text-ink' : 'border border-line bg-white text-ink'}`}>
                  <p className="mb-1 text-xs font-semibold text-muted">{t.role === 'candidate' ? 'You' : 'Interviewer (AI)'}</p>
                  <p className="whitespace-pre-wrap">{t.content}</p>
                </div>
              </div>
            ))}
            {thinking && <p className="text-sm text-muted" role="status">The interviewer is thinking…</p>}
            <div ref={bottom} />
          </div>

          <div className="mt-4 max-w-3xl rounded-2xl border border-line bg-white p-4">
            <div className="mb-3 flex flex-wrap items-center gap-2">
              {speaker.supported && (
                <button className={voiceOn ? 'btn-primary' : 'btn-secondary'} aria-pressed={voiceOn} onClick={toggleVoice}>
                  {voiceOn ? 'Voice on: questions are read aloud' : 'Read questions aloud'}
                </button>
              )}
              {voiceOn && last?.role === 'interviewer' && (
                <button className="btn-quiet" onClick={() => void speaker.say(last.content)}>{speaker.speaking ? 'Speaking…' : 'Replay question'}</button>
              )}
              {dictation.supported && (
                <button className={dictation.listening ? 'btn-primary' : 'btn-secondary'} aria-pressed={dictation.listening} disabled={!awaiting} onClick={toggleMic}>
                  {dictation.listening ? 'Listening… tap to stop' : 'Answer by voice'}
                </button>
              )}
              {(speaker.supported || dictation.supported) && (
                <>
                  <label htmlFor="speech-lang" className="sr-only">Speech language</label>
                  <select id="speech-lang" className="input w-auto" value={lang} onChange={(e) => setLang(e.target.value)}>
                    {SPEECH_LANGUAGES.map((l) => <option key={l.code} value={l.code}>{l.label}</option>)}
                  </select>
                </>
              )}
            </div>
            {!dictation.supported && <p className="mb-2 text-xs text-muted">Voice answers need Chrome or Edge. You can type your answer here.</p>}
            {dictation.supported && <p className="mb-2 text-xs text-muted">With voice, your browser’s speech service turns speech into text (Chrome and Edge send the audio to the browser maker). Hiriza receives only the text you send. Check and fix the text before sending.</p>}
            {dictation.error && <div className="mb-2"><Notice tone="warn">{dictation.error}</Notice></div>}

            <label htmlFor="answer" className="mb-1 block text-sm font-medium">Your answer</label>
            <textarea
              id="answer" rows={5} maxLength={MAX_ANSWER_CHARS} className="input" value={draft}
              disabled={!awaiting} onChange={(e) => setDraft(e.target.value)} onKeyDown={onKey} onPaste={onPaste}
              placeholder={awaiting ? 'Type or speak your answer. Press Enter to send, Shift+Enter for a new line.' : 'Wait for the next question…'}
            />
            <div className="mt-2 flex flex-wrap items-center justify-between gap-3">
              <span className="text-xs text-muted">{draft.length} / {MAX_ANSWER_CHARS} characters. You can’t edit an answer after sending it.</span>
              <button className="btn-primary" disabled={!awaiting || draft.trim() === ''} onClick={() => void send()}>Send answer</button>
            </div>
          </div>
        </div>

        {data.camera_consent && (
          <aside className="lg:sticky lg:top-28 lg:self-start" aria-label="Camera">
            <CameraPanel onEvent={(e) => report.report(e)} />
          </aside>
        )}
      </div>
    </div>
  );
}
