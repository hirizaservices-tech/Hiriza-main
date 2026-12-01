import { describe, expect, it } from 'vitest';
import { actionUrl, cleanSubject, escapeHtml, isRetryable, renderEmail } from '../../supabase/functions/_shared/email';

const row = {
  id: 7,
  to_email: 'a@b.co',
  template: 'notification',
  subject: 'Vacancy approved:\r\nBcc: x@evil.test',
  body_text: 'Line one <b>bold</b>\n\nSecond "para"',
  action_path: '/company/jobs/1',
  action_label: 'View the vacancy',
  attempts: 1,
};

describe('actionUrl', () => {
  it('joins a relative path to the base URL', () => {
    expect(actionUrl('https://app.hiriza.test/', '/company')).toBe('https://app.hiriza.test/company');
  });
  it('refuses anything that could point elsewhere', () => {
    expect(actionUrl('https://app.hiriza.test', '//evil.test/x')).toBeNull();
    expect(actionUrl('https://app.hiriza.test', 'https://evil.test')).toBeNull();
    expect(actionUrl('https://app.hiriza.test/sub', '/x')).toBeNull();
    expect(actionUrl('https://app.hiriza.test', null)).toBeNull();
  });
});

describe('renderEmail', () => {
  it('strips line breaks from the subject', () => {
    expect(cleanSubject(row.subject)).toBe('Vacancy approved: Bcc: x@evil.test');
    expect(renderEmail(row, 'https://app.hiriza.test').subject).not.toMatch(/[\r\n]/);
  });
  it('escapes the body in HTML and keeps it plain in text', () => {
    const e = renderEmail(row, 'https://app.hiriza.test');
    expect(e.html).toContain('Line one &lt;b&gt;bold&lt;/b&gt;');
    expect(e.html).toContain('Second &quot;para&quot;');
    expect(e.html).not.toContain('<b>bold</b>');
    expect(e.text).toContain('Line one <b>bold</b>');
    expect(e.text).toContain('View the vacancy: https://app.hiriza.test/company/jobs/1');
  });
  it('omits the button when there is no safe link', () => {
    const e = renderEmail({ ...row, action_path: null }, 'https://app.hiriza.test');
    expect(e.html).not.toContain('<a href');
  });
  it('escapes HTML special characters', () => {
    expect(escapeHtml(`<a href="x">'&'</a>`)).toBe('&lt;a href=&quot;x&quot;&gt;&#39;&amp;&#39;&lt;/a&gt;');
  });
});

describe('isRetryable', () => {
  it('retries temporary failures only', () => {
    expect(isRetryable(null)).toBe(true);
    expect(isRetryable(429)).toBe(true);
    expect(isRetryable(503)).toBe(true);
    expect(isRetryable(408)).toBe(true);
    expect(isRetryable(422)).toBe(false);
    expect(isRetryable(403)).toBe(false);
  });
});
