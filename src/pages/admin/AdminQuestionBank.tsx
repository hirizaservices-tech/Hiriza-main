import { useCallback, useEffect, useState, type ChangeEvent } from 'react';
import { Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { CSV_TEMPLATE, rowsFromCsv } from '../../lib/questionImport';

interface Readiness {
  track_name: string; easy_approved: number; medium_approved: number; hard_approved: number; draft_total: number;
  need_easy: number; need_medium: number; need_hard: number;
}
interface BankRow {
  id: string; track_name: string; difficulty: 'easy' | 'medium' | 'hard'; topic: string; prompt: string; options: string[];
  correct_option: number; status: 'draft' | 'approved' | 'retired'; source: string; times_served: number; times_correct: number;
}
interface Track { slug: string; name: string }
interface ImportOutcome { inserted: number; duplicates: number; errors: { row: number; error: string }[]; parseErrors: { line: number; error: string }[] }

const PAGE = 50;
const REPEAT_TARGET = 5; // a bank this many times bigger than one test keeps repeats rare

export default function AdminQuestionBank() {
  const [readiness, setReadiness] = useState<Readiness[] | null>(null);
  const [tracks, setTracks] = useState<Track[]>([]);
  const [loadError, setLoadError] = useState(false);

  const loadReadiness = useCallback(async () => {
    if (!supabase) return;
    const [r, t] = await Promise.all([
      supabase.rpc('admin_bank_readiness'),
      supabase.from('career_tracks').select('slug, name').order('sort_order'),
    ]);
    if (r.error || t.error) { setLoadError(true); return; }
    setLoadError(false);
    setReadiness((r.data ?? []) as Readiness[]);
    setTracks((t.data ?? []) as Track[]);
  }, []);
  useEffect(() => { void loadReadiness(); }, [loadReadiness]);

  return (
    <div>
      <h1 className="text-3xl font-bold">Question bank</h1>
      <p className="mt-2 max-w-2xl text-muted">
        Online assessments draw random questions from the approved ones in this bank. Imported questions start as drafts and are never shown to students until you approve them.
      </p>
      {loadError && <div className="mt-6 max-w-2xl"><Notice tone="error">Couldn’t load the bank. Make sure migration 0005 has been run.</Notice></div>}

      <Readiness rows={readiness} />
      <ImportPanel onDone={loadReadiness} />
      <ReviewPanel tracks={tracks} onChanged={loadReadiness} />
    </div>
  );
}

function Readiness({ rows }: { rows: Readiness[] | null }) {
  return (
    <section className="mt-8" aria-labelledby="ready">
      <h2 id="ready" className="text-xl font-bold">Is each track ready?</h2>
      <p className="mt-1 max-w-3xl text-sm text-muted">
        A track is ready when it has at least as many approved questions of each difficulty as one test uses. To keep repeats rare, aim for about {REPEAT_TARGET} times that. Each cell shows approved questions, then what one test needs.
      </p>
      {rows && (
        <div className="mt-3 overflow-x-auto rounded-2xl border border-line bg-white">
          <table className="w-full min-w-[40rem] text-left text-sm">
            <thead className="text-muted">
              <tr>{['Track', 'Easy', 'Medium', 'Hard', 'Drafts waiting', 'Status'].map((h) => <th key={h} className="px-4 py-3 font-medium">{h}</th>)}</tr>
            </thead>
            <tbody className="divide-y divide-line">
              {rows.map((r) => {
                const ready = r.easy_approved >= r.need_easy && r.medium_approved >= r.need_medium && r.hard_approved >= r.need_hard;
                const rich = r.easy_approved >= r.need_easy * REPEAT_TARGET && r.medium_approved >= r.need_medium * REPEAT_TARGET && r.hard_approved >= r.need_hard * REPEAT_TARGET;
                return (
                  <tr key={r.track_name}>
                    <td className="px-4 py-3 font-medium">{r.track_name}</td>
                    <td className="px-4 py-3">{r.easy_approved} / {r.need_easy}</td>
                    <td className="px-4 py-3">{r.medium_approved} / {r.need_medium}</td>
                    <td className="px-4 py-3">{r.hard_approved} / {r.need_hard}</td>
                    <td className="px-4 py-3">{r.draft_total}</td>
                    <td className="px-4 py-3">
                      <span className={`rounded-full px-2.5 py-0.5 text-xs font-semibold ${!ready ? 'bg-amber-100 text-gap-800' : rich ? 'bg-success-100 text-success' : 'bg-mist text-ink'}`}>
                        {!ready ? 'Not ready' : rich ? 'Ready, large bank' : 'Ready, repeats likely'}
                      </span>
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

function ImportPanel({ onDone }: { onDone: () => Promise<void> }) {
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [outcome, setOutcome] = useState<ImportOutcome | null>(null);
  const [message, setMessage] = useState<string | null>(null);
  const [copied, setCopied] = useState(false);

  function onFile(e: ChangeEvent<HTMLInputElement>) {
    const file = e.target.files?.[0];
    e.target.value = '';
    if (!file) return;
    if (file.size > 2 * 1024 * 1024) { setMessage('That file is larger than 2 MB.'); return; }
    const reader = new FileReader();
    reader.onload = () => setText(String(reader.result ?? ''));
    reader.onerror = () => setMessage('Couldn’t read that file.');
    reader.readAsText(file);
  }

  async function runImport() {
    if (!supabase) return;
    setMessage(null); setOutcome(null);
    const parsed = rowsFromCsv(text);
    if (parsed.rows.length === 0) { setOutcome({ inserted: 0, duplicates: 0, errors: [], parseErrors: parsed.errors }); return; }
    setBusy(true);
    const { data, error } = await supabase.rpc('admin_bank_import', { p_rows: parsed.rows, p_source: 'csv' });
    setBusy(false);
    if (error) { setMessage('The import failed. Check your permissions and that migration 0005 has been run.'); return; }
    const d = data as { inserted: number; duplicates: number; errors: { row: number; error: string }[] };
    setOutcome({ inserted: d.inserted, duplicates: d.duplicates, errors: d.errors, parseErrors: parsed.errors });
    if (d.inserted > 0) { setText(''); await onDone(); }
  }

  async function copyTemplate() {
    try { await navigator.clipboard.writeText(CSV_TEMPLATE); setCopied(true); } catch { setCopied(false); }
  }

  return (
    <section className="mt-10 rounded-2xl border border-line bg-white p-6" aria-labelledby="import">
      <h2 id="import" className="text-xl font-bold">Import questions</h2>
      <p className="mt-1 max-w-3xl text-sm text-muted">
        Paste CSV or choose a file. Columns: <code className="rounded bg-mist px-1">track_slug, difficulty, topic, question, option_a, option_b, option_c, option_d, correct, explanation</code>.
        Difficulty is easy, medium, or hard. Correct is A, B, C, or D. Up to 500 rows at a time. Track slugs are: ai-ml-engineer, software-development-engineer, data-science, vlsi-engineer, cybersecurity-engineer.
      </p>
      <div className="mt-4 flex flex-wrap items-center gap-3">
        <button className="btn-secondary" onClick={() => void copyTemplate()}>Copy a template row</button>
        {copied && <span className="text-sm text-navy">Copied.</span>}
        <label htmlFor="csv-file" className="btn-secondary cursor-pointer">Choose a CSV file</label>
        <input id="csv-file" type="file" accept=".csv,text/csv" className="sr-only" onChange={onFile} />
      </div>
      <label htmlFor="csv-text" className="sr-only">CSV text</label>
      <textarea id="csv-text" rows={8} className="input mt-4 font-mono text-xs" value={text} onChange={(e) => setText(e.target.value)} placeholder="Paste CSV here" />
      <div className="mt-4"><button className="btn-primary" disabled={busy || text.trim() === ''} onClick={() => void runImport()}>{busy ? 'Importing…' : 'Import as drafts'}</button></div>

      {message && <div className="mt-4"><Notice tone="error">{message}</Notice></div>}
      {outcome && (
        <div className="mt-4 space-y-3 text-sm">
          <Notice tone={outcome.inserted > 0 ? 'success' : 'warn'}>
            {outcome.inserted} added as drafts, {outcome.duplicates} skipped as duplicates, {outcome.errors.length + outcome.parseErrors.length} with problems. Review the drafts below before approving.
          </Notice>
          {(outcome.parseErrors.length > 0 || outcome.errors.length > 0) && (
            <ul className="max-h-48 list-disc space-y-1 overflow-y-auto pl-5 text-muted">
              {outcome.parseErrors.map((e, i) => <li key={`p${i}`}>{e.line ? `Line ${e.line}: ` : ''}{e.error}</li>)}
              {outcome.errors.map((e, i) => <li key={`s${i}`}>Row {e.row} of the rows that were sent: {e.error}</li>)}
            </ul>
          )}
        </div>
      )}
    </section>
  );
}

function ReviewPanel({ tracks, onChanged }: { tracks: Track[]; onChanged: () => Promise<void> }) {
  const [slug, setSlug] = useState('');
  const [status, setStatus] = useState<'draft' | 'approved' | 'retired'>('draft');
  const [rows, setRows] = useState<BankRow[] | null>(null);
  const [more, setMore] = useState(false);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [msg, setMsg] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  const fetchPage = useCallback(async (offset: number) => {
    if (!supabase) return [] as BankRow[];
    const { data, error } = await supabase.rpc('admin_bank_list', { p_track_slug: slug || null, p_status: status, p_limit: PAGE, p_offset: offset });
    if (error) { setMsg({ tone: 'error', text: 'Couldn’t load questions.' }); return [] as BankRow[]; }
    return (data ?? []) as BankRow[];
  }, [slug, status]);

  const reload = useCallback(async () => {
    setSelected(new Set());
    const first = await fetchPage(0);
    setRows(first); setMore(first.length === PAGE);
  }, [fetchPage]);
  useEffect(() => { setRows(null); void reload(); }, [reload]);

  async function loadMore() {
    const next = await fetchPage(rows?.length ?? 0);
    setRows((r) => [...(r ?? []), ...next]); setMore(next.length === PAGE);
  }

  async function setStatusFor(ids: string[], to: 'approved' | 'retired') {
    if (!supabase || ids.length === 0) return;
    if (to === 'approved' && !window.confirm(`Approve ${ids.length} question${ids.length === 1 ? '' : 's'}? Students will start seeing them. A wrong answer key harms students, so approve only what you’ve checked.`)) return;
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('admin_bank_set_status', { p_ids: ids, p_status: to });
    setBusy(false);
    if (error) return setMsg({ tone: 'error', text: 'The change wasn’t saved.' });
    setMsg({ tone: 'success', text: `${ids.length} question${ids.length === 1 ? '' : 's'} ${to === 'approved' ? 'approved' : 'retired'}.` });
    await reload(); await onChanged();
  }

  async function deleteDrafts(ids: string[]) {
    if (!supabase || ids.length === 0) return;
    if (!window.confirm(`Delete ${ids.length} draft${ids.length === 1 ? '' : 's'}? This can’t be undone.`)) return;
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('admin_bank_delete_drafts', { p_ids: ids });
    setBusy(false);
    if (error) return setMsg({ tone: 'error', text: 'The drafts weren’t deleted.' });
    setMsg({ tone: 'success', text: 'Drafts deleted.' });
    await reload(); await onChanged();
  }

  const toggle = (id: string) => setSelected((s) => { const n = new Set(s); if (n.has(id)) n.delete(id); else n.add(id); return n; });
  const ids = Array.from(selected);

  return (
    <section className="mt-10" aria-labelledby="review">
      <h2 id="review" className="text-xl font-bold">Review questions</h2>
      <div className="mt-3 max-w-3xl"><Notice tone="warn">Check every answer key before approving. AI-drafted questions in particular can contain mistakes.</Notice></div>

      <div className="mt-4 flex flex-wrap items-end gap-4">
        <div>
          <label htmlFor="f-track" className="mb-1 block text-sm font-medium">Track</label>
          <select id="f-track" className="input" value={slug} onChange={(e) => setSlug(e.target.value)}>
            <option value="">All tracks</option>
            {tracks.map((t) => <option key={t.slug} value={t.slug}>{t.name}</option>)}
          </select>
        </div>
        <div>
          <label htmlFor="f-status" className="mb-1 block text-sm font-medium">Status</label>
          <select id="f-status" className="input" value={status} onChange={(e) => setStatus(e.target.value as typeof status)}>
            <option value="draft">Drafts</option><option value="approved">Approved</option><option value="retired">Retired</option>
          </select>
        </div>
      </div>

      {rows && rows.length > 0 && (
        <div className="mt-4 flex flex-wrap items-center gap-3">
          <button className="btn-secondary" onClick={() => setSelected(selected.size === rows.length ? new Set() : new Set(rows.map((r) => r.id)))}>
            {selected.size === rows.length ? 'Clear selection' : 'Select all shown'}
          </button>
          {status !== 'approved' && <button className="btn-primary" disabled={busy || ids.length === 0} onClick={() => void setStatusFor(ids, 'approved')}>Approve selected ({ids.length})</button>}
          {status === 'approved' && <button className="btn-secondary" disabled={busy || ids.length === 0} onClick={() => void setStatusFor(ids, 'retired')}>Retire selected ({ids.length})</button>}
          {status === 'draft' && <button className="btn-secondary" disabled={busy || ids.length === 0} onClick={() => void deleteDrafts(ids)}>Delete selected drafts</button>}
        </div>
      )}
      {msg && <div className="mt-4 max-w-3xl"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
      {!rows && <p className="mt-4 text-sm text-muted" role="status">Loading…</p>}
      {rows && rows.length === 0 && <p className="mt-4 text-sm text-muted">No {status} questions{slug ? ' for this track' : ''}.</p>}

      <ul className="mt-4 grid max-w-4xl gap-3">
        {rows?.map((r) => (
          <li key={r.id} className="rounded-2xl border border-line bg-white p-5">
            <div className="flex items-start gap-3">
              <input type="checkbox" className="mt-1.5" checked={selected.has(r.id)} onChange={() => toggle(r.id)} aria-label={`Select: ${r.prompt.slice(0, 60)}`} />
              <div className="min-w-0 flex-1">
                <p className="text-xs text-muted">
                  {r.track_name} · {r.difficulty} · {r.topic} · source: {r.source}
                  {r.times_served > 0 ? ` · served ${r.times_served}, correct ${Math.round((100 * r.times_correct) / r.times_served)}%` : ''}
                </p>
                <p className="mt-1 font-medium">{r.prompt}</p>
                <ol className="mt-2 space-y-1 text-sm">
                  {r.options.map((o, i) => (
                    <li key={i} className={i === r.correct_option ? 'font-semibold text-navy' : 'text-ink'}>
                      {'ABCD'[i]}. {o}{i === r.correct_option ? '  (correct)' : ''}
                    </li>
                  ))}
                </ol>
                <div className="mt-3 flex flex-wrap gap-2">
                  {r.status !== 'approved' && <button className="btn-secondary" disabled={busy} onClick={() => void setStatusFor([r.id], 'approved')}>Approve</button>}
                  {r.status === 'approved' && <button className="btn-secondary" disabled={busy} onClick={() => void setStatusFor([r.id], 'retired')}>Retire</button>}
                  {r.status === 'draft' && <button className="btn-quiet" disabled={busy} onClick={() => void deleteDrafts([r.id])}>Delete</button>}
                </div>
              </div>
            </div>
          </li>
        ))}
      </ul>
      {more && <button className="btn-secondary mt-4" onClick={() => void loadMore()}>Load more</button>}
    </section>
  );
}
