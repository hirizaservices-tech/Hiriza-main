import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Notice, WorkspaceHeader } from '../../components/ui';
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
    if (!supabase || !session) return;
    let cancelled = false;
    void (async () => {
      try {
        const [sp, list, e] = await Promise.all([
          supabase.from('student_profiles').select('career_tracks(name)').eq('user_id', session.user.id).maybeSingle(),
          supabase.rpc('list_my_assessments'),
          supabase.rpc('get_my_eligibility'),
        ]);
        if (cancelled) return;
        if (sp.error || list.error || e.error) { setError(true); return; }
        const t = sp.data as unknown as { career_tracks: { name: string } | null } | null;
        setTrackName(t?.career_tracks?.name ?? null);
        setRows((list.data ?? []) as Row[]);
        setElig(e.data as Eligibility);
      } catch {
        if (!cancelled) setError(true);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [session]);

  useEffect(() => {
    if (!supabase || !session) return;
    let cancelled = false;
    void (async () => {
      try {
        const [search, apps, convos] = await Promise.all([
          supabase.rpc('search_jobs', { p_limit: 1, p_offset: 0 }),
          supabase.rpc('my_applications'),
          supabase.rpc('list_conversations', { p_org: null }),
        ]);
        if (cancelled) return;
        if (search.error || apps.error || convos.error) {
          setError(true);
          return;
        }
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
      } catch {
        if (!cancelled) setError(true);
      }
    })();
    return () => {
      cancelled = true;
    };
  }, [session]);

  const step = trackName === undefined ? null : nextStep(trackName, rows, elig);

  return (
    <div className="stack-lg">
      <WorkspaceHeader
        title={name ? `Welcome, ${name.split(' ')[0]}` : 'Welcome'}
        subtitle="Here’s where you are in your preparation and job applications."
        actions={<Link to="/student/jobs" className="btn-secondary btn-sm">Browse jobs</Link>}
      />

      {error && <Notice tone="error">We couldn’t load your overview. Try again in a moment.</Notice>}

      {step && (
        <section className="card card-pad bg-lavender" aria-labelledby="next">
          <div className="flex flex-wrap items-center justify-between gap-4">
            <div className="min-w-0 max-w-2xl">
              <span className="chip chip-violet">Recommended next step</span>
              <h2 id="next" className="mt-2.5 font-display text-lg font-bold text-ink">Your next step</h2>
              <p className="mt-1 text-sm text-body">{step.text}</p>
            </div>
            {step.to && <Link to={step.to} className="btn-primary shrink-0">{step.cta}</Link>}
          </div>
        </section>
      )}

      <div className="grid gap-4 sm:grid-cols-2">
        <section className="card card-pad flex flex-col justify-between">
          <div>
            <p className="tile-label">Career track</p>
            <h2 className="mt-2 font-display text-lg font-bold text-ink">
              {trackName === undefined ? (
                <span className="skeleton inline-block h-6 w-40 align-middle" />
              ) : (
                trackName ?? 'Not selected yet'
              )}
            </h2>
            <p className="mt-1.5 text-sm text-muted">
              {trackName ? 'Your assessments and rubric follow this track.' : 'Pick a track to unlock your online assessment.'}
            </p>
          </div>
          <div className="mt-4">
            <Link to="/student/profile" className="link text-sm">{trackName ? 'Change track' : 'Choose a track'}</Link>
          </div>
        </section>

        <section className="card card-pad flex flex-col justify-between">
          <div>
            <p className="tile-label">Verified openings</p>
            <h2 className="mt-2 font-display text-lg font-bold text-ink">
              {jobs === null ? (
                <span className="skeleton inline-block h-6 w-36 align-middle" />
              ) : jobs.openings === 0 ? (
                'No openings right now'
              ) : (
                `${jobs.openings} open role${jobs.openings === 1 ? '' : 's'}`
              )}
            </h2>
            <p className="mt-1.5 text-sm text-muted">Openings from employers verified by Hiriza.</p>
          </div>
          <div className="mt-4">
            <Link to="/student/jobs" className="link text-sm">Browse jobs</Link>
          </div>
        </section>

        <section className="card card-pad flex flex-col justify-between">
          <div>
            <p className="tile-label">My applications</p>
            <h2 className="mt-2 font-display text-lg font-bold text-ink">
              {jobs === null ? (
                <span className="skeleton inline-block h-6 w-36 align-middle" />
              ) : jobs.active === 0 ? (
                'Nothing in progress'
              ) : (
                `${jobs.active} active application${jobs.active === 1 ? '' : 's'}`
              )}
            </h2>
            {jobs?.nextInterviewAt && (
              <p className="mt-1.5 text-sm font-medium text-pass-800">
                Interview on {new Date(jobs.nextInterviewAt).toLocaleString()}
              </p>
            )}
            {jobs != null && jobs.unread > 0 && (
              <p className="mt-1 text-sm font-medium text-brand">
                {jobs.unread} unread message{jobs.unread === 1 ? '' : 's'} from employers
              </p>
            )}
          </div>
          <div className="mt-4 flex flex-wrap gap-4">
            <Link to="/student/applications" className="link text-sm">Track applications</Link>
            {jobs != null && jobs.unread > 0 && (
              <Link to="/student/messages" className="link text-sm">Open messages</Link>
            )}
          </div>
        </section>

        <section className="card card-pad flex flex-col justify-between">
          <div>
            <div className="flex items-center justify-between gap-2">
              <p className="tile-label">Human interview</p>
              <span className="chip chip-neutral">In development</span>
            </div>
            <h2 className="mt-2 font-display text-lg font-bold text-ink">Expert evaluation</h2>
            <p className="mt-1.5 text-sm text-muted">
              Not open yet. Requires a qualifying AI interview score in your current track.
            </p>
          </div>
          <div className="mt-4">
            <Link to="/student/human-interview" className="link text-sm">See details</Link>
          </div>
        </section>
      </div>

      {elig && <EligibilityPanel elig={elig} />}
    </div>
  );
}
