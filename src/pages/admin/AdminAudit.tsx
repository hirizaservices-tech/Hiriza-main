import { useEffect, useState } from 'react';
import { Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';

interface AuditRow { id: number; action: string; entity_type: string | null; entity_id: string | null; details: Record<string, unknown>; created_at: string }

function summary(a: AuditRow): string {
  const d = a.details ?? {};
  if ('old' in d || 'new' in d) return `${String(d.old ?? 'none')} to ${String(d.new ?? 'none')}`;
  if (typeof d.provider === 'string') return `provider: ${d.provider}`;
  if (typeof d.role === 'string') return `type: ${d.role}`;
  return '';
}

export default function AdminAudit() {
  const [rows, setRows] = useState<AuditRow[] | null>(null);
  const [error, setError] = useState(false);

  useEffect(() => {
    if (!supabase) return;
    void supabase.from('audit_logs').select('id, action, entity_type, entity_id, details, created_at').order('created_at', { ascending: false }).limit(100)
      .then(({ data, error: err }) => { if (err) setError(true); else setRows((data ?? []) as AuditRow[]); });
  }, []);

  return (
    <div>
      <h1 className="text-3xl font-bold">Audit log</h1>
      <p className="mt-2 max-w-2xl text-muted">The latest 100 sensitive actions. API key values are never recorded here.</p>
      {error && <div className="mt-6"><Notice tone="error">Couldn’t load the audit log.</Notice></div>}
      {rows && rows.length === 0 && <p className="mt-6 text-sm text-muted">No audited actions yet.</p>}
      {rows && rows.length > 0 && (
        <ul className="mt-6 divide-y divide-line rounded-2xl border border-line bg-white text-sm">
          {rows.map((a) => (
            <li key={a.id} className="px-5 py-3">
              <p className="font-medium">{a.action} <span className="font-normal text-muted">{a.entity_id ? `(${a.entity_id})` : ''}</span></p>
              <p className="text-muted">{summary(a)}{summary(a) ? ' · ' : ''}{new Date(a.created_at).toLocaleString()}</p>
            </li>
          ))}
        </ul>
      )}
    </div>
  );
}
