import { useCallback, useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { studentMessage } from '../../lib/errors';
import { STAGES, TOTAL_QUESTIONS } from '../../../supabase/functions/_shared/interview.ts';

interface Row {
  template_id: string; kind: 'oa' | 'ai_interview'; title: string; instructions: string;
  question_count: number; open_session_id: string | null; blocked_reason: string | null;
  duration_minutes: number | null; negative_mark: number | null; camera_required: boolean | null;
}

const COPY = {
  oa: {
    heading: 'Online assessment',
    intro: 'A timed multiple-choice test, graded automatically, with an analysis as soon as you finish. Pass it to unlock the AI interview.',
    badge: 'Graded automatically',
  },
  ai_interview: {
    heading: 'AI interview',
    intro: 'A conversation with an AI interviewer who asks about your background, skills, and projects, follows up on your answers, and then writes you an analysis report. It unlocks after you pass the online assessment.',
    badge: 'Evaluated by an AI model',
  },
} as const;

export default function AssessmentList({ kind }: { kind: 'oa' | 'ai_interview' }) {
  const navigate = useNavigate();
  const [rows, setRows] = useState<Row[] | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [agreed, setAgreed] = useState(false);
  const [cameraOk, setCameraOk] = useState(false);
  const copy = COPY[kind];

  const load = useCallback(async () => {
    if (!supabase) return;
    const { data, error: err } = await supabase.rpc('list_my_assessments');
    if (err) { setError('We couldn’t load your assessments. Try again in a moment.'); return; }
    setError(null);
    setRows(((data ?? []) as Row[]).filter((r) => r.kind === kind));
  }, [kind]);

  useEffect(() => { setRows(null); void load(); }, [load]);

  async function start(row: Row) {
    if (!supabase) return;
    setBusyId(row.template_id); setError(null);
    if (row.kind === 'ai_interview' && !agreed) { setError('Please tick the box to confirm you have read the notice.'); setBusyId(null); return; }
    if (row.kind === 'ai_interview' && row.camera_required && !cameraOk) { setError('This interview needs your camera to be on. Please tick the camera box to continue.'); setBusyId(null); return; }
    const { data, error: err } = await supabase.rpc('start_assessment', {
      p_template_id: row.template_id,
      p_consent: row.kind === 'ai_interview' ? agreed : false,
      p_camera_consent: row.kind === 'ai_interview' ? cameraOk : false,
    });
    setBusyId(null);
    if (err || !data) { setError(studentMessage(err, 'We couldn’t start this. Try again.')); void load(); return; }
    navigate(`/student/session/${data as string}`);
  }

  return (
    <div>
      <h1 className="text-3xl font-bold">{copy.heading}</h1>
      <p className="mt-2 max-w-2xl text-muted">{copy.intro} Neither one guarantees a job; they show what you can do today.</p>

      {error && <div className="mt-6 max-w-2xl"><Notice tone="error">{error}</Notice></div>}
      {!rows && !error && <p className="mt-8 text-muted" role="status">Loading…</p>}

      {rows && rows.length === 0 && (
        <div className="mt-8 max-w-2xl">
          <Notice tone="warn">Select a career track on <Link className="underline" to="/student/profile">your profile</Link> to see the {copy.heading.toLowerCase()} for it.</Notice>
        </div>
      )}

      {rows && rows.length > 0 && (
        <ul className="mt-8 grid max-w-3xl gap-4">
          {rows.map((r) => (
            <li key={r.template_id} className="rounded-2xl border border-line bg-white p-6">
              <h2 className="text-xl font-bold">{r.title}</h2>
              <p className="text-sm text-brand">
                {copy.badge} · {r.kind === 'ai_interview' ? `about ${TOTAL_QUESTIONS} questions` : `${r.question_count} questions`}
                {r.duration_minutes ? ` · ${r.kind === 'ai_interview' ? 'up to ' : ''}${r.duration_minutes} minutes` : ''}
                {r.kind === 'oa' ? (r.negative_mark && r.negative_mark > 0 ? ' · wrong answers lose marks' : ' · no negative marking') : ''}
              </p>
              <p className="mt-3 text-sm text-muted">{r.instructions}</p>
              {r.kind === 'ai_interview' && !r.open_session_id && !r.blocked_reason && (
                <div className="mt-4 rounded-xl border border-line bg-mist p-4 text-sm">
                  <h3 className="font-sans text-base font-semibold text-ink">Before you start</h3>
                  <ul className="mt-2 list-disc space-y-1.5 pl-5 text-ink">
                    <li>This interview is run and evaluated by AI, not by a person.</li>
                    <li>It covers {STAGES.map((s) => s.label.toLowerCase()).join(', ')}, with follow-up questions based on your answers.</li>
                    <li>The AI reads your answers and a summary of your skills, projects, and experience from your profile and resume. Your name, email, phone number, and links are removed first. This text is sent to a third-party AI provider to write the questions and your report.</li>
                    <li>The result is an assessment of this interview only. It doesn’t guarantee a job.</li>
                    <li>You can answer by typing or, in Chrome and Edge, by voice, and have the questions read aloud. With voice, your browser’s speech service turns speech into text, and Chrome and Edge send the audio to the browser maker. Hiriza never receives or stores audio, only the text you send.</li>
                    <li>If you use your camera, the picture and any face checks stay in your browser. Hiriza doesn’t record, upload, or store video.</li>
                    <li>While the interview is open, Hiriza notes when you leave the interview tab, paste text into an answer, or the camera stops. These notes are for human review and never change your score automatically. They come from your own browser, so they can be wrong.</li>
                  </ul>
                  <label className="mt-3 flex cursor-pointer items-start gap-2 font-medium text-ink">
                    <input type="checkbox" className="mt-1" checked={agreed} onChange={(e) => setAgreed(e.target.checked)} />
                    <span>I’ve read this and I agree to take the interview.</span>
                  </label>
                  <label className="mt-2 flex cursor-pointer items-start gap-2 font-medium text-ink">
                    <input type="checkbox" className="mt-1" checked={cameraOk} onChange={(e) => setCameraOk(e.target.checked)} />
                    <span>{r.camera_required ? 'I agree to use my camera during the interview (required).' : 'I’d like to turn on my camera during the interview (optional).'}</span>
                  </label>
                </div>
              )}
              <div className="mt-4">
                {r.open_session_id ? (
                  <Link className="btn-primary" to={`/student/session/${r.open_session_id}`}>Continue your attempt</Link>
                ) : r.blocked_reason ? (
                  <p className="text-sm font-medium text-ink" role="status">{r.blocked_reason}</p>
                ) : (
                  <button className="btn-primary" disabled={busyId === r.template_id} onClick={() => void start(r)}>
                    {busyId === r.template_id ? 'Starting…' : 'Start'}
                  </button>
                )}
              </div>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
