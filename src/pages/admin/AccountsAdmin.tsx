import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { FunctionsHttpError } from '@supabase/supabase-js';
import { Field, Notice } from '../../components/ui';
import { supabase } from '../../lib/supabase';
import { generatePassword } from '../../lib/password';
import { validateNewAccount, CREATABLE_ROLES } from '../../../supabase/functions/_shared/accountRules.ts';

const ROLE_LABEL: Record<string, string> = { interviewer: 'Interviewer', company: 'Company', startup: 'Startup', admin: 'Administrator' };

interface Created { email: string; password: string; role: string }
interface AccountRow { user_id: string; email: string | null; full_name: string | null; role: string; account_status: string; created_at: string }

export function CreateAccountPanel({ onCreated }: { onCreated: () => void }) {
  const [role, setRole] = useState<string>('company');
  const [fullName, setFullName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState(() => generatePassword());
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<string | null>(null);
  const [created, setCreated] = useState<Created | null>(null);
  const [copied, setCopied] = useState(false);
  const [busy, setBusy] = useState(false);

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMessage(null); setCreated(null); setCopied(false);
    const checked = validateNewAccount({ email, fullName, role, password });
    if (!checked.ok) { setErrors(checked.errors); return; }
    setErrors({});
    setBusy(true);
    const { error } = await supabase.functions.invoke('admin-create-user', { body: checked.value });
    setBusy(false);

    if (error) {
      let text = 'The account wasn’t created. Try again.';
      if (error instanceof FunctionsHttpError) {
        if (error.context.status === 404) {
          text = 'The account-creation service is not deployed. Deploy the admin-create-user Edge Function to this Supabase project, then try again.';
        } else {
          try {
            const j = await error.context.json();
            if (j?.fields) setErrors(j.fields);
            if (j?.error) text = j.error;
          } catch { /* keep default message */ }
        }
      }
      setMessage(text);
      return;
    }
    setCreated({ email: checked.value.email, password: checked.value.password, role: checked.value.role });
    setFullName(''); setEmail(''); setPassword(generatePassword());
    onCreated();
  }

  async function copy() {
    if (!created) return;
    try {
      await navigator.clipboard.writeText(`Hiriza login\nEmail: ${created.email}\nTemporary password: ${created.password}\nAccount type: ${ROLE_LABEL[created.role]}`);
      setCopied(true);
    } catch { setCopied(false); }
  }

  return (
    <section aria-labelledby="create-account" className="rounded-2xl border border-line bg-white p-6">
      <h2 id="create-account" className="text-xl font-bold">Create an interviewer, company, or startup account</h2>
      <p className="mt-1 text-sm text-muted">These accounts can’t sign themselves up. You create the login, then share the email and password with them.</p>

      <form onSubmit={submit} className="mt-5 grid gap-4" noValidate>
        <div className="grid gap-4 sm:grid-cols-2">
          <Field label="Account type" htmlFor="ca-role" error={errors.role}>
            <select id="ca-role" className="input" value={role} onChange={(e) => setRole(e.target.value)}>
              {CREATABLE_ROLES.map((r) => <option key={r} value={r}>{ROLE_LABEL[r]}</option>)}
            </select>
          </Field>
          <Field label={role === 'interviewer' ? 'Full name' : 'Organization name'} htmlFor="ca-name" error={errors.fullName}>
            <input id="ca-name" className="input" value={fullName} onChange={(e) => setFullName(e.target.value)} />
          </Field>
        </div>
        <Field label="Login email" htmlFor="ca-email" error={errors.email} hint="They will log in with this email.">
          <input id="ca-email" type="email" autoComplete="off" className="input" value={email} onChange={(e) => setEmail(e.target.value)} />
        </Field>
        <Field label="Temporary password" htmlFor="ca-pw" error={errors.password} hint="At least 10 characters with a letter and a number. They can change it after logging in.">
          <div className="flex gap-2">
            <input id="ca-pw" autoComplete="off" className="input font-mono" value={password} onChange={(e) => setPassword(e.target.value)} />
            <button type="button" className="btn-secondary shrink-0" onClick={() => setPassword(generatePassword())}>Generate</button>
          </div>
        </Field>
        <div><button className="btn-primary" disabled={busy}>{busy ? 'Creating…' : 'Create account'}</button></div>
      </form>

      {message && <div className="mt-4"><Notice tone="error">{message}</Notice></div>}

      {created && (
        <div className="mt-5 rounded-xl border border-success/40 bg-success-100 p-4 text-sm">
          <p className="font-semibold text-navy">Account created. Share these details with the user now.</p>
          <dl className="mt-3 space-y-1">
            <div className="flex gap-2"><dt className="w-40 text-muted">Account type</dt><dd>{ROLE_LABEL[created.role]}</dd></div>
            <div className="flex gap-2"><dt className="w-40 text-muted">Login email</dt><dd className="font-mono">{created.email}</dd></div>
            <div className="flex gap-2"><dt className="w-40 text-muted">Temporary password</dt><dd className="font-mono">{created.password}</dd></div>
          </dl>
          <p className="mt-3 text-muted">This password is shown only here and can’t be looked up later. Send it through a private channel and ask them to change it after their first login.</p>
          <div className="mt-3 flex items-center gap-3">
            <button className="btn-secondary" onClick={() => void copy()}>Copy details</button>
            {copied && <span className="text-navy">Copied.</span>}
          </div>
        </div>
      )}
    </section>
  );
}

export function AccountsPanel({ refreshKey }: { refreshKey: number }) {
  const [rows, setRows] = useState<AccountRow[] | null>(null);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!supabase) return;
    const { data, error: err } = await supabase.rpc('admin_list_accounts');
    if (err) { setError('Couldn’t load accounts. Make sure migration 0002 has been run.'); return; }
    setError(null);
    setRows((data ?? []) as AccountRow[]);
  }, []);

  useEffect(() => { void load(); }, [load, refreshKey]);

  async function setStatus(row: AccountRow, next: 'active' | 'suspended') {
    if (!supabase) return;
    if (next === 'suspended' && !window.confirm(`Suspend ${row.email}? They won’t be able to use Hiriza until you reactivate them.`)) return;
    const { error: err } = await supabase.rpc('admin_set_account_status', { p_user_id: row.user_id, p_status: next });
    if (err) { setError('The status wasn’t changed. Try again.'); return; }
    void load();
  }

  const visible = (rows ?? []).filter((r) => r.role !== 'admin');

  return (
    <section aria-labelledby="accounts" className="rounded-2xl border border-line bg-white p-6">
      <h2 id="accounts" className="text-xl font-bold">Interviewer, company, and startup accounts</h2>
      {error && <div className="mt-4"><Notice tone="error">{error}</Notice></div>}
      {rows && visible.length === 0 && <p className="mt-3 text-sm text-muted">No accounts yet. Create the first one above.</p>}
      {visible.length > 0 && (
        <div className="mt-4 overflow-x-auto">
          <table className="w-full min-w-[34rem] text-left text-sm">
            <thead className="text-muted">
              <tr><th className="py-2 pr-4 font-medium">Name</th><th className="py-2 pr-4 font-medium">Email</th><th className="py-2 pr-4 font-medium">Type</th><th className="py-2 pr-4 font-medium">Status</th><th className="py-2 font-medium"><span className="sr-only">Action</span></th></tr>
            </thead>
            <tbody className="divide-y divide-line">
              {visible.map((r) => (
                <tr key={r.user_id}>
                  <td className="py-3 pr-4">{r.full_name ?? 'No name'}</td>
                  <td className="py-3 pr-4">{r.email}</td>
                  <td className="py-3 pr-4">{ROLE_LABEL[r.role] ?? r.role}</td>
                  <td className="py-3 pr-4">{r.account_status === 'active' ? 'Active' : r.account_status === 'suspended' ? 'Suspended' : r.account_status}</td>
                  <td className="py-3 text-right">
                    {r.account_status === 'active'
                      ? <button className="btn-quiet" onClick={() => void setStatus(r, 'suspended')}>Suspend</button>
                      : <button className="btn-quiet" onClick={() => void setStatus(r, 'active')}>Reactivate</button>}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}
