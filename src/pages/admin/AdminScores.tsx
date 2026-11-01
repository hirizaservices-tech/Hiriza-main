import { useEffect, useState } from 'react';
import { Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { AttemptsTable } from './AttemptsTable';

interface Summary { track_name: string; kind: 'oa' | 'ai_interview'; attempts: number; scored: number; avg_score: number | null; simulated: number }

export default function AdminScores() {
  const [rows, setRows] = useState<Summary[] | null>(null);
  const [error, setError] = useState(false);

  useEffect(() => {
    if (!supabase) return;
    void supabase.rpc('admin_score_summary').then(({ data, error: err }) => {
      if (err) setError(true); else setRows((data ?? []) as Summary[]);
    });
  }, []);

  return (
    <div>
      <h1 className="text-3xl font-bold">Assessment scores</h1>
      <p className="mt-2 max-w-2xl text-muted">Averages count real results only. Simulated AI results are listed separately.</p>

      <section className="mt-6" aria-labelledby="summary">
        <h2 id="summary" className="text-xl font-bold">By track</h2>
        {error && <div className="mt-3"><Notice tone="error">Couldn’t load the summary. Make sure migration 0004 has been run.</Notice></div>}
        {rows && rows.length === 0 && <p className="mt-2 text-sm text-muted">No assessment attempts yet.</p>}
        {rows && rows.length > 0 && (
          <div className="mt-3 overflow-x-auto rounded-2xl border border-line bg-white">
            <table className="w-full min-w-[36rem] text-left text-sm">
              <thead className="text-muted">
                <tr>{['Track', 'Type', 'Attempts', 'Scored', 'Average (real)', 'Simulated'].map((h) => <th key={h} className="px-4 py-3 font-medium">{h}</th>)}</tr>
              </thead>
              <tbody className="divide-y divide-line">
                {rows.map((r) => (
                  <tr key={`${r.track_name}-${r.kind}`}>
                    <td className="px-4 py-3">{r.track_name}</td>
                    <td className="px-4 py-3">{r.kind === 'oa' ? 'Online assessment' : 'AI interview'}</td>
                    <td className="px-4 py-3">{r.attempts}</td>
                    <td className="px-4 py-3">{r.scored}</td>
                    <td className="px-4 py-3 font-semibold">{r.avg_score ?? '—'}</td>
                    <td className="px-4 py-3">{r.simulated}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </section>

      <section className="mt-10" aria-labelledby="oa">
        <h2 id="oa" className="mb-3 text-xl font-bold">Online assessment attempts</h2>
        <AttemptsTable kind="oa" emptyText="No online assessments yet." />
      </section>
    </div>
  );
}
