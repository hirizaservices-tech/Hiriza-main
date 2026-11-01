export interface ApiProvider {
  id: 'anthropic' | 'gemini';
  label: string;
  purpose: string;
  placeholder: string;
  warning?: string;
}

export const API_PROVIDERS: ApiProvider[] = [
  {
    id: 'anthropic',
    label: 'Anthropic (Claude)',
    purpose: 'Scores AI interviews. Billed per use.',
    placeholder: 'Paste the key here',
  },
  {
    id: 'gemini',
    label: 'Google Gemini',
    purpose: 'Scores AI interviews. Google offers a free tier for its Flash models, with low usage limits that can change.',
    placeholder: 'Paste the key here',
    warning:
      'On Google’s free tier, the text you send may be used to improve Google’s models and may be read by reviewers. Student interview answers would be sent to Google. Tell students first, or use a paid key, before using this with real students.',
  },
];

/** Basic shape check before sending. The database repeats this check; it is the one that counts. */
export function validateApiKeyInput(raw: string): string | null {
  const value = raw.trim();
  if (value.length === 0) return 'Paste a key first.';
  if (/\s/.test(value)) return 'A key has no spaces. Check what you pasted.';
  if (value.length < 20 || value.length > 300) return 'That doesn’t look like an API key.';
  return null;
}
