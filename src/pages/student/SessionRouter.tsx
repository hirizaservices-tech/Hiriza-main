import { useEffect, useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import InterviewSession from './InterviewSession';
import OaSession from './OaSession';

/** Online assessments and AI interviews are different experiences. Pick by the session's assessment type. */
export default function SessionRouter() {
  const { sessionId = '' } = useParams();
  const [kind, setKind] = useState<'oa' | 'ai_interview' | null | undefined>(undefined);

  useEffect(() => {
    if (!supabase) return;
    setKind(undefined);
    void supabase.from('assessment_sessions').select('id, assessment_templates(kind)').eq('id', sessionId).maybeSingle()
      .then(({ data }) => {
        const t = data as unknown as { assessment_templates: { kind: 'oa' | 'ai_interview' } | null } | null;
        setKind(t?.assessment_templates?.kind ?? null);
      });
  }, [sessionId]);

  if (kind === undefined) return <p className="text-muted" role="status">Loading…</p>;
  if (kind === null) {
    return (
      <div>
        <h1 className="text-2xl font-bold">We can’t find that attempt</h1>
        <p className="mt-2"><Link to="/student" className="text-brand underline">Back to your overview</Link></p>
      </div>
    );
  }
  return kind === 'oa' ? <OaSession /> : <InterviewSession />;
}
