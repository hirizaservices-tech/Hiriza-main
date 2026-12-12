// Pure helpers for the send-webhooks worker (migration 0027). No Deno or network
// APIs except WebCrypto, which Deno and Node both provide, so this is unit-tested
// under Node (src/lib/webhookFormat.test.ts).
import { actionUrl } from './email.ts';

export type WebhookChannel = 'slack' | 'teams' | 'generic';

export interface WebhookPayload {
  event: string;
  occurred_at: string;
  organization: string | null;
  title: string;
  text: string;
  link: string | null;
}

export interface WebhookJob {
  id: number;
  channel: WebhookChannel;
  url: string;
  secret: string | null;
  event: string;
  payload: WebhookPayload;
  attempts: number;
}

/**
 * The same rules as webhook_url_problem() in SQL, checked again right before
 * sending (defence in depth). Returns null when the URL may be called.
 */
export function webhookUrlProblem(channel: WebhookChannel, raw: string): string | null {
  let u: URL;
  try {
    u = new URL(raw);
  } catch {
    return 'not a URL';
  }
  if (u.protocol !== 'https:') return 'not https';
  if (u.port && u.port !== '443') return 'non-standard port';
  if (u.username || u.password) return 'credentials in URL';
  const host = u.hostname.toLowerCase();
  if (channel === 'slack') {
    return host === 'hooks.slack.com' && /^\/services\/[A-Za-z0-9/_-]+$/.test(u.pathname) ? null : 'not a Slack incoming webhook';
  }
  if (channel === 'teams') {
    return /(^|\.)webhook\.office\.com$/.test(host) || /\.logic\.azure\.com$/.test(host) ? null : 'not a Teams webhook';
  }
  if (channel === 'generic') {
    if (/^[0-9.]+$/.test(host) || host.startsWith('[') || !host.includes('.')) return 'IP address or bare host';
    if (/(^|\.)(localhost|local|internal|localdomain|lan|home|corp|intranet)$/.test(host)) return 'internal host name';
    if (/(^|\.)(supabase\.co|supabase\.in)$/.test(host)) return 'Supabase host';
    return null;
  }
  return 'unknown channel';
}

/** Slack's mrkdwn needs only these three characters escaped. */
export function escapeSlack(s: string): string {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

/** The request body for a destination. */
export function webhookBody(job: WebhookJob, appBaseUrl: string): Record<string, unknown> {
  const p = job.payload;
  const link = actionUrl(appBaseUrl, p.link);
  if (job.channel === 'slack') {
    const lines = [`*${escapeSlack(p.title)}*`, escapeSlack(p.text)];
    if (link) lines.push(`<${link}|Open in Hiriza>`);
    return { text: lines.join('\n') };
  }
  if (job.channel === 'teams') {
    // An Adaptive Card message: the format the Teams "Post to a channel when a
    // webhook request is received" workflow expects.
    const card: Record<string, unknown> = {
      $schema: 'http://adaptivecards.io/schemas/adaptive-card.json',
      type: 'AdaptiveCard',
      version: '1.4',
      body: [
        { type: 'TextBlock', text: p.title, weight: 'Bolder', size: 'Medium', wrap: true },
        { type: 'TextBlock', text: p.text, wrap: true },
      ],
    };
    if (link) card.actions = [{ type: 'Action.OpenUrl', title: 'Open in Hiriza', url: link }];
    return {
      type: 'message',
      attachments: [{ contentType: 'application/vnd.microsoft.card.adaptive', contentUrl: null, content: card }],
    };
  }
  return {
    id: job.id,
    event: p.event,
    occurred_at: p.occurred_at,
    organization: p.organization,
    title: p.title,
    text: p.text,
    url: link,
  };
}

function toHex(buf: ArrayBuffer): string {
  return Array.from(new Uint8Array(buf), (b) => b.toString(16).padStart(2, '0')).join('');
}

/**
 * Signature for generic webhooks: hex HMAC-SHA256 of "<timestamp>.<body>" with the
 * destination's secret. Receivers recompute it, compare in constant time, and
 * reject timestamps more than 5 minutes old (replay protection).
 */
export async function signWebhook(secret: string, timestamp: string, body: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey('raw', enc.encode(secret), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const sig = await crypto.subtle.sign('HMAC', key, enc.encode(`${timestamp}.${body}`));
  return `sha256=${toHex(sig)}`;
}

/** Whether a delivery failure is worth retrying (the same policy as email). */
export function webhookRetryable(status: number | null): boolean {
  if (status === null) return true;
  if (status === 408 || status === 429 || status >= 500) return true;
  return false; // includes 3xx: redirects are not followed, so a moved hook needs a new URL
}
