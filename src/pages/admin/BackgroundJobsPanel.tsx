import { useCallback, useEffect, useState } from 'react';
import { Notice } from '../../components/ui';
import { supabase, supabaseProjectUrl } from '../../lib/supabase';

/** Shape returned by admin_background_jobs_status() (migration 0033). */
export interface BackgroundJobsStatus {
  supported: { cron: boolean; net: boolean; vault: boolean };
  configured: boolean;
  enabled: boolean;
  supabase_url: string | null;
  app_origin: string | null;
  configured_at: string | null;
  jobs: { name: string; schedule: string; active: boolean; last_status: string | null; last_run: string | null; last_message: string | null }[];
  email: Record<string, number>;
  webhooks: Record<string, number>;
  oldest_pending_email: string | null;
}

const JOB_LABEL: Record<string, string> = {
  'hiriza-send-email': 'Send queued emails (every minute)',
  'hiriza-send-webhooks': 'Deliver webhooks (every minute)',
  'hiriza-job-lifecycle': 'Expire and close job posts (hourly)',
};

const when = (iso: string | null) => (iso ? new Date(iso).toLocaleString() : 'never');
const counts = (c: Record<string, number>) =>
  ['pending', 'sending', 'sent', 'dead'].map((k) => `${k} ${c[k] ?? 0}`).join(' · ');

export function BackgroundJobsPanel() {
  const [status, setStatus] = useState<BackgroundJobsStatus | null>(null);
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);

  const load = useCallback(async () => {
    if (!supabase) return;
    setLoading(true);
    const { data, error } = await supabase.rpc('admin_background_jobs_status');
    setLoading(false);
    if (error) { setMessage({ tone: 'error', text: 'Couldn’t load the background job status.' }); return; }
    setStatus(data as BackgroundJobsStatus);
  }, []);
  useEffect(() => { void load(); }, [load]);

  async function turnOn(rotate: boolean) {
    if (!supabase || !supabaseProjectUrl || busy) return;
    setBusy(true);
    setMessage(null);
    const { data, error } = await supabase.rpc('admin_configure_background_jobs', {
      p_supabase_url: supabaseProjectUrl,
      p_app_origin: window.location.origin,
      p_rotate_token: rotate,
    });
    setBusy(false);
    if (error) { setMessage({ tone: 'error', text: `Not turned on: ${error.message}` }); return; }
    setStatus(data as BackgroundJobsStatus);
    setMessage({ tone: 'success', text: rotate ? 'Worker token replaced and jobs scheduled.' : 'Background jobs are on.' });
  }

  async function turnOff() {
    if (!supabase || busy) return;
    setBusy(true);
    setMessage(null);
    const { data, error } = await supabase.rpc('admin_disable_background_jobs');
    setBusy(false);
    if (error) { setMessage({ tone: 'error', text: 'The background jobs weren’t turned off.' }); return; }
    setStatus(data as BackgroundJobsStatus);
    setMessage({ tone: 'success', text: 'Email and webhook sending is off. The hourly job-post sweep keeps running.' });
  }

  const missing = status ? (['cron', 'net', 'vault'] as const).filter((k) => !status.supported[k]) : [];
  const originChanged = status?.app_origin && status.app_origin !== window.location.origin;

  return (
    <section aria-labelledby="bg-jobs" className="mt-8 max-w-2xl rounded-2xl border border-line bg-white p-6">
      <h2 id="bg-jobs" className="text-xl font-bold">Background jobs</h2>
      <p className="mt-2 text-sm text-muted">
        Sends queued emails and webhooks every minute and closes expired job posts every hour. Turning this on records
        this site’s address ({window.location.origin}) so the server functions accept calls from it and put it in email links.
      </p>
      {loading && !status && <p className="mt-4 text-sm text-muted" role="status">Loading…</p>}
      {status && (
        <div className="mt-4 space-y-3 text-sm">
          {missing.length > 0 && (
            <Notice tone="warn">
              Missing database extensions: {missing.join(', ')}. Enable pg_cron and pg_net under Database → Extensions in the
              Supabase dashboard, then turn the jobs on again.
            </Notice>
          )}
          {originChanged && (
            <Notice tone="warn">Recorded site address is {status.app_origin}. Turn the jobs on again from the live site to update it.</Notice>
          )}
          <p><span className="font-semibold">State:</span> {status.enabled ? 'On' : status.configured ? 'Off' : 'Not set up'}{status.configured_at ? ` (changed ${when(status.configured_at)})` : ''}</p>
          {status.jobs.length > 0 && (
            <ul className="space-y-1">
              {status.jobs.map((j) => (
                <li key={j.name}>
                  <span className="font-medium">{JOB_LABEL[j.name] ?? j.name}</span>: last run {when(j.last_run)}
                  {j.last_status ? ` (${j.last_status})` : ''}
                  {j.last_status === 'failed' && j.last_message ? ` — ${j.last_message}` : ''}
                </li>
              ))}
            </ul>
          )}
          <p><span className="font-semibold">Emails:</span> {counts(status.email)}{status.oldest_pending_email ? ` · oldest waiting since ${when(status.oldest_pending_email)}` : ''}</p>
          <p><span className="font-semibold">Webhooks:</span> {counts(status.webhooks)}</p>
          <p className="text-muted">Emails stay queued until the RESEND_API_KEY and EMAIL_FROM secrets are set on the send-email function. Emails not sent within 7 days are dropped as out of date.</p>
        </div>
      )}
      <div className="mt-5 flex flex-wrap gap-3">
        <button type="button" className="btn-primary" disabled={busy || !supabaseProjectUrl} onClick={() => void turnOn(false)}>
          {status?.enabled ? 'Update site address' : 'Turn on background jobs'}
        </button>
        {status?.configured && (
          <button type="button" className="btn-secondary" disabled={busy} onClick={() => void turnOn(true)}>Replace worker token</button>
        )}
        {status?.enabled && (
          <button type="button" className="btn-secondary" disabled={busy} onClick={() => void turnOff()}>Turn off sending</button>
        )}
        <button type="button" className="btn-secondary" disabled={busy || loading} onClick={() => void load()}>Refresh</button>
      </div>
      {message && <div className="mt-4"><Notice tone={message.tone}>{message.text}</Notice></div>}
    </section>
  );
}
