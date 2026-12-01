import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Notice } from '../../components/ui';
import { useAuth } from '../../auth/AuthProvider';
import { supabase } from '../../lib/supabase';
import { EligibilityPanel, type Eligibility } from './EligibilityPanel';
import { useStudentShell } from './StudentShell';

interface Row { kind: 'oa' | 'ai_interview'; open_session_id: string | null; blocked_reason: string | null }
interface NextStep { text: string; to?: string; cta?: string }

/** The live application figures, counted from the shared applications table. */
interface JobSummary {
  openings: number;
  active: number;
  nextInterviewAt: string | null;
  unread: number;
}

/** Advice only. Every rule it reflects is enforced by the database. */
function nextStep(trackName: string | null, rows: Row[], elig: Eligibility | null): NextStep {
  if (!trackName) return { text: 'Choose your career track so we can show the right assessments.', to: '/student/profile', cta: 'Open profile' };
  const oa = rows.find((r) => r.kind === 'oa');
  const ai = rows.find((r) => r.kind === 'ai_interview');
  if (oa?.open_session_id) return { text: 'You have an online assessment in progress.', to: `/student/session/${oa.open_session_id}`, cta: 'Continue' };
  if (ai?.open_session_id) return { text: 'You have an AI interview in progress.', to: `/student/session/${ai.open_session_id}`, cta: 'Continue' };
  if (ai && !ai.blocked_reason) return { text: 'You’re ready for the AI interview.', to: '/student/ai-interview', cta: 'Start AI interview' };
  if (oa && !oa.blocked_reason && ai?.blocked_reason?.startsWith('Pass the online assessment')) {
    return { text: 'Take the online assessment. Passing it unlocks the AI interview.', to: '/student/online-assessment', cta: 'Start online assessment' };
  }
  if (elig?.state === 'eligible') return { text: 'You’ve reached the score needed for a human interview. Requests aren’t open yet.', to: '/student/human-interview', cta: 'See details' };
  if (ai?.blocked_reason) return { text: ai.blocked_reason, to: '/student/scores', cta: 'See your scores' };
  return { text: 'Keep your profile up to date.', to: '/student/profile', cta: 'Open profile' };
}

export default function StudentOverview() {
  const { session } = useAuth();
  const { name } = useStudentShell();
  const [trackName, setTrackName] = useState<string | null | undefined>(undefined);
  const [rows, setRows] = useState<Row[]>([]);
  const [elig, setElig] = useState<Eligibility | null>(null);
  const [jobs, setJobs] = useState<JobSummary | null>(null);
  const [error, setError] = useState(false);

  useEffect(() => {
    if (!supabase) return;
    void (async () => {
      const [sp, list, e] = await Promise.all([
        supabase!.from('student_profiles').select('career_tracks(name)').eq('user_id', session!.user.id).maybeSingle(),
        supabase!.rpc('list_my_assessments'),
        supabase!.rpc('get_my_eligibility'),
      ]);
      if (sp.error || list.error || e.error) { setError(true); return; }
      const t = sp.data as unknown as { career_tracks: { name: string } | null } | null;
      setTrackName(t?.career_tracks?.name ?? null);
      setRows((list.data ?? []) as Row[]);
      setElig(e.data as Eligibility);
    })();
  }, [session]);

  // Jobs and applications come from the same functions the Company Side writes
  // through, so these counts are never a separate copy of the truth. A failure
  // here is not treated as an overview failure: the assessment panels above are
  // still useful on their own.
  useEffect(() => {
    if (!supabase) return;
    let cancelled = false;
    void (async () => {
      const [search, apps, convos] = await Promise.all([
        supabase!.rpc('search_jobs', { p_limit: 1, p_offset: 0 }),
        supabase!.rpc('my_applications'),
        supabase!.rpc('list_conversations', { p_org: null }),
      ]);
      if (cancelled) return;
      const applications = (apps.data ?? []) as {
        status: string;
        next_interview_at: string | null;
      }[];
      const open = applications.filter(
        (a) => !['rejected', 'withdrawn', 'hired'].includes(a.status),
      );
      const nextAt = open
        .map((a) => a.next_interview_at)
        .filter((v): v is string => Boolean(v))
        .sort()[0] ?? null;
      setJobs({
        openings: Number((search.data as { total_count?: number }[] | null)?.[0]?.total_count ?? 0),
        active: open.length,
        nextInterviewAt: nextAt,
        unread: ((convos.data ?? []) as { unread_count: number }[]).reduce(
          (n, c) => n + (c.unread_count ?? 0),
          0,
        ),
      });
    })();
    return () => {
      cancelled = true;
    };
  }, [session]);

  const step = trackName === undefined ? null : nextStep(trackName, rows, elig);

  return (
    <div>
      <h1 className="text-3xl font-bold">{name ? `Welcome, ${name.split(' ')[0]}` : 'Welcome'}</h1>
      <p className="mt-2 max-w-2xl text-muted">Here’s where you are and what to do next.</p>
      {error && <div className="mt-6 max-w-2xl"><Notice tone="error">We couldn’t load your overview. Try again in a moment.</Notice></div>}

      {step && (
        <section className="mt-8 max-w-3xl rounded-2xl bg-navy p-6 text-white" aria-labelledby="next">
          <h2 id="next" className="font-display text-lg font-bold text-white">Your next step</h2>
          <p className="mt-2 text-white/90">{step.text}</p>
          {step.to && <Link to={step.to} className="mt-4 inline-flex items-center rounded-lg bg-white px-5 py-2.5 text-sm font-semibold text-navy hover:bg-mist">{step.cta}</Link>}
        </section>
      )}

      <div className="mt-6 grid max-w-3xl gap-4 sm:grid-cols-2">
        <section className="rounded-2xl border border-line bg-white p-6">
          <h2 className="text-lg font-bold">Career track</h2>
          <p className="mt-2 text-sm">{trackName === undefined ? 'Loading…' : trackName ?? 'Not selected yet'}</p>
          <Link to="/student/profile" className="mt-3 inline-block text-sm font-medium text-brand underline">{trackName ? 'Change track' : 'Choose a track'}</Link>
        </section>
        <section className="rounded-2xl border border-line bg-white p-6">
          <h2 className="text-lg font-bold">Jobs</h2>
          <p className="mt-2 text-sm">
            {jobs === null
              ? 'Loading…'
              : jobs.openings === 0
                ? 'No openings from verified employers right now.'
                : `${jobs.openings} opening${jobs.openings === 1 ? '' : 's'} from verified employers.`}
          </p>
          <Link to="/student/jobs" className="mt-3 inline-block text-sm font-medium text-brand underline">
            Browse jobs
          </Link>
        </section>
        <section className="rounded-2xl border border-line bg-white p-6">
          <h2 className="text-lg font-bold">My applications</h2>
          <p className="mt-2 text-sm">
            {jobs === null
              ? 'Loading…'
              : jobs.active === 0
                ? 'Nothing in progress.'
                : `${jobs.active} application${jobs.active === 1 ? '' : 's'} in progress.`}
          </p>
          {jobs?.nextInterviewAt && (
            <p className="mt-1 text-sm font-medium text-success">
              Interview on {new Date(jobs.nextInterviewAt).toLocaleString()}
            </p>
          )}
          {jobs != null && jobs.unread > 0 && (
            <p className="mt-1 text-sm font-medium text-brand">
              {jobs.unread} unread message{jobs.unread === 1 ? '' : 's'} from employers
            </p>
          )}
          <Link to="/student/applications" className="mt-3 inline-block text-sm font-medium text-brand underline">
            Track applications
          </Link>
        </section>
        <section className="rounded-2xl border border-line bg-white p-6">
          <h2 className="text-lg font-bold">Human interview</h2>
          <p className="mt-2 text-sm text-muted">Not open yet. It needs a qualifying AI interview score in your current track.</p>
          <Link to="/student/human-interview" className="mt-3 inline-block text-sm font-medium text-brand underline">See details</Link>
        </section>
      </div>
      {elig && <div className="mt-4 max-w-3xl"><EligibilityPanel elig={elig} /></div>}
    </div>
  );
}
