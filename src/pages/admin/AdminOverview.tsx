import { useEffect, useState } from 'react';
import { Notice } from '../../components/ui';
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
    ['Students', overview.students],
    ['Students with a track', overview.students_with_track],
    ['Interviewers', overview.interviewers],
    ['Companies', overview.companies],
    ['Startups', overview.startups],
  ] as const) : [];

  return (
    <div>
      <h1 className="text-3xl font-bold">Overview</h1>
      {error && <div className="mt-6 max-w-2xl"><Notice tone="error">Couldn’t load administrator data. Check that your account has the admin role.</Notice></div>}
      {overview && (
        <>
          <dl className="mt-6 grid grid-cols-2 gap-3 sm:grid-cols-3 lg:grid-cols-5">
            {metrics.map(([label, value]) => (
              <div key={label} className="rounded-xl border border-line bg-white p-4">
                <dt className="text-sm text-muted">{label}</dt>
                <dd className="mt-1 font-display text-3xl font-bold text-navy">{value}</dd>
              </div>
            ))}
          </dl>
          {overview.students === 0 && <p className="mt-3 text-sm text-muted">No students have registered yet.</p>}
        </>
      )}
      <div className="mt-8 max-w-2xl">
        <Notice tone="info">Student profile details (names, emails, colleges, resumes) are hidden from administrators. Assessment activity appears under anonymous candidate codes.</Notice>
      </div>
    </div>
  );
}
