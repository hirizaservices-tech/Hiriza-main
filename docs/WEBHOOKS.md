# Team-chat notifications (Slack, Microsoft Teams, webhooks)

Owners and company admins connect destinations in **Settings → Integrations**.
Each destination picks the events it receives. Up to 10 per organization.

## What is sent

| Event | When |
|---|---|
| `application_received` | someone applies to one of your vacancies |
| `interview_response` | a candidate accepts, declines or asks for another time (with how many times they suggested) |
| `job_submitted`, `job_approved`, `job_rejected` | moderation steps of a vacancy |
| `job_expiring`, `job_expired`, `job_closed` | lifecycle of a vacancy |
| `verification_decided` | Hiriza verified the business, or needs more information |
| `test` | the "Send test" button |

Messages contain the vacancy title, what happened and a link into Hiriza. **They
never contain a candidate's name, email, phone, resume or answers**: chat channels
are often wider than the hiring team. The link needs a Hiriza sign-in, and the
usual permissions apply.

## Connecting

- **Slack:** add the *Incoming Webhooks* app to a channel and copy the URL. It must
  look like `https://hooks.slack.com/services/…`.
- **Microsoft Teams:** in the channel, choose *Workflows* → *Post to a channel when a
  webhook request is received*, and copy the URL it gives you (on
  `*.logic.azure.com`). Older connector URLs on `*.webhook.office.com` are accepted
  too, but Microsoft is retiring those connectors.
- **Webhook (other apps):** any `https://` address with a domain name on the standard
  port. Hiriza shows a signing secret **once**; use "New secret" to replace it.
- **WhatsApp:** WhatsApp has no free incoming-webhook option. Point a generic
  webhook at a provider (for example Twilio, Zapier or Make) and let it send the
  WhatsApp message with your approved business template.

## Generic webhook format

`POST` with `Content-Type: application/json`:

```json
{ "id": 123, "event": "job_closed", "occurred_at": "2026-12-01T10:00:00Z",
  "organization": "Kiran Bakes", "title": "Vacancy update: Baker",
  "text": "\"Baker\" was closed.", "url": "https://app.yourdomain.com/company/jobs/…" }
```

Headers: `X-Hiriza-Event`, `X-Hiriza-Delivery` (unique per delivery, use it to ignore
repeats), `X-Hiriza-Timestamp` (Unix seconds) and
`X-Hiriza-Signature: sha256=<hex HMAC-SHA256 of "<timestamp>.<raw body>">`.

Verify it like this (Node):

```js
import crypto from 'node:crypto';
function verify(req, rawBody, secret) {
  const ts = req.headers['x-hiriza-timestamp'];
  if (!ts || Math.abs(Date.now() / 1000 - Number(ts)) > 300) return false; // older than 5 minutes
  const expected = 'sha256=' + crypto.createHmac('sha256', secret).update(`${ts}.${rawBody}`).digest('hex');
  const got = req.headers['x-hiriza-signature'] ?? '';
  return got.length === expected.length && crypto.timingSafeEqual(Buffer.from(got), Buffer.from(expected));
}
```

Answer with any `2xx` within 10 seconds. Hiriza does not follow redirects.

## Delivery and failures

The same as email: queued in the same transaction as the event, sent every minute
by the `send-webhooks` Edge Function, retried after 1 min, 5 min, 30 min, 2 h and
6 h when the destination is temporarily down (network, 408, 429, 5xx), and given up
after 6 tries or at once for other errors (for example Slack's 404 for a deleted
hook). After **10 failed deliveries in a row** the destination is paused and shows
the last error in Settings; "Turn on" resumes it.

The `send-webhooks` worker is scheduled by **Admin › Settings › Background jobs ›
Turn on background jobs** (migration `0033`), which calls it every minute only when a
delivery is waiting. Deliveries not made within 2 days are moved to `dead` rather than
sent late. Deploy it with `npx supabase functions deploy send-webhooks`.

## Security notes

- URLs are stored where no browser can read them; Settings shows only the host and
  the last four characters. They are not written to the audit log.
- URLs are checked when saved and again just before sending: https only, port 443,
  Slack and Teams only on their own hosts, and generic hooks only on public domain
  names (no IP addresses, `localhost`, internal names or Supabase hosts). The
  check is by name: a public domain that resolves to a private address is not
  detected, so do not point generic webhooks at hosts you do not control.
