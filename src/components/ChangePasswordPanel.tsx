import { useState, type FormEvent } from 'react';
import { supabase } from '../lib/supabase';
import { passwordSchema } from '../lib/validation';
import { Field, Notice } from './ui';

/** Lets any signed-in user replace the password an administrator gave them. */
export function ChangePasswordPanel() {
  const [pw, setPw] = useState('');
  const [confirm, setConfirm] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMsg(null);
    const parsed = passwordSchema.safeParse(pw);
    if (!parsed.success) return setError(parsed.error.issues[0].message);
    if (pw !== confirm) return setError('The two passwords don’t match.');
    setError(null);
    setBusy(true);
    const { error: err } = await supabase.auth.updateUser({ password: pw });
    setBusy(false);
    if (err) return setMsg({ tone: 'error', text: 'The password wasn’t changed. Log in again and retry.' });
    setPw(''); setConfirm('');
    setMsg({ tone: 'success', text: 'Password changed.' });
  }

  return (
    <section aria-labelledby="change-pw" className="rounded-2xl border border-line bg-white p-6">
      <h2 id="change-pw" className="text-xl font-bold">Change your password</h2>
      <p className="mt-1 text-sm text-muted">If an administrator gave you a temporary password, change it now.</p>
      <form onSubmit={submit} className="mt-5 grid max-w-sm gap-4" noValidate>
        <Field label="New password" htmlFor="new-pw" error={error ?? undefined} hint="At least 8 characters, with a letter and a number.">
          <input id="new-pw" type="password" autoComplete="new-password" className="input" value={pw} onChange={(e) => setPw(e.target.value)} />
        </Field>
        <Field label="Confirm new password" htmlFor="confirm-pw">
          <input id="confirm-pw" type="password" autoComplete="new-password" className="input" value={confirm} onChange={(e) => setConfirm(e.target.value)} />
        </Field>
        <div><button className="btn-primary" disabled={busy}>{busy ? 'Saving…' : 'Change password'}</button></div>
      </form>
      {msg && <div className="mt-4"><Notice tone={msg.tone}>{msg.text}</Notice></div>}
    </section>
  );
}
