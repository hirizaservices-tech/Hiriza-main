import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Notice, StatusTag, WorkspaceHeader } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { EligibilityPanel, type Eligibility } from './EligibilityPanel';

export default function HumanInterview() {
  const [elig, setElig] = useState<Eligibility | null>(null);

  useEffect(() => {
    if (!supabase) return;
    void supabase.rpc('get_my_eligibility').then(({ data }) => { if (data) setElig(data as Eligibility); });
  }, []);

  return (
    <div className="stack-lg">
      <WorkspaceHeader
        title="Human interview"
        subtitle="A professional interviewer in your track evaluates you with a structured rubric. You can request one after reaching the AI interview score the administrator sets."
        actions={<StatusTag kind="building" />}
      />
      <Notice tone="warn">Requesting a human interview isn’t open yet. This page will show your request and any scheduled interview once it is.</Notice>
      {elig && <EligibilityPanel elig={elig} />}
      <p className="text-sm text-muted">
        See all your results on the <Link className="link" to="/student/scores">Scores</Link> page.
      </p>
    </div>
  );
}
