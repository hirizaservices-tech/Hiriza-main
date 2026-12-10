import { Link } from 'react-router-dom';
import { Notice } from '../../components/ui';
import { EligibilityPanel, type Eligibility } from './EligibilityPanel';
import { summarizeIntegrity } from '../../lib/integrity';

export interface ReportTurn { turn_no: number; role: 'interviewer' | 'candidate'; stage: string | null; content: string }
export interface ReportAnalysis {
  skills?: { skill: string; score: number; evidence: string }[];
  strengths?: string[];
  improvements?: string[];
  summary?: string;
  questions_answered?: number;
  questions_planned?: number;
  completed?: boolean;
}
export interface InterviewResult {
  score: number;
  dimension_scores: Record<string, number> | null;
  feedback: string | null;
  analysis: ReportAnalysis | null;
  provider: string;
  is_demo: boolean;
}

const DIM_LABEL: Record<string, string> = {
  technical_knowledge: 'Technical knowledge', problem_solving: 'Problem-solving', communication: 'Communication',
  clarity_of_reasoning: 'Clarity of reasoning', relevance: 'Relevance',
};

/** Bars follow the palette rule (PDF p.4): under 70 apricot, 70 and above teal. Visual only. */
function Bar({ value }: { value: number }) {
  const v = Math.max(0, Math.min(100, value));
  return (
    <span className="progress" data-tone={v >= 70 ? 'pass' : 'gap'} aria-hidden="true">
      <span style={{ width: `${v}%` }} />
    </span>
  );
}

export type ResultTone = 'pass' | 'gap' | 'neutral';

/**
 * Which result state to show. It comes only from the database's eligibility decision
 * (get_my_eligibility), never from a threshold in the browser, and a simulated report
 * is always neutral because it is not a real evaluation.
 */
export function resultTone(result: Pick<InterviewResult, 'is_demo'>, eligibility: Eligibility | null): ResultTone {
  if (result.is_demo || !eligibility || !eligibility.track_selected) return 'neutral';
  if (eligibility.state === 'eligible') return 'pass';
  if (eligibility.state === 'not_yet') return 'gap';
  return 'neutral';
}

const RING: Record<ResultTone, string> = { pass: '#4FB5A5', gap: '#F2A65A', neutral: '#6D3AD6' };

function ScoreRing({ score, tone }: { score: number; tone: ResultTone }) {
  const v = Math.max(0, Math.min(100, score));
  return (
    <div
      className="relative grid h-32 w-32 shrink-0 place-items-center rounded-full"
      style={{ background: `conic-gradient(${RING[tone]} 0 ${v}%, var(--border) ${v}% 100%)` }}
      role="img"
      aria-label={`Overall score ${score} out of 100`}
    >
      <div className="absolute inset-[10px] rounded-full bg-white" />
      <div className="relative text-center">
        <span className="block text-3xl font-extrabold leading-none text-ink">{score}</span>
        <span className="mt-1 block text-[11px] font-semibold text-muted">Overall / 100</span>
      </div>
    </div>
  );
}

/** The analysis report shown after an AI interview. Eligibility comes from the database, never from the AI. */
export function InterviewReportView({ result, eligibility, turns, integrity }: { result: InterviewResult; eligibility: Eligibility | null; turns: ReportTurn[]; integrity?: Record<string, number> }) {
  const a = result.analysis;
  const notes = summarizeIntegrity(integrity);
  const dims = result.dimension_scores ?? {};
  const tone = resultTone(result, eligibility);
  const gaps = a?.improvements ?? [];

  return (
    <div>
      <h1 className="text-3xl font-bold">Your interview report</h1>

      {result.is_demo && (
        <div className="mt-4 max-w-3xl">
          <Notice tone="warn">This report is simulated. No AI model read your answers, so the numbers below are placeholders. They are not a real evaluation and don’t count toward eligibility.</Notice>
        </div>
      )}
      {a && a.completed === false && (
        <div className="mt-4 max-w-3xl">
          <Notice tone="info">The interview ended early ({a.questions_answered} of {a.questions_planned} questions answered), so this report rests on less evidence.</Notice>
        </div>
      )}

      <section className="mt-6 max-w-3xl overflow-hidden rounded-2xl border border-line bg-white" aria-labelledby="overall" data-result={tone}>
        <div className="flex flex-wrap items-center justify-between gap-2 border-b border-line bg-lavender px-6 py-3">
          <h2 id="overall" className="text-base font-bold text-ink">Overall</h2>
          {tone === 'pass' && <span className="chip chip-pass">Passed</span>}
          {tone === 'gap' && <span className="chip chip-gap">Needs growth</span>}
          {tone === 'neutral' && result.is_demo && <span className="chip chip-neutral">Simulated</span>}
        </div>
        <div className="flex flex-col gap-6 p-6 sm:flex-row sm:items-center">
          <ScoreRing score={result.score} tone={tone} />
          <div className="min-w-0">
            <p><span className="text-4xl font-extrabold text-ink">{result.score}</span><span className="text-muted"> / 100</span></p>
            <p className="mt-1 text-sm text-muted">{result.is_demo ? 'Simulated, not a real evaluation' : 'Evaluated by an AI model against a fixed rubric'}</p>
            {a?.summary && <p className="mt-3 text-sm leading-relaxed">{a.summary}</p>}
            {!a?.summary && result.feedback && <p className="mt-3 text-sm leading-relaxed">{result.feedback}</p>}
          </div>
        </div>

        {tone === 'pass' && (
          <div className="mx-6 mb-2 alert alert-success">You’ve reached the score Hiriza requires for a human expert interview in your track.</div>
        )}
        {tone === 'gap' && (
          <div className="mx-6 mb-2 alert alert-warning">
            <strong>Skill gaps found.</strong>{' '}
            {gaps.length > 0 ? <>Focus on: {gaps.slice(0, 3).join(' · ')}</> : 'Practise again after the waiting period to raise your score.'}
          </div>
        )}

        {tone !== 'neutral' && (
          <div className="flex flex-wrap gap-3 p-6 pt-4">
            {tone === 'pass' ? (
              <>
                <Link to="/student/jobs" className="btn-pass">Browse jobs</Link>
                <Link to="/student/ai-interview" className="btn-outline-gap">Practise again</Link>
              </>
            ) : (
              <>
                <Link to="/student/ai-interview" className="btn-gap">Practise again</Link>
                <Link to="/student/jobs" className="btn-secondary">Browse jobs</Link>
              </>
            )}
          </div>
        )}
      </section>

      {Object.keys(dims).length > 0 && (
        <section className="mt-6 max-w-3xl rounded-2xl border border-line bg-white p-6" aria-labelledby="dims">
          <h2 id="dims" className="text-xl font-bold">How you did overall</h2>
          <ul className="mt-4 space-y-3">
            {Object.entries(dims).map(([k, v]) => (
              <li key={k} className="grid grid-cols-[minmax(0,9rem)_1fr_2.5rem] items-center gap-3 text-sm sm:grid-cols-[11rem_1fr_2.5rem]">
                <span>{DIM_LABEL[k] ?? k}</span><Bar value={v} /><span className="text-right font-semibold text-ink">{v}</span>
              </li>
            ))}
          </ul>
        </section>
      )}

      {a?.skills && a.skills.length > 0 && (
        <section className="mt-6 max-w-3xl rounded-2xl border border-line bg-white p-6" aria-labelledby="skills">
          <h2 id="skills" className="text-xl font-bold">Skill by skill</h2>
          <ul className="mt-4 divide-y divide-line">
            {a.skills.map((s) => (
              <li key={s.skill} className="py-3">
                <div className="grid grid-cols-[minmax(0,7rem)_1fr_2.5rem] items-center gap-3 text-sm sm:grid-cols-[9rem_1fr_2.5rem]">
                  <span className="font-medium text-ink">{s.skill}</span><Bar value={s.score} /><span className="text-right font-semibold text-ink">{s.score}</span>
                </div>
                <p className="mt-1 text-sm text-muted">{s.evidence}</p>
              </li>
            ))}
          </ul>
        </section>
      )}

      {a && ((a.strengths?.length ?? 0) > 0 || (a.improvements?.length ?? 0) > 0) && (
        <div className="mt-6 grid max-w-3xl gap-4 sm:grid-cols-2">
          {a.strengths && a.strengths.length > 0 && (
            <section className="rounded-2xl border border-line border-l-4 border-l-pass bg-white p-6" aria-labelledby="strengths">
              <h2 id="strengths" className="text-lg font-bold">Where you’re strong</h2>
              <ul className="mt-3 list-disc space-y-2 pl-5 text-sm">{a.strengths.map((s) => <li key={s}>{s}</li>)}</ul>
            </section>
          )}
          {a.improvements && a.improvements.length > 0 && (
            <section className="rounded-2xl border border-line border-l-4 border-l-gap bg-white p-6" aria-labelledby="improve">
              <h2 id="improve" className="text-lg font-bold">What to work on</h2>
              <ul className="mt-3 list-disc space-y-2 pl-5 text-sm">{a.improvements.map((s) => <li key={s}>{s}</li>)}</ul>
            </section>
          )}
        </div>
      )}

      {notes.length > 0 && (
        <section className="mt-6 max-w-3xl rounded-2xl border border-line bg-white p-6" aria-labelledby="notes">
          <h2 id="notes" className="text-lg font-bold">Interview notes</h2>
          <ul className="mt-3 list-disc space-y-1 pl-5 text-sm">
            {notes.map((n) => <li key={n.kind}>{n.label}: {n.count} time{n.count === 1 ? '' : 's'}</li>)}
          </ul>
          <p className="mt-3 text-xs text-muted">Your browser recorded these notes during the interview. They are for human review, they can be wrong, and they don’t change your score automatically.</p>
        </section>
      )}

      {eligibility && <div className="mt-6 max-w-3xl"><EligibilityPanel elig={eligibility} /></div>}

      {turns.length > 0 && (
        <details className="mt-6 max-w-3xl rounded-2xl border border-line bg-white p-5">
          <summary className="cursor-pointer font-medium">Read the full transcript</summary>
          <ol className="mt-4 space-y-3 text-sm">
            {turns.map((t) => (
              <li key={t.turn_no}>
                <p className="text-xs font-semibold text-muted">{t.role === 'interviewer' ? 'Interviewer' : 'You'}</p>
                <p className="whitespace-pre-wrap">{t.content}</p>
              </li>
            ))}
          </ol>
        </details>
      )}

      <p className="mt-6 max-w-3xl text-xs text-muted">
        This report is an AI assessment of this one interview. It isn’t proof of everything you can do, and it doesn’t guarantee a job. Eligibility for a human interview is decided by Hiriza’s score rule, not by the AI.
      </p>
      <p className="mt-4 text-sm"><Link to="/student/scores" className="link">See all your scores</Link></p>
    </div>
  );
}
