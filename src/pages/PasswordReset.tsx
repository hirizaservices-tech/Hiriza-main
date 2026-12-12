import { useEffect, useState, type FormEvent } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { ROLE_HOME, useAuth } from '../auth/AuthProvider';
import { isBackendConfigured, supabase } from '../lib/supabase';
import { emailSchema, passwordSchema } from '../lib/validation';
import { cooldownRemaining, recoveryLinkProblem, resetRedirectUrl } from '../lib/passwordReset';
import { BackendNotConfigured, Field, Notice } from '../components/ui';
import { SiteHeader } from '../components/SiteHeader';

function Shell({ title, lede, children }: { title: string; lede: string; children: React.ReactNode }) {
  return (
    <div className="min-h-screen bg-mist">
      <SiteHeader minimal />
      <main className="mx-auto w-full max-w-md px-5 py-10 lg:py-14">
        <h1 className="text-3xl font-bold">{title}</h1>
        <p className="mt-2 text-muted">{lede}</p>
        <div className="card card-pad mt-5">{children}</div>
        <p className="mt-6 text-sm text-muted">
          Remembered it?{' '}
          <Link className="font-medium text-brand underline" to="/login">
            Log in
          </Link>
        </p>
      </main>
    </div>
  );
}

/**
 * /forgot-password — asks Supabase to email a reset link. The answer is the same
 * whether or not the address has an account, so the page cannot be used to find
 * out who is registered.
 */
export function ForgotPassword() {
  const [email, setEmail] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [sentTo, setSentTo] = useState<string | null>(null);
  const [lastSentAt, setLastSentAt] = useState<number | null>(null);
  const [now, setNow] = useState(() => Date.now());
  const [busy, setBusy] = useState(false);
  const wait = cooldownRemaining(lastSentAt, now);

  useEffect(() => {
    if (wait <= 0) return;
    const t = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(t);
  }, [wait]);

  if (!isBackendConfigured || !supabase) return <BackendNotConfigured />;

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!supabase || wait > 0) return;
    const parsed = emailSchema.safeParse(email);
    if (!parsed.success) return setError(parsed.error.issues[0].message);
    setError(null);
    setBusy(true);
    const { error: err } = await supabase.auth.resetPasswordForEmail(parsed.data, {
      redirectTo: resetRedirectUrl(window.location.origin),
    });
    setBusy(false);
    // Rate limits are the one failure worth telling apart; everything else gets the neutral answer.
    if (err && /rate|too many|429/i.test(err.message)) {
      return setError('Too many reset requests. Wait a few minutes and try again.');
    }
    setSentTo(parsed.data);
    setLastSentAt(Date.now());
    setNow(Date.now());
  }

  return (
    <Shell title="Reset your password" lede="Enter the email you sign in with. We will send you a link to choose a new password.">
      {sentTo && (
        <Notice tone="success">
          If an account exists for {sentTo}, a reset link is on its way. It works once and expires after a short
          time. Check your spam folder if it does not arrive.
        </Notice>
      )}
      <form onSubmit={submit} className="mt-4 space-y-4" noValidate>
        <Field label="Email" htmlFor="reset-email" error={error ?? undefined}>
          <input
            id="reset-email"
            type="email"
            autoComplete="email"
            className="input"
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
        </Field>
        <button type="submit" className="btn-primary btn w-full" disabled={busy || wait > 0}>
          {busy ? 'Sending…' : wait > 0 ? `Send again in ${wait}s` : sentTo ? 'Send another link' : 'Send reset link'}
        </button>
      </form>
    </Shell>
  );
}

/**
 * /reset-password — the page the email links to. Supabase reads the link, signs the
 * person in for recovery, and this page lets them set a new password.
 */
export function ResetPassword() {
  const { session, role, loading } = useAuth();
  const navigate = useNavigate();
  const [linkProblem] = useState(() =>
    typeof window === 'undefined' ? null : recoveryLinkProblem(window.location.hash, window.location.search),
  );
  const [waited, setWaited] = useState(false);
  const [pw, setPw] = useState('');
  const [confirm, setConfirm] = useState('');
  const [error, setError] = useState<string | null>(null);
  const [failed, setFailed] = useState<string | null>(null);
  const [done, setDone] = useState(false);
  const [busy, setBusy] = useState(false);

  // Give the client a moment to read the link before saying it did not work.
  useEffect(() => {
    const t = setTimeout(() => setWaited(true), 2500);
    return () => clearTimeout(t);
  }, []);

  if (!isBackendConfigured || !supabase) return <BackendNotConfigured />;

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    const parsed = passwordSchema.safeParse(pw);
    if (!parsed.success) return setError(parsed.error.issues[0].message);
    if (pw !== confirm) return setError('The two passwords don’t match.');
    setError(null);
    setFailed(null);
    setBusy(true);
    const { error: err } = await supabase.auth.updateUser({ password: pw });
    setBusy(false);
    if (err) {
      setFailed(
        /same|different/i.test(err.message)
          ? 'Choose a password you have not used for this account before.'
          : 'The password was not changed. Ask for a new reset link and try again.',
      );
      return;
    }
    setDone(true);
    setPw('');
    setConfirm('');
  }

  if (linkProblem) {
    return (
      <Shell title="Reset link not valid" lede="Reset links work once and expire after a short time.">
        <Notice tone="error">{linkProblem}</Notice>
        <Link className="btn-primary btn mt-4 w-full" to="/forgot-password">
          Ask for a new link
        </Link>
      </Shell>
    );
  }

  if (!session) {
    return (
      <Shell title="Choose a new password" lede="Open this page from the link in your reset email.">
        {loading || !waited ? (
          <p className="text-sm text-muted">Checking your reset link…</p>
        ) : (
          <>
            <Notice tone="error">We could not read a reset link here. It may have expired or already been used.</Notice>
            <Link className="btn-primary btn mt-4 w-full" to="/forgot-password">
              Ask for a new link
            </Link>
          </>
        )}
      </Shell>
    );
  }

  if (done) {
    return (
      <Shell title="Password updated" lede="Use your new password the next time you sign in.">
        <Notice tone="success">Your password was changed. Work accounts also receive a security email about it.</Notice>
        <button
          type="button"
          className="btn-primary btn mt-4 w-full"
          onClick={() => navigate(role ? ROLE_HOME[role] : '/')}
        >
          Continue
        </button>
      </Shell>
    );
  }

  return (
    <Shell title="Choose a new password" lede={`For ${session.user.email ?? 'your account'}.`}>
      {failed && <Notice tone="error">{failed}</Notice>}
      <form onSubmit={submit} className="mt-4 space-y-4" noValidate>
        <Field label="New password" htmlFor="new-password" hint="At least 8 characters, with a letter and a number." error={error ?? undefined}>
          <input id="new-password" type="password" autoComplete="new-password" className="input"
            value={pw} onChange={(e) => setPw(e.target.value)} />
        </Field>
        <Field label="Confirm new password" htmlFor="confirm-password">
          <input id="confirm-password" type="password" autoComplete="new-password" className="input"
            value={confirm} onChange={(e) => setConfirm(e.target.value)} />
        </Field>
        <button type="submit" className="btn-primary btn w-full" disabled={busy}>
          {busy ? 'Saving…' : 'Save new password'}
        </button>
      </form>
    </Shell>
  );
}
