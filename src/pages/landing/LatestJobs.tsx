import { Link } from 'react-router-dom';
import { isBackendConfigured } from '../../lib/supabase';
import { useRpcQuery } from '../../company/useRpc';
import { formatPlace } from '../../company/components/kit';
import { EMPLOYMENT_TYPE_LABEL, WORK_ARRANGEMENT_LABEL, type JobSearchRow } from '../../types/domain';
import { useAuth } from '../../auth/AuthProvider';

const SHOWN = 4;

/** Link into the candidate job pages: straight in for a signed-in candidate, otherwise through login. */
export function jobLink(jobId: string | null, role: string | null, signedIn: boolean): string {
  const path = jobId ? `/student/jobs/${encodeURIComponent(jobId)}` : '/student/jobs';
  return signedIn && role === 'student' ? path : `/login?next=${encodeURIComponent(path)}`;
}

/**
 * "Latest openings" on the landing page. Reads the same public search_jobs() RPC the
 * candidate workspace uses (anon-executable, employer identity masked by the database),
 * so nothing here is sample data. Hidden entirely when there is nothing real to show.
 */
export function LatestJobs() {
  const { session, role } = useAuth();
  const q = useRpcQuery<JobSearchRow[]>('search_jobs', { p_limit: SHOWN, p_offset: 0 }, { skip: !isBackendConfigured });

  return (
    <section id="jobs" className="section-wrap" aria-labelledby="jobs-title">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h2 id="jobs-title" className="text-xl font-bold sm:text-2xl">Latest openings</h2>
          <p className="mt-1 text-sm text-muted">From employers Hiriza has verified. Employer names stay confidential until you apply.</p>
        </div>
        <Link className="link text-sm" to={jobLink(null, role, Boolean(session))}>View all jobs</Link>
      </div>

      <div className="mt-6">
        {!isBackendConfigured && (
          <p className="alert alert-info">Live openings appear here once the platform is connected to its backend.</p>
        )}
        {isBackendConfigured && q.loading && !q.data && (
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4" role="status" aria-busy="true">
            <span className="sr-only">Loading openings…</span>
            {Array.from({ length: SHOWN }, (_, i) => <div key={i} className="skeleton h-40 rounded-xl" />)}
          </div>
        )}
        {isBackendConfigured && q.error && (
          <p className="alert alert-error">{q.error ?? "We couldn’t load openings right now. Please try again later."}</p>
        )}
        {isBackendConfigured && q.data && q.data.length === 0 && (
          <p className="alert alert-info">No openings from verified employers right now. Create a profile and practise while new roles arrive.</p>
        )}
        {q.data && q.data.length > 0 && (
          <ul className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            {q.data.slice(0, SHOWN).map((job) => (
              <li key={job.job_id} className="job-card">
                <h3 className="job-card-title">{job.title}</h3>
                <p className="job-card-meta">
                  {job.org_name} · {job.work_arrangement === 'remote' ? 'Remote' : formatPlace(job.location_city, job.location_country)}
                </p>
                <div className="mt-3 flex flex-wrap gap-1.5">
                  <span className="chip chip-violet">{EMPLOYMENT_TYPE_LABEL[job.employment_type]}</span>
                  {job.work_arrangement !== 'on_site' && <span className="chip chip-neutral">{WORK_ARRANGEMENT_LABEL[job.work_arrangement]}</span>}
                </div>
                <div className="mt-auto pt-4">
                  <Link to={jobLink(job.job_id, role, Boolean(session))} className="btn-secondary btn-sm w-full">View job</Link>
                </div>
              </li>
            ))}
          </ul>
        )}
      </div>
    </section>
  );
}
