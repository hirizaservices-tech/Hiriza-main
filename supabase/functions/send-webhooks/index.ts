// Edge Function: send-webhooks
//
// Drains public.webhook_deliveries (migration 0027) to Slack, Microsoft Teams and
// signed generic webhooks. Run it every minute with Supabase Cron, exactly like
// send-email.
//
// SECURITY
//  * Not callable by users: the caller must send "Authorization: Bearer
//    <WORKER_SECRET>" (falls back to EMAIL_WORKER_SECRET so one cron secret can
//    run both workers). The gateway JWT check is off in config.toml.
//  * Destination URLs are re-checked against the same rules as the database,
//    and redirects are never followed, so a destination cannot point the
//    request at an internal address.
//  * Generic webhooks carry X-Hiriza-Signature (HMAC-SHA256 of
//    "<timestamp>.<body>") and X-Hiriza-Timestamp.
//
// FAILURE HANDLING: identical to send-email. Temporary failures (network, 408,
// 429, 5xx) are retried with backoff; anything else is dead at once. A
// destination with 10 dead deliveries in a row is paused by the database.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { appBaseUrl, bearerToken, workerAuthorized } from '../_shared/access.ts';
import { signWebhook, webhookBody, webhookRetryable, webhookUrlProblem, type WebhookJob } from '../_shared/webhook.ts';

const BATCH = 25;
const TIMEOUT_MS = 10_000;

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json(405, { error: 'Use POST.' });

  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !serviceKey) return json(500, { error: 'The function is not configured.' });

  // A worker call must carry the worker token: the configured secret, or the token
  // kept in Supabase Vault and used by the scheduled jobs (migration 0033).
  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  const authorized = await workerAuthorized(bearerToken(req.headers.get('Authorization')), Deno.env.get('WORKER_SECRET') ?? Deno.env.get('EMAIL_WORKER_SECRET'), async (token) => {
    const { data, error } = await db.rpc('worker_token_valid', { p_token: token });
    return !error && data === true;
  });
  if (!authorized) return json(401, { error: 'Not authorized.' });

  const baseUrl = await appBaseUrl(Deno.env.get('APP_BASE_URL'), db);
  if (!baseUrl) return json(503, { error: 'Webhook delivery is not configured.', sent: 0 });

  const { data, error } = await db.rpc('webhook_claim_batch', { p_limit: BATCH });
  if (error) return json(500, { error: 'Could not read the delivery queue.', detail: error.message });

  const rows = (data ?? []) as WebhookJob[];
  let sent = 0;
  let retried = 0;
  let dead = 0;
  let unrecorded = 0;

  for (const row of rows) {
    let ok = false;
    let status: number | null = null;
    let detail = '';
    const problem = webhookUrlProblem(row.channel, row.url);
    if (problem) {
      detail = `Destination refused before sending: ${problem}`;
    } else {
      const body = JSON.stringify(webhookBody(row, baseUrl));
      const headers: Record<string, string> = { 'Content-Type': 'application/json', 'User-Agent': 'Hiriza-Webhooks/1' };
      if (row.channel === 'generic' && row.secret) {
        const ts = Math.floor(Date.now() / 1000).toString();
        headers['X-Hiriza-Event'] = row.event;
        headers['X-Hiriza-Delivery'] = String(row.id);
        headers['X-Hiriza-Timestamp'] = ts;
        headers['X-Hiriza-Signature'] = await signWebhook(row.secret, ts, body);
      }
      const ctrl = new AbortController();
      const timer = setTimeout(() => ctrl.abort(), TIMEOUT_MS);
      try {
        const res = await fetch(row.url, { method: 'POST', headers, body, signal: ctrl.signal, redirect: 'manual' });
        status = res.status;
        ok = res.status >= 200 && res.status < 300;
        if (!ok) detail = `HTTP ${res.status}: ${(await res.text().catch(() => '')).slice(0, 300)}`;
      } catch (e) {
        status = null;
        detail = `Network error: ${(e as Error).message}`.slice(0, 300);
      } finally {
        clearTimeout(timer);
      }
    }

    if (ok) {
      const { error: markError } = await db.rpc('webhook_mark_sent', { p_id: row.id });
      if (markError) unrecorded++;
      else sent++;
    } else {
      const { data: outcome, error: markError } = await db.rpc('webhook_mark_failed', {
        p_id: row.id,
        p_error: detail || 'Unknown response',
        p_retryable: problem ? false : webhookRetryable(status),
      });
      if (markError) unrecorded++;
      else if (outcome === 'dead') dead++;
      else retried++;
    }
  }

  return json(unrecorded > 0 ? 500 : 200, { claimed: rows.length, sent, retried, dead, unrecorded });
});
