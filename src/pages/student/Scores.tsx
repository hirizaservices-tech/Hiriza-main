import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { EmptyPanel, LoadingRows, Notice, WorkspaceHeader } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { EligibilityPanel, type Eligibility } from './EligibilityPanel';

interface ResultRow {
  id: string; session_id: string; score: number; is_demo: boolean; provider: string; created_at: string;
  assessment_sessions: { assessment_templates: { title: string; career_tracks: { name: string } | null } | null } | null;
}

export default function Scores() {
  const [elig, setElig] = useState<Eligibility | null>(null);
  const [results, setResults] = useState<ResultRow[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!supabase) return;
    void (async () => {
      const [e, res] = await Promise.all([
        supabase!.rpc('get_my_eligibility'),
        supabase!.from('assessment_results')
          .select('id, session_id, score, is_demo, provider, created_at, assessment_sessions(assessment_templates(title, career_tracks(name)))')
          .order('created_at', { ascending: false }),
      ]);
      if (e.error || res.error) { setError('We couldn’t load your scores. Try again in a moment.'); return; }
      setElig(e.data as Eligibility);
      setResults((res.data ?? []) as unknown as ResultRow[]);
    })();
  }, []);

  return (
    <div className="stack-lg">
      <WorkspaceHeader
        title="Scores"
        subtitle="Every result from your assessments, across all tracks you’ve tried. A score shows how your answers did against a rubric; it isn’t proof of everything you can do."
      />

      {error && <Notice tone="error">{error}</Notice>}
      {!error && results === null && supabase && <LoadingRows label="Loading your scores…" rows={3} />}
      {elig && <EligibilityPanel elig={elig} />}

      <section aria-labelledby="history" className="stack">
        <h2 id="history" className="font-display text-xl font-bold text-ink">Your results</h2>
        {results && results.length === 0 && (
          <EmptyPanel
            title="No assessment results yet"
            text="Start with the online assessment to establish your baseline and unlock the AI interview."
            action={<Link className="btn-primary btn-sm" to="/student/online-assessment">Start online assessment</Link>}
          />
        )}
        {results && results.length > 0 && (
          <div className="table-wrap">
            <table className="dtable">
              <thead>
                <tr>
                  <th>Assessment</th>
                  <th>Track</th>
                  <th>Date</th>
                  <th className="dtable-num">Score</th>
                  <th>Status</th>
                  <th className="dtable-num">Report</th>
                </tr>
              </thead>
              <tbody>
                {results.map((r) => {
                  const passed = r.score >= 70;
                  return (
                    <tr key={r.id}>
                      <td className="font-semibold text-ink">
                        {r.assessment_sessions?.assessment_templates?.title ?? 'Assessment'}
                        {r.is_demo && <span className="ml-2 chip chip-neutral">Simulated</span>}
                      </td>
                      <td className="text-body">{r.assessment_sessions?.assessment_templates?.career_tracks?.name ?? '—'}</td>
                      <td className="text-muted">{new Date(r.created_at).toLocaleDateString()}</td>
                      <td className="dtable-num font-display text-lg font-bold text-ink">{r.score}%</td>
                      <td>
                        <span className={`chip ${passed ? 'chip-pass' : 'chip-gap'}`}>
                          {passed ? 'Strong' : 'Needs growth'}
                        </span>
                      </td>
                      <td className="dtable-num">
                        <Link className="btn-secondary btn-sm" to={`/student/session/${r.session_id}`}>View report</Link>
                      </td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </section>
    </div>
  );
}
