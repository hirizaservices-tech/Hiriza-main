import { useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { ROLE_HOME, useAuth, type AppRole } from '../auth/AuthProvider';
import { isBackendConfigured, phoneOtpEnabled, supabase } from '../lib/supabase';
import { emailSchema, fieldErrors, otpSchema, phoneSchema, signUpSchema } from '../lib/validation';
import { BackendNotConfigured, Field, Notice } from '../components/ui';
import { SiteHeader } from '../components/SiteHeader';
import { SharedTransition } from '../components/transitions';

type Mode = 'login' | 'signup';
type Method = 'email' | 'phone';

const ROLE_LABEL: Record<AppRole, string> = {
  student: 'Student / Job seeker',
  interviewer: 'Interviewer',
  company: 'Company',
  startup: 'Startup',
  admin: 'Administrator',
};
const LOGIN_CHOICES: AppRole[] = ['student', 'interviewer', 'company', 'startup'];

interface Props {
  mode: Mode;
  fixedRole?: 'admin';
}

export default function AuthPage({ mode, fixedRole }: Props) {
  const navigate = useNavigate();
  const { session, role, status, signOut } = useAuth();
  const [selectedRole, setSelectedRole] = useState<AppRole>(fixedRole ?? 'student');
  const [method, setMethod] = useState<Method>('email');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [phone, setPhone] = useState('');
  const [otp, setOtp] = useState('');
  const [otpSent, setOtpSent] = useState(false);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<{ tone: 'error' | 'success' | 'info'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const attempted = useRef(false);

  const isSignup = mode === 'signup';
  const isStudent = selectedRole === 'student';
  const activeMethod: Method = isStudent ? method : 'email';

  useEffect(() => {
    if (!session || !role || !status) return;
    if (attempted.current) {
      if (status !== 'active') {
        attempted.current = false;
        void signOut().then(() => setMessage({ tone: 'error', text: "This account isn't active. Contact the Hiriza administrator." }));
        return;
      }
      if (!isSignup && role !== selectedRole) {
        attempted.current = false;
        void signOut().then(() =>
          setMessage({ tone: 'error', text: "These details belong to a different account type. Choose the right type from the list and try again." }),
        );
        return;
      }
    }
    if (status === 'active') navigate(ROLE_HOME[role], { replace: true });
  }, [session, role, status, selectedRole, isSignup, navigate, signOut]);

  async function submitEmail(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMessage(null);
    const checked = checkCredentials(isSignup, email, password);
    if (!checked.ok) { setErrors(checked.errors); return; }
    setErrors({});
    setBusy(true);
    attempted.current = true;
    if (isSignup) {
      const { data, error } = await supabase.auth.signUp({ email: checked.email, password });
      setBusy(false);
      if (error) { attempted.current = false; return setMessage({ tone: 'error', text: friendly(error.message) }); }
      if (!data.session) {
        attempted.current = false;
        setMessage({ tone: 'success', text: 'Check your email for a confirmation link, then log in.' });
      }
    } else {
      const { error } = await supabase.auth.signInWithPassword({ email: checked.email, password });
      setBusy(false);
      if (error) {
        attempted.current = false;
        setMessage({ tone: 'error', text: "That email and password don't match. Check them and try again." });
      }
    }
  }

  async function sendOtp(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMessage(null);
    const parsed = phoneSchema.safeParse(phone);
    if (!parsed.success) { setErrors({ phone: parsed.error.issues[0].message }); return; }
    setErrors({});
    setBusy(true);
    const { error } = await supabase.auth.signInWithOtp({ phone: parsed.data, options: { shouldCreateUser: isSignup } });
    setBusy(false);
    if (error) return setMessage({ tone: 'error', text: friendly(error.message) });
    setOtpSent(true);
    setMessage({ tone: 'info', text: 'We sent a 6-digit code by SMS.' });
  }

  async function verifyOtp(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMessage(null);
    const code = otpSchema.safeParse(otp);
    if (!code.success) { setErrors({ otp: code.error.issues[0].message }); return; }
    setErrors({});
    setBusy(true);
    attempted.current = true;
    const { error } = await supabase.auth.verifyOtp({ phone: phone.trim(), token: code.data, type: 'sms' });
    setBusy(false);
    if (error) {
      attempted.current = false;
      setMessage({ tone: 'error', text: "That code didn't work. Check it or request a new one." });
    }
  }

  function chooseRole(next: AppRole) {
    setSelectedRole(next);
    setErrors({});
    setMessage(null);
    setOtpSent(false);
  }

  const heading = isSignup ? 'Create your student account' : fixedRole ? 'Administrator login' : 'Log in to Hiriza';

  // Form wrapped in shared transition with same name as Hero CTA for morphing
  const formElement = (
    <SharedTransition name="primary-cta">
      <div className="mt-8 rounded-2xl border border-line bg-white p-6">
        {renderFormContent()}
      </div>
    </SharedTransition>
  );

  function renderFormContent() {
    if (!isBackendConfigured) {
      return <BackendNotConfigured />;
    }

    const parts: ReactNode[] = [];

    if (!isSignup && !fixedRole) {
      parts.push(
        <div key="role-select" className="mb-5">
          <Field label="I am logging in as" htmlFor="role">
            <select id="role" className="input" value={selectedRole} onChange={(e) => chooseRole(e.target.value as AppRole)}>
              {LOGIN_CHOICES.map((r) => <option key={r} value={r}>{ROLE_LABEL[r]}</option>)}
            </select>
          </Field>
        </div>
      );
    }

    if (!isSignup && !isStudent) {
      parts.push(
        <div key="role-notice" className="mb-5">
          <Notice tone="info">
            {fixedRole
              ? 'Use the administrator email and password.'
              : `${ROLE_LABEL[selectedRole]} accounts can't be created here. Log in with the email and password the Hiriza administrator gave you.`}
          </Notice>
        </div>
      );
    }

    if (phoneOtpEnabled && isStudent) {
      parts.push(
        <div key="method-tabs" className="mb-5 grid grid-cols-2 rounded-lg bg-mist p-1 text-sm font-medium" role="tablist" aria-label="Sign-in method">
          {(['email', 'phone'] as Method[]).map((m) => (
            <button
              key={m}
              role="tab"
              aria-selected={method === m}
              onClick={() => { setMethod(m); setErrors({}); setMessage(null); }}
              className={`rounded-md py-2 ${method === m ? 'bg-white text-navy shadow-sm' : 'text-muted'}`}
            >
              {m === 'email' ? 'Email' : 'Phone'}
            </button>
          ))}
        </div>
      );
    }

    if (activeMethod === 'email') {
      parts.push(
        <form key="email-form" onSubmit={submitEmail} className="space-y-4" noValidate>
          <Field label={isSignup || isStudent ? 'Email' : 'Login email'} htmlFor="email" error={errors.email}>
            <input id="email" type="email" autoComplete="email" className="input" value={email} onChange={(e) => setEmail(e.target.value)} />
          </Field>
          <Field
            label="Password" htmlFor="password" error={errors.password}
            hint={isSignup ? 'At least 8 characters, with a letter and a number.' : undefined}
          >
            <input id="password" type="password" autoComplete={isSignup ? 'new-password' : 'current-password'} className="input" value={password} onChange={(e) => setPassword(e.target.value)} />
          </Field>
          <button className="btn-primary w-full" disabled={busy}>{busy ? 'Please wait...' : isSignup ? 'Create account' : 'Log in'}</button>
        </form>
      );
    }

    if (activeMethod === 'phone' && !otpSent) {
      parts.push(
        <form key="phone-form" onSubmit={sendOtp} className="space-y-4" noValidate>
          <Field label="Mobile number" htmlFor="phone" error={errors.phone} hint="Include the country code, for example +919876543210.">
            <input id="phone" type="tel" autoComplete="tel" className="input" value={phone} onChange={(e) => setPhone(e.target.value)} />
          </Field>
          <button className="btn-primary w-full" disabled={busy}>{busy ? 'Sending...' : 'Send code'}</button>
        </form>
      );
    }

    if (activeMethod === 'phone' && otpSent) {
      parts.push(
        <form key="otp-form" onSubmit={verifyOtp} className="space-y-4" noValidate>
          <Field label="6-digit code" htmlFor="otp" error={errors.otp}>
            <input id="otp" inputMode="numeric" autoComplete="one-time-code" className="input" value={otp} onChange={(e) => setOtp(e.target.value)} />
          </Field>
          <button className="btn-primary w-full" disabled={busy}>{busy ? 'Checking...' : 'Verify and continue'}</button>
          <button type="button" className="btn-quiet w-full" onClick={() => { setOtpSent(false); setOtp(''); setMessage(null); }}>Use a different number</button>
        </form>
      );
    }

    if (message) {
      parts.push(<div key="message" className="mt-4"><Notice tone={message.tone}>{message.text}</Notice></div>);
    }

    return <>{parts}</>;
  }

  return (
    <div className="min-h-screen bg-mist">
      <SiteHeader minimal />
      <main className="mx-auto max-w-md px-5 py-14">
        {/* Logo is in the header (SiteHeader with minimal prop) - persists via site-header transition */}
        <h1 className="text-3xl font-bold">{heading}</h1>
        <p className="mt-2 text-muted">
          {isSignup
            ? 'For students and job seekers. Interviewers, companies, and startups receive their login from the Hiriza administrator.'
            : fixedRole
              ? 'For Hiriza administrators only.'
              : 'Choose your account type, then enter your login details.'}
        </p>
        {formElement}
        {isSignup ? (
          <p className="mt-6 text-sm text-muted">
            Already have an account? <Link className="font-medium text-brand underline" to="/login">Log in</Link>
          </p>
        ) : (
          isStudent && !fixedRole && (
            <p className="mt-6 text-sm text-muted">
              New student? <Link className="font-medium text-brand underline" to="/get-started">Create an account</Link>
            </p>
          )
        )}
        {!isSignup && !isStudent && !fixedRole && (
          <p className="mt-6 text-sm text-muted">Don't have a login yet? Ask the Hiriza administrator to create one for you.</p>
        )}
      </main>
    </div>
  );
}

function checkCredentials(
  isSignup: boolean,
  email: string,
  password: string,
): { ok: true; email: string } | { ok: false; errors: Record<string, string> } {
  if (isSignup) {
    const r = signUpSchema.safeParse({ email, password });
    return r.success ? { ok: true, email: r.data.email } : { ok: false, errors: fieldErrors(r.error) };
  }
  const errors: Record<string, string> = {};
  const e = emailSchema.safeParse(email);
  if (!e.success) errors.email = e.error.issues[0].message;
  if (password.length === 0) errors.password = 'Enter your password.';
  if (Object.keys(errors).length > 0 || !e.success) return { ok: false, errors };
  return { ok: true, email: e.data };
}

function friendly(message: string): string {
  if (/already registered|already exists/i.test(message)) return 'An account with this email already exists. Try logging in instead.';
  if (/rate limit|too many/i.test(message)) return 'Too many attempts. Wait a minute and try again.';
  if (/sms|phone|provider/i.test(message)) return "Phone sign-in isn't available right now. Use email instead.";
  return 'Something went wrong. Check your details and try again.';
}