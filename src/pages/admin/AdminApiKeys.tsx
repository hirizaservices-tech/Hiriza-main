import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { API_PROVIDERS, validateApiKeyInput, type ApiProvider } from '../../lib/apiKeys';

interface KeyRow { provider: string; last4: string; updated_at: string }

export default function AdminApiKeys() {
  const [keys, setKeys] = useState<KeyRow[] | null>(null);
  const [loadError, setLoadError] = useState(false);

  const load = useCallback(async () => {
    if (!supabase) return;
    const { data, error } = await supabase.rpc('admin_list_api_keys');
    if (error) { setLoadError(true); return; }
    setLoadError(false);
    setKeys((data ?? []) as KeyRow[]);
  }, []);
  useEffect(() => { void load(); }, [load]);

  return (
    <div>
      <h1 className="text-3xl font-bold">API keys</h1>
      <p className="mt-2 max-w-2xl text-muted">
        Paste a key to let the AI interview be scored by a real AI model. Keys are stored encrypted on the server. After you save one, it can’t be shown again; you can only replace or delete it.
      </p>
      <div className="mt-4 max-w-2xl">
        <Notice tone="warn">Only paste keys here. Don’t share them in chat or email. If a key is ever exposed, delete it here and create a new one with the provider.</Notice>
      </div>
      {loadError && <div className="mt-4 max-w-2xl"><Notice tone="error">Couldn’t load your saved keys. Make sure migration 0004 has been run.</Notice></div>}

      <div className="mt-8 grid max-w-3xl gap-6">
        {API_PROVIDERS.map((p) => (
          <ProviderCard key={p.id} provider={p} saved={keys?.find((k) => k.provider === p.id) ?? null} onChanged={load} />
        ))}
      </div>
      <p className="mt-6 max-w-2xl text-sm text-muted">
        If both keys are saved, Anthropic is used. With no key, AI interviews produce a clearly labelled simulated result that doesn’t count toward eligibility.
      </p>
    </div>
  );
}

function ProviderCard({ provider, saved, onChanged }: { provider: ApiProvider; saved: KeyRow | null; onChanged: () => Promise<void> }) {
  const [value, setValue] = useState('');
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);

  async function save(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMsg(null);
    const problem = validateApiKeyInput(value);
    if (problem) return setMsg({ tone: 'error', text: problem });
    setBusy(true);
    const { error } = await supabase.rpc('admin_save_api_key', { p_provider: provider.id, p_secret: value.trim() });
    setBusy(false);
    if (error) return setMsg({ tone: 'error', text: error.code === '22023' ? 'That doesn’t look like a valid key.' : 'The key wasn’t saved. Check your permissions and try again.' });
    setValue('');
    setMsg({ tone: 'success', text: 'Key saved.' });
    await onChanged();
  }

  async function remove() {
    if (!supabase) return;
    if (!window.confirm(`Delete the saved ${provider.label} key? AI interviews will stop using it.`)) return;
    setBusy(true); setMsg(null);
    const { error } = await supabase.rpc('admin_delete_api_key', { p_provider: provider.id });
    setBusy(false);
    if (error) return setMsg({ tone: 'error', text: 'The key wasn’t deleted. Try again.' });
    setMsg({ tone: 'success', text: 'Key deleted.' });
    await onChanged();
  }

  const inputId = `key-${provider.id}`;
  return (
    <section className="rounded-2xl border border-line bg-white p-6" aria-labelledby={`h-${provider.id}`}>
      <div className="flex flex-wrap items-center justify-between gap-3">
        <h2 id={`h-${provider.id}`} className="text-xl font-bold">{provider.label}</h2>
        <span className={`rounded-full px-3 py-1 text-xs font-semibold ${saved ? 'bg-success-100 text-success' : 'bg-mist text-muted'}`}>
          {saved ? `Saved, ending ${saved.last4}` : 'Not set'}
        </span>
      </div>
      <p className="mt-2 text-sm text-muted">{provider.purpose}</p>
      {saved && <p className="mt-1 text-xs text-muted">Last updated {new Date(saved.updated_at).toLocaleString()}</p>}
      {provider.warning && <div className="mt-4"><Notice tone="warn">{provider.warning}</Notice></div>}

      <form onSubmit={save} className="mt-5 space-y-3" noValidate>
        <label htmlFor={inputId} className="block text-sm font-medium">{saved ? 'Replace the key' : 'API key'}</label>
        <input
          id={inputId} type="password" autoComplete="off" spellCheck={false} className="input font-mono"
          placeholder={provider.placeholder} value={value} onChange={(e) => setValue(e.target.value)}
        />
        <div className="flex flex-wrap gap-3">
          <button className="btn-primary" disabled={busy}>{busy ? 'Working…' : saved ? 'Replace key' : 'Save key'}</button>
          {saved && <button type="button" className="btn-secondary" disabled={busy} onClick={() => void remove()}>Delete key</button>}
        </div>
      </form>
      {msg && <div className="mt-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </section>
  );
}
