import { describe, expect, it } from 'vitest';
import {
  escapeSlack, signWebhook, webhookBody, webhookRetryable, webhookUrlProblem, type WebhookJob,
} from '../../supabase/functions/_shared/webhook';

const job = (channel: WebhookJob['channel'], link: string | null = '/company/jobs/1'): WebhookJob => ({
  id: 9, channel, url: 'https://x', secret: 'whsec_test', event: 'job_closed', attempts: 1,
  payload: { event: 'job_closed', occurred_at: '2026-12-01T10:00:00Z', organization: 'Kiran Bakes',
             title: 'Vacancy update: Baker <Lead>', text: '"Baker" was closed & archived.', link },
});

describe('webhookUrlProblem', () => {
  it('accepts the expected destinations', () => {
    expect(webhookUrlProblem('slack', 'https://hooks.slack.com/services/T0/B0/abc')).toBeNull();
    expect(webhookUrlProblem('teams', 'https://acme.webhook.office.com/webhookb2/x')).toBeNull();
    expect(webhookUrlProblem('teams', 'https://prod-12.westeurope.logic.azure.com:443/workflows/a')).toBeNull();
    expect(webhookUrlProblem('generic', 'https://hooks.example.com/hiriza')).toBeNull();
  });
  it('refuses look-alikes, internal targets and odd ports', () => {
    expect(webhookUrlProblem('slack', 'https://hooks.slack.com.evil.test/services/x')).not.toBeNull();
    expect(webhookUrlProblem('slack', 'http://hooks.slack.com/services/x')).not.toBeNull();
    expect(webhookUrlProblem('teams', 'https://webhook.office.com.evil.test/x')).not.toBeNull();
    expect(webhookUrlProblem('generic', 'https://169.254.169.254/latest')).not.toBeNull();
    expect(webhookUrlProblem('generic', 'https://[::1]/x')).not.toBeNull();
    expect(webhookUrlProblem('generic', 'https://db.internal/x')).not.toBeNull();
    expect(webhookUrlProblem('generic', 'https://example.com:8443/x')).not.toBeNull();
    expect(webhookUrlProblem('generic', 'https://user:pw@example.com/x')).not.toBeNull();
  });
});

describe('webhookBody', () => {
  it('formats Slack text with escaping and a link', () => {
    const b = webhookBody(job('slack'), 'https://app.hiriza.test') as { text: string };
    expect(b.text).toContain('*Vacancy update: Baker &lt;Lead&gt;*');
    expect(b.text).toContain('closed &amp; archived');
    expect(b.text).toContain('<https://app.hiriza.test/company/jobs/1|Open in Hiriza>');
  });
  it('formats Teams as an Adaptive Card', () => {
    const b = webhookBody(job('teams'), 'https://app.hiriza.test') as {
      type: string; attachments: { contentType: string; content: { actions: { url: string }[] } }[];
    };
    expect(b.type).toBe('message');
    expect(b.attachments[0].contentType).toBe('application/vnd.microsoft.card.adaptive');
    expect(b.attachments[0].content.actions[0].url).toBe('https://app.hiriza.test/company/jobs/1');
  });
  it('gives generic receivers plain JSON and drops unsafe links', () => {
    const b = webhookBody(job('generic', '//evil.test'), 'https://app.hiriza.test') as Record<string, unknown>;
    expect(b.event).toBe('job_closed');
    expect(b.url).toBeNull();
  });
  it('escapes only what Slack needs', () => {
    expect(escapeSlack('a<b>&c')).toBe('a&lt;b&gt;&amp;c');
  });
});

describe('signWebhook', () => {
  it('produces a stable HMAC-SHA256 signature', async () => {
    const a = await signWebhook('whsec_test', '1700000000', '{"a":1}');
    const b = await signWebhook('whsec_test', '1700000000', '{"a":1}');
    const c = await signWebhook('whsec_other', '1700000000', '{"a":1}');
    expect(a).toBe(b);
    expect(a).not.toBe(c);
    expect(a).toMatch(/^sha256=[0-9a-f]{64}$/);
  });
});

describe('webhookRetryable', () => {
  it('retries temporary failures only, never redirects', () => {
    expect(webhookRetryable(null)).toBe(true);
    expect(webhookRetryable(429)).toBe(true);
    expect(webhookRetryable(502)).toBe(true);
    expect(webhookRetryable(301)).toBe(false);
    expect(webhookRetryable(404)).toBe(false);
  });
});
