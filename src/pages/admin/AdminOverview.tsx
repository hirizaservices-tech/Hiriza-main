import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Notice, WorkspaceHeader } from '../../components/ui';
import { supabase } from '../../lib/supabase';

interface Overview { students: number; interviewers: number; companies: number; startups: number; students_with_track: number }

export default function AdminOverview() {
  const [overview, setOverview] = useState<Overview | null>(null);
  const [error, setError] = useState(false);

  useEffect(() => {
    if (!supabase) return;
    void supabase.rpc('admin_overview').then(({ data, error: err }) => {
      if (err) setError(true); else setOverview(data as Overview);
    });
  }, []);

  const metrics = overview ? ([
    { label: 'Students', value: overview.students, accent: '' },
    { label: 'With a track', value: overview.students_with_track, accent: 'tile-accent-violet' },
    { label: 'Companies', value: overview.companies, accent: 'tile-accent-success' },
    { label: 'Interviewers', value: overview.interviewers, accent: '' },
    { label: 'Startups', value: overview.startups, accent: 'tile-accent-amber' },
  ] as const) : [];

  return (
    <div className="stack-lg">
      <WorkspaceHeader
        title="Platform overview"
        subtitle="Real-time counts across candidate, employer, and evaluation accounts."
        actions={
          <div className="row">
            <Link to="/admin/companies" className="btn-secondary btn-sm">Verify companies</Link>
            <Link to="/admin/jobs" className="btn-primary btn-sm">Moderate jobs</Link>
          </div>
        }
      />

      {error && <Notice tone="error">Couldn’t load administrator data. Check that your account has the admin role.</Notice>}

      {!error && !overview && supabase && (
        <div className="tile-grid" aria-busy="true" role="status">
          <span className="sr-only">Loading overview…</span>
          {Array.from({ length: 5 }, (_, i) => (
            <div key={i} className="skeleton" style={{ height: '6.1rem' }} />
          ))}
        </div>
      )}

      {overview && (
        <>
          <dl className="tile-grid">
            {metrics.map((m) => (
              <div key={m.label} className="tile">
                <span className={`tile-accent ${m.accent}`} aria-hidden="true" />
                <dt className="tile-label">{m.label}</dt>
                <dd className="tile-value">{m.value}</dd>
              </div>
            ))}
          </dl>
          {overview.students === 0 && <p className="text-sm text-muted">No students have registered yet.</p>}
        </>
      )}

      <Notice tone="info">
        Student profile details (names, emails, colleges, resumes) are hidden from administrators. Assessment activity appears under anonymous candidate codes.
      </Notice>
    </div>
  );
}
