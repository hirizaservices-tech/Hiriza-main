import { useCallback, useEffect, useRef, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { studentMessage } from '../../lib/errors';
import { formatClock } from '../../lib/oaPlan';

interface Question { position: number; prompt: string; topic: string; options: string[]; selected: number | null }
interface Counts { total: number; correct: number; wrong: number; skipped: number }
interface TopicRow extends Counts { topic: string; pct: number }
interface Analysis {
  total: number; correct: number; wrong: number; skipped: number; raw_marks: number; max_marks: number; percent: number;
  negative_mark: number; pass_mark: number; passed: boolean; time_used_seconds: number; auto_submitted: boolean;
  by_difficulty: Record<string, Counts>; by_topic: TopicRow[]; weak_topics: string[]; strong_topics: string[];
}
interface ResultData { score: number; feedback: string | null; analysis: Analysis | null }
interface Attempt {
  status: 'in_progress' | 'submitted' | 'scoring' | 'scored' | 'failed';
  expires_at?: string; started_at?: string; server_now: string;
  questions?: Question[]; result?: ResultData | null;
}

export default function OaSession() {
  const { sessionId = '' } = useParams();
  const [attempt, setAttempt] = useState<Attempt | null>(null);
  const [questions, setQuestions] = useState<Question[]>([]);
  const [current, setCurrent] = useState(0);
  const [remaining, setRemaining] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [missing, setMissing] = useState(false);
  const [confirming, setConfirming] = useState(false);
  const [busy, setBusy] = useState(false);
  const [announce, setAnnounce] = useState('');
  const offset = useRef(0);            // server clock minus browser clock, so a wrong device clock can't change the timer
  const expiresAt = useRef(0);
  const finishing = useRef(false);

  const load = useCallback(async () => {
    if (!supabase) return;
    const { data, error: err } = await supabase.rpc('get_oa_attempt', { p_session_id: sessionId });
    if (err) { if (err.code === 'GZ001') setMissing(true); else setError('We couldn’t load this attempt. Check your connection and try again.'); return; }
    const a = data as Attempt;
    offset.current = Date.parse(a.server_now) - Date.now();
    if (a.status === 'in_progress' && a.expires_at) {
      expiresAt.current = Date.parse(a.expires_at);
      setQuestions(a.questions ?? []);
    }
    setAttempt(a);
  }, [sessionId]);

  useEffect(() => { void load(); }, [load]);

  const finish = useCallback(async () => {
    if (!supabase || finishing.current) return;
    finishing.current = true;
    setBusy(true); setConfirming(false);
    const { error: err } = await supabase.rpc('submit_oa', { p_session_id: sessionId });
    if (err) { finishing.current = false; setBusy(false); setError(studentMessage(err, 'We couldn’t submit. Try again.')); return; }
    await load();
    setBusy(false);
  }, [sessionId, load]);

  // Countdown. The deadline is enforced by the server; this only displays it and submits when it reaches zero.
  useEffect(() => {
    if (attempt?.status !== 'in_progress') return;
    const tick = () => {
      const left = Math.round((expiresAt.current - (Date.now() + offset.current)) / 1000);
      setRemaining(left);
      if (left === 300) setAnnounce('Five minutes left.');
      if (left === 60) setAnnounce('One minute left.');
      if (left <= 0) void finish();
    };
    tick();
    const id = window.setInterval(tick, 1000);
    return () => window.clearInterval(id);
  }, [attempt?.status, finish]);

  async function choose(q: Question, displayed: number | null) {
    if (!supabase) return;
    const before = q.selected;
    setQuestions((qs) => qs.map((x) => (x.position === q.position ? { ...x, selected: displayed } : x)));
    const { error: err } = await supabase.rpc('save_oa_answer', { p_session_id: sessionId, p_position: q.position, p_displayed: displayed });
    if (err) {
      setQuestions((qs) => qs.map((x) => (x.position === q.position ? { ...x, selected: before } : x)));
      if (err.message === 'Time is up.') { void finish(); return; }
      setError(studentMessage(err, 'Your answer wasn’t saved. Check your connection and try again.'));
    } else setError(null);
  }

  if (missing) {
    return (
      <div>
        <h1 className="text-2xl font-bold">We can’t find that attempt</h1>
        <p className="mt-2"><Link to="/student/online-assessment" className="text-brand underline">Back to the online assessment</Link></p>
      </div>
    );
  }
  if (!attempt) return <div>{error ? <Notice tone="error">{error}</Notice> : <p className="text-muted" role="status">Loading…</p>}</div>;

  if (attempt.status !== 'in_progress') {
    return <ResultView attempt={attempt} />;
  }

  const q = questions[current];
  const answered = questions.filter((x) => x.selected !== null).length;
  const unanswered = questions.length - answered;
  const low = remaining !== null && remaining <= 300;

  return (
    <div>
      <p className="sr-only" role="status" aria-live="polite">{announce}</p>

      <div className="sticky top-14 z-10 -mx-5 flex flex-wrap items-center justify-between gap-3 border-b border-line bg-mist px-5 py-3 md:top-0 md:-mx-10 md:px-10">
        <div>
          <h1 className="text-xl font-bold">Online assessment</h1>
          <p className="text-sm text-muted">{answered} of {questions.length} answered</p>
        </div>
        <div className={`rounded-xl px-4 py-2 font-display text-2xl font-bold ${low ? 'bg-amber text-ink' : 'bg-white text-navy'}`} aria-label="Time remaining">
          {remaining === null ? '--:--' : formatClock(remaining)}
        </div>
      </div>

      {error && <div className="mt-4 max-w-3xl"><Notice tone="error">{error}</Notice></div>}

      {q && (
        <div className="mt-6 grid gap-6 lg:grid-cols-[1fr_16rem]">
          <section className="rounded-2xl border border-line bg-white p-6" aria-labelledby="question">
            <p className="text-sm text-muted">Question {current + 1} of {questions.length} · {q.topic}</p>
            <h2 id="question" className="mt-2 font-sans text-lg font-semibold text-ink">{q.prompt}</h2>
            <fieldset className="mt-5 grid gap-2">
              <legend className="sr-only">Choose one answer</legend>
              {q.options.map((opt, idx) => (
                <label key={idx} className={`flex cursor-pointer items-start gap-3 rounded-lg border px-3 py-3 text-sm ${q.selected === idx ? 'border-brand bg-brand-50' : 'border-line hover:bg-mist'}`}>
                  <input type="radio" name={`q-${q.position}`} className="mt-1" checked={q.selected === idx} onChange={() => void choose(q, idx)} />
                  <span>{opt}</span>
                </label>
              ))}
            </fieldset>
            <div className="mt-5 flex flex-wrap items-center gap-3">
              <button className="btn-secondary" disabled={current === 0} onClick={() => setCurrent((c) => c - 1)}>Previous</button>
              <button className="btn-secondary" disabled={current === questions.length - 1} onClick={() => setCurrent((c) => c + 1)}>Next</button>
              {q.selected !== null && <button className="btn-quiet" onClick={() => void choose(q, null)}>Clear answer</button>}
            </div>
            <p className="mt-4 text-xs text-muted">A wrong answer loses marks and a skipped question scores zero. Your answers save as you choose them. If you leave this page, the timer keeps running.</p>
          </section>

          <aside className="self-start rounded-2xl border border-line bg-white p-5" aria-label="Question list">
            <h2 className="font-sans text-sm font-semibold text-ink">Questions</h2>
            <ol className="mt-3 grid grid-cols-5 gap-2">
              {questions.map((x, i) => (
                <li key={x.position}>
                  <button
                    onClick={() => setCurrent(i)}
                    aria-label={`Question ${i + 1}, ${x.selected !== null ? 'answered' : 'not answered'}${i === current ? ', current' : ''}`}
                    aria-current={i === current ? 'true' : undefined}
                    className={`h-9 w-full rounded-lg text-sm font-semibold ${x.selected !== null ? 'bg-brand text-white' : 'border border-line bg-white text-ink'} ${i === current ? 'ring-2 ring-brand ring-offset-1' : ''}`}
                  >
                    {i + 1}
                  </button>
                </li>
              ))}
            </ol>
            <p className="mt-3 text-xs text-muted">Filled = answered.</p>

            {!confirming ? (
              <button className="btn-primary mt-5 w-full" disabled={busy} onClick={() => setConfirming(true)}>Submit test</button>
            ) : (
              <div className="mt-5 rounded-xl border border-amber/60 bg-amber-100 p-3 text-sm">
                <p className="font-medium text-ink">{unanswered > 0 ? `${unanswered} question${unanswered === 1 ? ' is' : 's are'} unanswered.` : 'All questions answered.'} You can’t change your answers after submitting.</p>
                <div className="mt-3 flex gap-2">
                  <button className="btn-primary flex-1" disabled={busy} onClick={() => void finish()}>{busy ? 'Submitting…' : 'Submit'}</button>
                  <button className="btn-secondary flex-1" disabled={busy} onClick={() => setConfirming(false)}>Keep going</button>
                </div>
              </div>
            )}
          </aside>
        </div>
      )}
    </div>
  );
}

function pctBar(pct: number) {
  return (
    // Palette rule (PDF p.4): under 70 apricot, 70 and above teal.
    <span className="progress" data-tone={pct >= 70 ? 'pass' : 'gap'} aria-hidden="true">
      <span style={{ width: `${Math.max(0, Math.min(100, pct))}%` }} />
    </span>
  );
}

const DIFF_LABEL: Record<string, string> = { easy: 'Easy', medium: 'Medium', hard: 'Hard' };

function ResultView({ attempt }: { attempt: Attempt }) {
  const result = attempt.result;
  if (attempt.status !== 'scored' || !result) {
    return (
      <div>
        <h1 className="text-3xl font-bold">Online assessment</h1>
        <div className="mt-6 max-w-2xl"><Notice tone="info">This attempt is being processed. Open it again in a moment.</Notice></div>
        <p className="mt-4"><Link to="/student/online-assessment" className="text-brand underline">Back to the online assessment</Link></p>
      </div>
    );
  }
  const a = result.analysis;

  return (
    <div>
      <h1 className="text-3xl font-bold">Your result</h1>

      {a ? (
        // Pass/fail is the database's verdict (a.passed), coloured teal or apricot; never red.
        <section className={`mt-6 max-w-3xl rounded-2xl border-l-4 p-6 ${a.passed ? 'border-l-pass bg-[var(--pass-bg)]' : 'border-l-gap bg-[var(--gap-bg)]'}`} aria-labelledby="verdict" data-result={a.passed ? 'pass' : 'gap'}>
          <span className={`chip ${a.passed ? 'chip-pass' : 'chip-gap'}`}>{a.passed ? 'Passed' : 'Needs growth'}</span>
          <h2 id="verdict" className="mt-3 font-sans text-xl font-bold text-ink">{a.passed ? 'You passed.' : 'You didn’t reach the pass mark this time.'}</h2>
          <p className="mt-1 text-sm text-ink">Score {result.score} out of 100. The pass mark is {a.pass_mark}.{a.auto_submitted ? ' Time ran out, so your saved answers were submitted automatically.' : ''}</p>
          {a.passed ? (
            <Link to="/student/ai-interview" className="btn-pass mt-4">Go to the AI interview</Link>
          ) : (
            <>
              <p className="mt-3 text-sm text-ink">Review the topics below, then retake the test after the waiting period.</p>
              <Link to="/student/online-assessment" className="btn-gap mt-4">See when you can retake</Link>
            </>
          )}
        </section>
      ) : (
        <section className="mt-6 max-w-3xl rounded-2xl border border-line bg-white p-6">
          <p className="font-display text-5xl font-bold text-navy">{result.score}<span className="text-lg text-muted"> / 100</span></p>
          {result.feedback && <p className="mt-3 text-sm">{result.feedback}</p>}
          <p className="mt-3 text-xs text-muted">This attempt was taken before detailed analysis existed.</p>
        </section>
      )}

      {a && (
        <>
          <dl className="mt-6 grid max-w-3xl grid-cols-2 gap-3 sm:grid-cols-5">
            {([
              ['Score', `${result.score}`], ['Correct', `${a.correct}`], ['Wrong', `${a.wrong}`], ['Skipped', `${a.skipped}`],
              ['Time used', formatClock(a.time_used_seconds)],
            ] as const).map(([label, value]) => (
              <div key={label} className="rounded-xl border border-line bg-white p-4">
                <dt className="text-sm text-muted">{label}</dt>
                <dd className="mt-1 font-display text-2xl font-bold text-navy">{value}</dd>
              </div>
            ))}
          </dl>
          <p className="mt-3 max-w-3xl text-sm text-muted">
            Marks: {a.raw_marks} of {a.max_marks}. Harder questions carry more marks (easy 1, medium 2, hard 3).
            {a.negative_mark > 0 ? ` A wrong answer loses ${a.negative_mark} of that question’s marks.` : ' There was no negative marking.'}
            {' '}The score is your marks as a percentage of the maximum, never below zero.
          </p>

          <section className="mt-8 max-w-3xl rounded-2xl border border-line bg-white p-6" aria-labelledby="by-diff">
            <h2 id="by-diff" className="text-xl font-bold">By difficulty</h2>
            <ul className="mt-4 space-y-3">
              {['easy', 'medium', 'hard'].filter((d) => a.by_difficulty[d]).map((d) => {
                const x = a.by_difficulty[d];
                return (
                  <li key={d} className="grid grid-cols-[6rem_1fr_9rem] items-center gap-3 text-sm">
                    <span>{DIFF_LABEL[d]}</span>
                    {pctBar(x.total ? (100 * x.correct) / x.total : 0)}
                    <span className="text-right text-muted">{x.correct} of {x.total} correct</span>
                  </li>
                );
              })}
            </ul>
          </section>

          <section className="mt-6 max-w-3xl rounded-2xl border border-line bg-white p-6" aria-labelledby="by-topic">
            <h2 id="by-topic" className="text-xl font-bold">By topic</h2>
            {a.strong_topics.length > 0 && <p className="mt-3 text-sm"><strong className="font-semibold">Strong:</strong> {a.strong_topics.join(', ')}</p>}
            {a.weak_topics.length > 0 && <p className="mt-1 text-sm"><strong className="font-semibold">Needs work:</strong> {a.weak_topics.join(', ')}</p>}
            {a.weak_topics.length === 0 && a.strong_topics.length === 0 && <p className="mt-3 text-sm text-muted">No topic stood out clearly this time.</p>}
            <ul className="mt-4 space-y-3">
              {a.by_topic.map((t) => (
                <li key={t.topic} className="grid grid-cols-[9rem_1fr_6rem] items-center gap-3 text-sm">
                  <span className="truncate" title={t.topic}>{t.topic}</span>
                  {pctBar(t.pct)}
                  <span className="text-right text-muted">{t.correct} of {t.total}</span>
                </li>
              ))}
            </ul>
          </section>

          <p className="mt-6 max-w-3xl text-xs text-muted">
            To keep the test fair, individual questions and answers aren’t shown afterwards. A score shows how you did on this attempt; it isn’t proof of everything you can do, and it doesn’t guarantee a job.
          </p>
        </>
      )}
      <p className="mt-6 text-sm"><Link to="/student/scores" className="text-brand underline">See all your scores</Link></p>
    </div>
  );
}
