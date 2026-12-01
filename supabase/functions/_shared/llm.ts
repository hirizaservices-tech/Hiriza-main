// Pure TypeScript, no imports. Thin, replaceable wrappers around the AI providers.
// Used only inside Edge Functions. API keys are passed in; they never come from the browser.

export type Provider = 'anthropic' | 'gemini';

export interface LlmConfig {
  anthropicModel: string;
  geminiModel: string;
  timeoutMs: number;
}

export async function callLlm(provider: Provider, apiKey: string, system: string, user: string, cfg: LlmConfig, maxTokens = 1000): Promise<string> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), cfg.timeoutMs);
  try {
    if (provider === 'anthropic') {
      const res = await fetch('https://api.anthropic.com/v1/messages', {
        method: 'POST',
        signal: controller.signal,
        headers: { 'x-api-key': apiKey, 'anthropic-version': '2023-06-01', 'content-type': 'application/json' },
        body: JSON.stringify({ model: cfg.anthropicModel, max_tokens: maxTokens, temperature: 0.4, system, messages: [{ role: 'user', content: user }] }),
      });
      if (!res.ok) throw new Error(`provider status ${res.status}`);
      const data = await res.json();
      const text = (data.content ?? []).filter((b: { type: string }) => b.type === 'text').map((b: { text: string }) => b.text).join('');
      if (!text) throw new Error('empty provider reply');
      return text;
    }
    const res = await fetch(`https://generativelanguage.googleapis.com/v1beta/models/${encodeURIComponent(cfg.geminiModel)}:generateContent`, {
      method: 'POST',
      signal: controller.signal,
      headers: { 'x-goog-api-key': apiKey, 'content-type': 'application/json' },
      body: JSON.stringify({
        systemInstruction: { parts: [{ text: system }] },
        contents: [{ role: 'user', parts: [{ text: user }] }],
        generationConfig: { temperature: 0.4, maxOutputTokens: Math.max(maxTokens, 2048), responseMimeType: 'application/json' },
      }),
    });
    if (!res.ok) throw new Error(`provider status ${res.status}`);
    const data = await res.json();
    const parts = data.candidates?.[0]?.content?.parts ?? [];
    const text = parts.map((p: { text?: string }) => p.text ?? '').join('');
    if (!text) throw new Error('empty provider reply');
    return text;
  } finally {
    clearTimeout(timer);
  }
}

export type ProviderChoice = { provider: Provider; key: string } | { provider: 'demo'; key: null };

/**
 * The one rule for which AI provider is used: Anthropic if a key exists, otherwise Gemini, otherwise a labelled demo.
 * Keys come from the encrypted store the administrator pastes them into, with environment secrets as a fallback.
 */
export async function resolveProvider(
  rpc: (name: string, args: Record<string, unknown>) => PromiseLike<{ data: unknown }>,
  env: (name: string) => string | undefined,
): Promise<ProviderChoice> {
  const keyFor = async (provider: Provider, envName: string): Promise<string | null> => {
    const { data } = await rpc('get_api_key', { p_provider: provider });
    return (typeof data === 'string' && data) || env(envName) || null;
  };
  const anthropic = await keyFor('anthropic', 'ANTHROPIC_API_KEY');
  if (anthropic) return { provider: 'anthropic', key: anthropic };
  const gemini = await keyFor('gemini', 'GEMINI_API_KEY');
  if (gemini) return { provider: 'gemini', key: gemini };
  return { provider: 'demo', key: null };
}
