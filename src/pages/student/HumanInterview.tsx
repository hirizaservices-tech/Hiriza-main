import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Notice, StatusTag } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { EligibilityPanel, type Eligibility } from './EligibilityPanel';

export default function HumanInterview() {
  const [elig, setElig] = useState<Eligibility | null>(null);

  useEffect(() => {
    if (!supabase) return;
    void supabase.rpc('get_my_eligibility').then(({ data }) => { if (data) setElig(data as Eligibility); });
  }, []);

  return (
    <div>
      <div className="flex flex-wrap items-center gap-3">
        <h1 className="text-3xl font-bold">Human interview</h1>
        <StatusTag kind="building" />
      </div>
      <p className="mt-2 max-w-2xl text-muted">
        A professional interviewer in your track evaluates you with a structured rubric. You can request one after reaching the AI interview score the administrator sets.
      </p>
      <div className="mt-6 max-w-2xl"><Notice tone="warn">Requesting a human interview isn’t open yet. This page will show your request and any scheduled interview once it is.</Notice></div>
      {elig && <div className="mt-6 max-w-3xl"><EligibilityPanel elig={elig} /></div>}
      <p className="mt-6 text-sm text-muted">See all your results on the <Link className="text-brand underline" to="/student/scores">Scores</Link> page.</p>
    </div>
  );
}
