import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Notice } from '../../components/ui';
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
    <div>
      <h1 className="text-3xl font-bold">Scores</h1>
      <p className="mt-2 max-w-2xl text-muted">Every result from your assessments, across all tracks you’ve tried. A score shows how your answers did against a rubric; it isn’t proof of everything you can do.</p>
      {error && <div className="mt-6 max-w-2xl"><Notice tone="error">{error}</Notice></div>}
      {elig && <div className="mt-6 max-w-3xl"><EligibilityPanel elig={elig} /></div>}

      <section className="mt-8 max-w-3xl" aria-labelledby="history">
        <h2 id="history" className="text-xl font-bold">Your results</h2>
        {results && results.length === 0 && <p className="mt-2 text-sm text-muted">No results yet. Start with the <Link className="text-brand underline" to="/student/online-assessment">online assessment</Link>.</p>}
        {results && results.length > 0 && (
          <ul className="mt-3 divide-y divide-line rounded-2xl border border-line bg-white">
            {results.map((r) => (
              <li key={r.id} className="flex flex-wrap items-center justify-between gap-3 px-5 py-4 text-sm">
                <div>
                  <p className="font-medium">{r.assessment_sessions?.assessment_templates?.title ?? 'Assessment'} · {r.assessment_sessions?.assessment_templates?.career_tracks?.name ?? ''}</p>
                  <p className="text-muted">{new Date(r.created_at).toLocaleDateString()}{r.is_demo ? ' · Simulated, not a real evaluation' : ''}</p>
                </div>
                <div className="flex items-center gap-4">
                  <span className="font-display text-2xl font-bold text-navy">{r.score}</span>
                  <Link className="btn-quiet" to={`/student/session/${r.session_id}`}>View</Link>
                </div>
              </li>
            ))}
          </ul>
        )}
      </section>
    </div>
  );
}
