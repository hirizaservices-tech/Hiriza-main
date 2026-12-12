// Edge Function: send-email
//
// Drains public.email_outbox (migration 0021) through Resend. Run it on a
// schedule (every minute) with Supabase Cron.
//
// SECURITY MODEL
//  * Not callable by users. The caller must send
//      Authorization: Bearer <EMAIL_WORKER_SECRET>
//    (an Edge Function secret you choose). The gateway JWT check is off in
//    config.toml because this shared secret replaces it.
//  * The service-role key and RESEND_API_KEY live only in Edge Function
//    secrets. Neither is ever sent to a browser.
//  * The worker only calls email_claim_batch / email_mark_sent /
//    email_mark_failed, which are executable by the service role alone.
//
// FAILURE HANDLING
//  * Each row is claimed (status "sending") before it is sent, with
//    FOR UPDATE SKIP LOCKED, so two overlapping runs never send the same row.
//  * Temporary failures (network, 408, 429, 5xx) go back to "pending" with
//    backoff; permanent ones (other 4xx) go straight to "dead".
//  * If this run crashes after claiming, the rows are reclaimed after 10
//    minutes. The outbox id is passed to Resend as an idempotency key so a
//    reclaimed row that had in fact been accepted is not delivered twice.
//  * Missing configuration is reported as an error and nothing is marked sent.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { appBaseUrl, bearerToken, workerAuthorized } from '../_shared/access.ts';
import { isRetryable, renderEmail, type OutboxRow } from '../_shared/email.ts';

const BATCH = 25;
const TIMEOUT_MS = 10_000;

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

Deno.serve(async (req: Request) => {
  if (req.method !== 'POST') return json(405, { error: 'Use POST.' });

  const url = Deno.env.get('SUPABASE_URL');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  const resendKey = Deno.env.get('RESEND_API_KEY');
  const from = Deno.env.get('EMAIL_FROM'); // e.g. "Hiriza <no-reply@mail.yourdomain.com>", a Resend-verified domain
  if (!url || !serviceKey) return json(500, { error: 'The function is not configured.' });

  // A worker call must carry the worker token: the configured secret, or the token
  // kept in Supabase Vault and used by the scheduled jobs (migration 0033).
  const db = createClient(url, serviceKey, { auth: { persistSession: false } });
  const authorized = await workerAuthorized(bearerToken(req.headers.get('Authorization')), Deno.env.get('EMAIL_WORKER_SECRET'), async (token) => {
    const { data, error } = await db.rpc('worker_token_valid', { p_token: token });
    return !error && data === true;
  });
  if (!authorized) return json(401, { error: 'Not authorized.' });

  const baseUrl = await appBaseUrl(Deno.env.get('APP_BASE_URL'), db);
  if (!resendKey || !from || !baseUrl) {
    // Leave every row pending. Nothing is reported as sent that was not.
    return json(503, { error: 'Email delivery is not configured.', sent: 0 });
  }

  const { data, error } = await db.rpc('email_claim_batch', { p_limit: BATCH });
  if (error) return json(500, { error: 'Could not read the outbox.', detail: error.message });

  const rows = (data ?? []) as OutboxRow[];
  let sent = 0;
  let retried = 0;
  let dead = 0;
  // Rows whose outcome could not be written back. They stay "sending" and are reclaimed
  // after 10 minutes; the idempotency key stops a reclaimed, already-accepted email from
  // being delivered twice. Reported so a broken outbox is visible instead of "all sent".
  let unrecorded = 0;

  for (const row of rows) {
    const email = renderEmail(row, baseUrl);
    let status: number | null = null;
    let detail = '';
    let providerId = '';
    const ctrl = new AbortController();
    const timer = setTimeout(() => ctrl.abort(), TIMEOUT_MS);
    try {
      const res = await fetch('https://api.resend.com/emails', {
        method: 'POST',
        signal: ctrl.signal,
        headers: {
          Authorization: `Bearer ${resendKey}`,
          'Content-Type': 'application/json',
          'Idempotency-Key': `hiriza-outbox-${row.id}`,
        },
        body: JSON.stringify({ from, to: [row.to_email], subject: email.subject, html: email.html, text: email.text }),
      });
      clearTimeout(timer); // the timeout covers the request only, as before, not reading the body
      status = res.status;
      const body = await res.json().catch(() => ({}));
      if (res.ok && typeof body?.id === 'string') providerId = body.id;
      else detail = `HTTP ${res.status}: ${JSON.stringify(body).slice(0, 500)}`;
    } catch (e) {
      status = null;
      detail = `Network error: ${(e as Error).message}`.slice(0, 500);
    } finally {
      // A fetch that throws before responding no longer leaves its timer pending.
      clearTimeout(timer);
    }

    if (providerId) {
      const { error: markError } = await db.rpc('email_mark_sent', { p_id: row.id, p_provider_id: providerId });
      if (markError) unrecorded++;
      else sent++;
    } else {
      const { data: outcome, error: markError } = await db.rpc('email_mark_failed', {
        p_id: row.id,
        p_error: detail || 'Unknown provider response',
        p_retryable: isRetryable(status),
      });
      if (markError) unrecorded++;
      else if (outcome === 'dead') dead++;
      else retried++;
    }
  }

  return json(unrecorded > 0 ? 500 : 200, { claimed: rows.length, sent, retried, dead, unrecorded });
});
