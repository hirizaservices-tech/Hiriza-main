// Pure helpers for the send-email worker. No Deno or network APIs here, so the
// same code is unit-tested under Node.

export interface OutboxRow {
  id: number;
  to_email: string;
  template: string;
  subject: string;
  body_text: string;
  action_path: string | null;
  action_label: string | null;
  attempts: number;
}

export interface RenderedEmail {
  subject: string;
  text: string;
  html: string;
}

export function escapeHtml(s: string): string {
  return s
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

/**
 * Joins the app's base URL and a path from the outbox. Only paths that start
 * with a single "/" are accepted, so a row can never turn into a link to
 * another site ("//evil.example" or "https://..." are refused).
 */
export function actionUrl(baseUrl: string, path: string | null): string | null {
  if (!path || !path.startsWith('/') || path.startsWith('//')) return null;
  const base = baseUrl.replace(/\/+$/, '');
  if (!/^https?:\/\/[^/]+$/i.test(base)) return null;
  return base + path;
}

/** Subject lines cannot carry line breaks (header injection). */
export function cleanSubject(s: string): string {
  return s.replace(/[\r\n]+/g, ' ').trim().slice(0, 200);
}

export function renderEmail(row: OutboxRow, baseUrl: string): RenderedEmail {
  const subject = cleanSubject(row.subject);
  const url = actionUrl(baseUrl, row.action_path);
  const label = (row.action_label ?? 'Open Hiriza').slice(0, 60);
  const footer =
    'You are receiving this because of activity on your Hiriza account. ' +
    'Manage email preferences in Settings > Notifications. Security notices are always sent.';

  const text = [row.body_text.trim(), url ? `${label}: ${url}` : null, '—', footer]
    .filter(Boolean)
    .join('\n\n');

  const paragraphs = row.body_text
    .trim()
    .split(/\n{2,}/)
    .map((p) => `<p style="margin:0 0 14px;line-height:1.55">${escapeHtml(p).replace(/\n/g, '<br>')}</p>`)
    .join('');
  const button = url
    ? `<p style="margin:22px 0"><a href="${escapeHtml(url)}" style="background:#4f46e5;color:#fff;text-decoration:none;padding:10px 18px;border-radius:8px;display:inline-block;font-weight:600">${escapeHtml(label)}</a></p>`
    : '';
  const html =
    `<!doctype html><html><body style="margin:0;background:#f6f7fb;font-family:Arial,Helvetica,sans-serif;color:#1f2937">` +
    `<div style="max-width:560px;margin:0 auto;padding:28px 20px">` +
    `<p style="font-size:18px;font-weight:700;margin:0 0 18px">Hiriza</p>` +
    `<div style="background:#fff;border:1px solid #e5e7eb;border-radius:12px;padding:24px">` +
    `<h1 style="font-size:18px;margin:0 0 14px">${escapeHtml(subject)}</h1>${paragraphs}${button}</div>` +
    `<p style="font-size:12px;color:#6b7280;margin:16px 4px 0;line-height:1.5">${escapeHtml(footer)}</p>` +
    `</div></body></html>`;

  return { subject, text, html };
}

/**
 * Whether a provider response is worth retrying. Rate limits, timeouts and
 * server errors are temporary; other 4xx responses (bad address, rejected
 * sender, invalid payload) will fail the same way every time.
 */
export function isRetryable(status: number | null): boolean {
  if (status === null) return true; // network error or timeout
  if (status === 408 || status === 429) return true;
  if (status >= 500) return true;
  return false;
}
