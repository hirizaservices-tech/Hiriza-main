import { useEffect, useState } from 'react';
import { Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';

export interface Attempt {
  candidate_code: string; track_name: string; kind: 'oa' | 'ai_interview'; status: string;
  started_at: string; submitted_at: string | null; score: number | null; provider: string | null; is_demo: boolean | null;
  dimension_scores: Record<string, number> | null; integrity_flags: number;
}

const STATUS: Record<string, string> = { in_progress: 'In progress', submitted: 'Submitted', scoring: 'Scoring', scored: 'Scored', failed: 'Scoring failed' };

function resultType(a: Attempt): string {
  if (a.score === null) return '';
  if (a.is_demo) return 'Simulated';
  return a.provider === 'auto-graded' ? 'Auto-graded' : 'AI-evaluated';
}

/** Anonymous attempts. The database never returns names, emails, or other profile details. */
export function AttemptsTable({ kind, emptyText }: { kind: 'oa' | 'ai_interview'; emptyText: string }) {
  const [rows, setRows] = useState<Attempt[] | null>(null);
  const [error, setError] = useState(false);

  useEffect(() => {
    if (!supabase) return;
    void supabase.rpc('admin_list_attempts', { p_kind: kind, p_limit: 200 }).then(({ data, error: err }) => {
      if (err) setError(true); else setRows((data ?? []) as Attempt[]);
    });
  }, [kind]);

  if (error) return <Notice tone="error">Couldn’t load attempts. Make sure migration 0004 has been run.</Notice>;
  if (!rows) return <p className="text-sm text-muted" role="status">Loading…</p>;
  if (rows.length === 0) return <p className="text-sm text-muted">{emptyText}</p>;

  return (
    <div className="overflow-x-auto rounded-2xl border border-line bg-white">
      <table className="w-full min-w-[40rem] text-left text-sm">
        <thead className="text-muted">
          <tr>
            {['Candidate', 'Track', 'Status', 'Score', 'Result type', ...(kind === 'ai_interview' ? ['Flags'] : []), 'Started'].map((h) => <th key={h} className="px-4 py-3 font-medium">{h}</th>)}
          </tr>
        </thead>
        <tbody className="divide-y divide-line">
          {rows.map((a, i) => (
            <tr key={`${a.candidate_code}-${a.started_at}-${i}`}>
              <td className="px-4 py-3 font-mono">{a.candidate_code}</td>
              <td className="px-4 py-3">{a.track_name}</td>
              <td className="px-4 py-3">{STATUS[a.status] ?? a.status}</td>
              <td className="px-4 py-3 font-semibold">{a.score ?? '—'}</td>
              <td className="px-4 py-3">{resultType(a)}</td>
              {kind === 'ai_interview' && <td className="px-4 py-3">{a.integrity_flags > 0 ? <span className="rounded-full bg-amber-100 px-2.5 py-0.5 text-xs font-semibold text-gap-800">{a.integrity_flags}</span> : '0'}</td>}
              <td className="px-4 py-3 text-muted">{new Date(a.started_at).toLocaleString()}</td>
            </tr>
          ))}
        </tbody>
      </table>
    </div>
  );
}
