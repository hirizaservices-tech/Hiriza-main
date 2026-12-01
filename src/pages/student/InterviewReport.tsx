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

function Bar({ value }: { value: number }) {
  return (
    <span className="h-2 overflow-hidden rounded-full bg-mist" aria-hidden="true">
      <span className="block h-full rounded-full bg-brand" style={{ width: `${Math.max(0, Math.min(100, value))}%` }} />
    </span>
  );
}

/** The analysis report shown after an AI interview. Eligibility comes from the database, never from the AI. */
export function InterviewReportView({ result, eligibility, turns, integrity }: { result: InterviewResult; eligibility: Eligibility | null; turns: ReportTurn[]; integrity?: Record<string, number> }) {
  const a = result.analysis;
  const notes = summarizeIntegrity(integrity);
  const dims = result.dimension_scores ?? {};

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

      <section className="mt-6 max-w-3xl rounded-2xl border border-line bg-white p-6" aria-labelledby="overall">
        <h2 id="overall" className="font-sans text-lg font-semibold text-ink">Overall</h2>
        <p className="mt-2"><span className="font-display text-5xl font-bold text-navy">{result.score}</span><span className="text-muted"> / 100</span></p>
        <p className="mt-1 text-sm text-muted">{result.is_demo ? 'Simulated, not a real evaluation' : 'Evaluated by an AI model against a fixed rubric'}</p>
        {a?.summary && <p className="mt-4 text-sm leading-relaxed">{a.summary}</p>}
        {!a?.summary && result.feedback && <p className="mt-4 text-sm leading-relaxed">{result.feedback}</p>}
      </section>

      {Object.keys(dims).length > 0 && (
        <section className="mt-6 max-w-3xl rounded-2xl border border-line bg-white p-6" aria-labelledby="dims">
          <h2 id="dims" className="text-xl font-bold">How you did overall</h2>
          <ul className="mt-4 space-y-3">
            {Object.entries(dims).map(([k, v]) => (
              <li key={k} className="grid grid-cols-[11rem_1fr_2.5rem] items-center gap-3 text-sm">
                <span>{DIM_LABEL[k] ?? k}</span><Bar value={v} /><span className="text-right text-muted">{v}</span>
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
                <div className="grid grid-cols-[9rem_1fr_2.5rem] items-center gap-3 text-sm">
                  <span className="font-medium">{s.skill}</span><Bar value={s.score} /><span className="text-right text-muted">{s.score}</span>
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
            <section className="rounded-2xl border border-line bg-white p-6" aria-labelledby="strengths">
              <h2 id="strengths" className="text-lg font-bold">Where you’re strong</h2>
              <ul className="mt-3 list-disc space-y-2 pl-5 text-sm">{a.strengths.map((s) => <li key={s}>{s}</li>)}</ul>
            </section>
          )}
          {a.improvements && a.improvements.length > 0 && (
            <section className="rounded-2xl border border-line bg-white p-6" aria-labelledby="improve">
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
      <p className="mt-4 text-sm"><Link to="/student/scores" className="text-brand underline">See all your scores</Link></p>
    </div>
  );
}
