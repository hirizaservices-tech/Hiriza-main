import { useEffect, useRef, useState, type FormEvent, type ReactNode } from 'react';
import { Link, useNavigate, useSearchParams } from 'react-router-dom';
import { ROLE_HOME, useAuth } from '../auth/AuthProvider';
import { isBackendConfigured, phoneOtpEnabled, supabase } from '../lib/supabase';
import { emailSchema, fieldErrors, otpSchema, phoneSchema, signUpSchema } from '../lib/validation';
import { safeNextPath } from '../lib/redirect';
import { workSignUpSchema } from '../lib/companyValidation';

const EMPLOYER_TERMS_VERSION = '2026-11-28-v1';
import { BackendNotConfigured, Field, Notice } from '../components/ui';
import { SiteHeader } from '../components/SiteHeader';
import { LogoMark } from '../components/Logo';
import { SharedTransition } from '../components/transitions';
import { IconBriefcase, IconCheck, IconShield, IconUsers } from '../company/components/kit';

type Mode = 'login' | 'signup';
type Method = 'email' | 'phone';
/**
 * The registration choice the brief requires. A "personal" account is a job
 * seeker; a "work" account hires. They are different products behind the same
 * door, so the choice is made first and everything after it follows.
 */
type AccountChoice = 'personal' | 'work';

interface Props {
  mode: Mode;
  fixedRole?: 'admin';
}

export default function AuthPage({ mode, fixedRole }: Props) {
  const navigate = useNavigate();
  const [params] = useSearchParams();
  const { session, role, status, signOut } = useAuth();

  const isSignup = mode === 'signup';
  // Only same-site paths; anything else falls back to the role's home.
  const nextPath = safeNextPath(params.get('next'));

  // ?kind=work lets an invitation link land straight on the work account form.
  const [choice, setChoice] = useState<AccountChoice>(
    params.get('kind') === 'work' ? 'work' : 'personal',
  );
  const [method, setMethod] = useState<Method>('email');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [fullName, setFullName] = useState('');
  const [organizationName, setOrganizationName] = useState('');
  const [designation, setDesignation] = useState('');
  const [contactPhone, setContactPhone] = useState('');
  const [acceptedTerms, setAcceptedTerms] = useState(false);
  const [phone, setPhone] = useState('');
  const [otp, setOtp] = useState('');
  const [otpSent, setOtpSent] = useState(false);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<{ tone: 'error' | 'success' | 'info'; text: string } | null>(null);
  const [busy, setBusy] = useState(false);
  const attempted = useRef(false);

  const isWork = choice === 'work';
  // Phone sign-in is for job seekers only; company accounts use email/password.
  const activeMethod: Method = isWork || fixedRole ? 'email' : method;


  useEffect(() => {
    if (!session || !role || !status) return;
    if (attempted.current) {
      // A work account that has not been approved yet is not an error: it has
      // somewhere to go, namely onboarding.
      if (status !== 'active' && role !== 'company') {
        attempted.current = false;
        void signOut().then(() =>
          setMessage({
            tone: 'error',
            text: "This account isn't active. Contact the Hiriza administrator.",
          }),
        );
        return;
      }
    }
    if (status === 'active' || role === 'company') {
      navigate(nextPath || ROLE_HOME[role], { replace: true });
    }
  }, [session, role, status, navigate, signOut, nextPath]);

  async function submitEmail(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMessage(null);

    if (isSignup && isWork) {
      const parsed = workSignUpSchema.safeParse({
        fullName,
        organizationName,
        designation,
        contactPhone,
        email,
        password,
        acceptedTerms,
      });
      if (!parsed.success) {
        setErrors(fieldErrors(parsed.error));
        return;
      }
      setErrors({});
      setBusy(true);
      attempted.current = true;
      // account_kind is the only thing read from this metadata, and it decides
      // nothing more than "this is a work account, start it pending". The role
      // is still assigned by the database trigger, never by the browser.
      const { data, error } = await supabase.auth.signUp({
        email: parsed.data.email,
        password: parsed.data.password,
        options: {
          data: {
            account_kind: 'work',
            full_name: parsed.data.fullName,
            designation: parsed.data.designation,
            organization_name: parsed.data.organizationName,
            contact_phone: parsed.data.contactPhone,
            employer_terms_accepted: true,
            employer_terms_version: EMPLOYER_TERMS_VERSION,
          },
        },
      });
      setBusy(false);
      if (error) {
        attempted.current = false;
        setMessage({ tone: 'error', text: friendly(error.message) });
        return;
      }
      if (!data.session) {
        attempted.current = false;
        setMessage({
          tone: 'success',
          text: 'Check your email for a confirmation link, then log in to finish setting up your organization.',
        });
      }
      return;
    }

    const checked = checkCredentials(isSignup, email, password);
    if (!checked.ok) {
      setErrors(checked.errors);
      return;
    }
    setErrors({});
    setBusy(true);
    attempted.current = true;

    if (isSignup) {
      const { data, error } = await supabase.auth.signUp({
        email: checked.email,
        password,
        options: { data: { account_kind: 'personal', full_name: fullName.trim() || null } },
      });
      setBusy(false);
      if (error) {
        attempted.current = false;
        setMessage({ tone: 'error', text: friendly(error.message) });
        return;
      }
      if (!data.session) {
        attempted.current = false;
        setMessage({ tone: 'success', text: 'Check your email for a confirmation link, then log in.' });
      }
    } else {
      const { error } = await supabase.auth.signInWithPassword({ email: checked.email, password });
      setBusy(false);
      if (error) {
        attempted.current = false;
        setMessage({
          tone: 'error',
          text: "That email and password don't match. Check them and try again.",
        });
      }
    }
  }

  async function sendOtp(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMessage(null);
    const parsed = phoneSchema.safeParse(phone);
    if (!parsed.success) {
      setErrors({ phone: parsed.error.issues[0].message });
      return;
    }
    setErrors({});
    setBusy(true);
    const { error } = await supabase.auth.signInWithOtp({
      phone: parsed.data,
      options: { shouldCreateUser: isSignup, data: { account_kind: 'personal' } },
    });
    setBusy(false);
    if (error) {
      setMessage({ tone: 'error', text: friendly(error.message) });
      return;
    }
    setOtpSent(true);
    setMessage({ tone: 'info', text: 'We sent a 6-digit code by SMS.' });
  }

  async function verifyOtp(e: FormEvent) {
    e.preventDefault();
    if (!supabase) return;
    setMessage(null);
    const code = otpSchema.safeParse(otp);
    if (!code.success) {
      setErrors({ otp: code.error.issues[0].message });
      return;
    }
    setErrors({});
    setBusy(true);
    attempted.current = true;
    const { error } = await supabase.auth.verifyOtp({
      phone: phone.trim(),
      token: code.data,
      type: 'sms',
    });
    setBusy(false);
    if (error) {
      attempted.current = false;
      setMessage({ tone: 'error', text: "That code didn't work. Check it or request a new one." });
    }
  }

  const heading = fixedRole
    ? 'Administrator login'
    : isSignup
      ? isWork
        ? 'Create a work account'
        : 'Create your account'
      : 'Log in to Hiriza';

  const lede = fixedRole
    ? 'For Hiriza administrators only.'
    : isSignup
      ? isWork
        ? 'For employers hiring on Hiriza. You will set up your organization and verify your business next.'
        : 'For job seekers. Build a profile, take assessments, and apply to verified employers.'
      : 'Welcome back.';

  return (
    <div className="min-h-screen bg-mist">
      <SiteHeader minimal />
      <main className="mx-auto grid w-full max-w-5xl gap-8 px-5 py-10 lg:grid-cols-[minmax(0,1fr)_minmax(0,24rem)] lg:py-14">
        {/* Form */}
        <div className="order-1">
          <div className="mx-auto max-w-md lg:mx-0">
            <h1 className="text-3xl font-bold">{heading}</h1>
            <p className="mt-2 text-muted">{lede}</p>

            {/* Account kind. The whole point of the screen, so it comes first. */}
            {isSignup && !fixedRole && (
              <fieldset className="mt-6">
                <legend className="mb-2 block text-sm font-medium">What kind of account?</legend>
                <div className="grid gap-2 sm:grid-cols-2" role="radiogroup" aria-label="Account type">
                  <ChoiceCard
                    selected={choice === 'personal'}
                    onSelect={() => {
                      setChoice('personal');
                      setErrors({});
                      setMessage(null);
                    }}
                    icon={<IconUsers />}
                    title="Job seeker"
                    text="Find work, take assessments, apply to employers."
                  />
                  <ChoiceCard
                    selected={choice === 'work'}
                    onSelect={() => {
                      setChoice('work');
                      setErrors({});
                      setMessage(null);
                      setMethod('email');
                    }}
                    icon={<IconBriefcase />}
                    title="Employer"
                    text="Post jobs, review applicants, hire."
                  />
                </div>
              </fieldset>
            )}

            <SharedTransition name="primary-cta">
              <div className="card card-pad mt-5">{renderForm()}</div>
            </SharedTransition>

            <p className="mt-6 text-sm text-muted">
              {isSignup ? (
                <>
                  Already have an account?{' '}
                  <Link className="font-medium text-brand underline" to="/login">
                    Log in
                  </Link>
                </>
              ) : (
                !fixedRole && (
                  <>
                    New to Hiriza?{' '}
                    <Link className="font-medium text-brand underline" to="/get-started">
                      Create an account
                    </Link>
                  </>
                )
              )}
            </p>

            {!isSignup && !fixedRole && (
              <p className="mt-2 text-sm text-muted">
                Hiring?{' '}
                <Link className="font-medium text-brand underline" to="/get-started?kind=work">
                  Create a work account
                </Link>
                .
              </p>
            )}
          </div>
        </div>

        {/* Reassurance panel */}
        <aside className="order-2">
          <div className="card card-pad">
            <div className="row">
              <LogoMark size={30} />
              <p className="font-display text-base font-bold">
                {isSignup && isWork ? 'Hiring on Hiriza' : 'Why Hiriza'}
              </p>
            </div>
            <ul className="stack-sm mt-4 text-sm">
              {(isSignup && isWork
                ? [
                    ['Verified employers only', 'We check every business before its adverts can reach candidates.'],
                    ['Assessed candidates', 'See real assessment results, not just claims on a resume.'],
                    ['Your whole team', 'Recruiters, hiring managers, interviewers and analysts, each with the right access.'],
                    ['Consent respected', 'Candidate details are shared only as candidates allow.'],
                  ]
                : [
                    ['Real employers', 'Every company is verified before it can post a job.'],
                    ['You control visibility', 'Employers only find you if you choose to be discoverable.'],
                    ['Prove your skills', 'Assessments and AI interviews that employers can see.'],
                    ['Know where you stand', 'Follow every application through to the decision.'],
                  ]
              ).map(([title, text]) => (
                <li key={title} className="flex items-start gap-2.5">
                  <span className="mt-0.5 shrink-0 text-success" aria-hidden="true">
                    <IconCheck />
                  </span>
                  <span className="min-w-0 flex-1">
                    <strong>{title}.</strong> <span className="text-muted">{text}</span>
                  </span>
                </li>
              ))}
            </ul>

            {isSignup && isWork && (
              <div className="banner banner-info mt-5" style={{ fontSize: '.8rem' }}>
                <span className="banner-grow">
                  <strong className="row">
                    <IconShield /> Verification comes next
                  </strong>
                  Confirming your email creates the account but grants nothing on its own. You will
                  add your business details and documents, and a Hiriza administrator approves them
                  before you can publish a job or see a candidate.
                </span>
              </div>
            )}

            <p className="muted-sm mt-5">
              By continuing you agree to our{' '}
              <Link className="underline" to="/terms">
                terms
              </Link>{' '}
              and{' '}
              <Link className="underline" to="/privacy">
                privacy notice
              </Link>
              .
            </p>
          </div>
        </aside>
      </main>
    </div>
  );

  function renderForm(): ReactNode {
    if (!isBackendConfigured) return <BackendNotConfigured />;

    const parts: ReactNode[] = [];

    if (phoneOtpEnabled && !isWork && !fixedRole) {
      parts.push(
        <div
          key="method-tabs"
          className="mb-5 grid grid-cols-2 rounded-lg bg-mist p-1 text-sm font-medium"
          role="tablist"
          aria-label="Sign-in method"
        >
          {(['email', 'phone'] as Method[]).map((m) => (
            <button
              key={m}
              type="button"
              role="tab"
              aria-selected={method === m}
              onClick={() => {
                setMethod(m);
                setErrors({});
                setMessage(null);
              }}
              className={`rounded-md py-2 ${method === m ? 'bg-white text-navy shadow-sm' : 'text-muted'}`}
            >
              {m === 'email' ? 'Email' : 'Phone'}
            </button>
          ))}
        </div>,
      );
    }

    if (activeMethod === 'email') {
      parts.push(
        <form key="email-form" onSubmit={submitEmail} className="space-y-4" noValidate>
          {isSignup && (
            <Field
              label="Your full name"
              htmlFor="full-name"
              error={errors.fullName}
              hint={isWork ? 'Shown to your team and to candidates you message.' : undefined}
            >
              <input
                id="full-name"
                className="input"
                autoComplete="name"
                value={fullName}
                onChange={(e) => setFullName(e.target.value)}
              />
            </Field>
          )}

          {isSignup && isWork && (
            <Field label="Your job title" htmlFor="designation" error={errors.designation}>
              <input
                id="designation"
                className="input"
                autoComplete="organization-title"
                value={designation}
                onChange={(e) => setDesignation(e.target.value)}
                placeholder="Talent Partner"
              />
            </Field>
          )}

          {isSignup && isWork && (
            <Field
              label="Work phone"
              htmlFor="contact-phone"
              error={errors.contactPhone}
              hint="Required. Use international format, e.g. +919876543210. You will verify it by SMS after confirming your email."
            >
              <input
                id="contact-phone"
                type="tel"
                className="input"
                autoComplete="tel"
                value={contactPhone}
                onChange={(e) => setContactPhone(e.target.value)}
              />
            </Field>
          )}

          {isSignup && isWork && (
            <Field
              label="Organization name"
              htmlFor="org-signup-name"
              error={errors.organizationName}
              hint="The company you are hiring for. You can refine this later."
            >
              <input
                id="org-signup-name"
                className="input"
                autoComplete="organization"
                value={organizationName}
                onChange={(e) => setOrganizationName(e.target.value)}
              />
            </Field>
          )}

          <Field
            label="Email"
            htmlFor="email"
            error={errors.email}
          >
            <input
              id="email"
              type="email"
              autoComplete="email"
              className="input"
              value={email}
              onChange={(e) => setEmail(e.target.value)}
            />
          </Field>

          <Field
            label="Password"
            htmlFor="password"
            error={errors.password}
            hint={isSignup ? 'At least 8 characters, with a letter and a number.' : undefined}
          >
            <div className="relative">
              <input
                id="password"
                type={showPassword ? 'text' : 'password'}
                autoComplete={isSignup ? 'new-password' : 'current-password'}
                className="input pr-16"
                value={password}
                onChange={(e) => setPassword(e.target.value)}
              />
              <button
                type="button"
                className="btn-quiet btn-sm absolute right-1.5 top-1/2 -translate-y-1/2"
                style={{ minHeight: '1.85rem', padding: '0.25rem 0.6rem' }}
                aria-label={showPassword ? 'Hide password' : 'Show password'}
                aria-pressed={showPassword}
                onClick={() => setShowPassword((v) => !v)}
              >
                {showPassword ? 'Hide' : 'Show'}
              </button>
            </div>
          </Field>
          {!isSignup && (
            <p className="-mt-2 text-right text-sm">
              <Link className="text-brand underline" to="/forgot-password">
                Forgot your password?
              </Link>
            </p>
          )}

          {isSignup && isWork && (
            <div>
              <label className="row cursor-pointer items-start gap-2 text-sm">
                <input
                  type="checkbox"
                  checked={acceptedTerms}
                  onChange={(e) => setAcceptedTerms(e.target.checked)}
                />
                <span>
                  I am authorised to hire for this organization, and I accept the{' '}
                  <Link className="underline" to="/employer-terms">
                    Employer Terms
                  </Link>
                  .
                </span>
              </label>
              {errors.acceptedTerms && (
                <p className="mt-1 text-xs font-medium text-danger" role="alert">
                  {errors.acceptedTerms}
                </p>
              )}
            </div>
          )}

          <button className="btn-primary w-full" disabled={busy}>
            {busy
              ? 'Please wait…'
              : isSignup
                ? isWork
                  ? 'Create work account'
                  : 'Create account'
                : 'Log in'}
          </button>
        </form>,
      );
    }

    if (activeMethod === 'phone' && !otpSent) {
      parts.push(
        <form key="phone-form" onSubmit={sendOtp} className="space-y-4" noValidate>
          <Field
            label="Mobile number"
            htmlFor="phone"
            error={errors.phone}
            hint="Include the country code, for example +919876543210."
          >
            <input
              id="phone"
              type="tel"
              autoComplete="tel"
              className="input"
              value={phone}
              onChange={(e) => setPhone(e.target.value)}
            />
          </Field>
          <button className="btn-primary w-full" disabled={busy}>
            {busy ? 'Sending…' : 'Send code'}
          </button>
        </form>,
      );
    }

    if (activeMethod === 'phone' && otpSent) {
      parts.push(
        <form key="otp-form" onSubmit={verifyOtp} className="space-y-4" noValidate>
          <Field label="6-digit code" htmlFor="otp" error={errors.otp}>
            <input
              id="otp"
              inputMode="numeric"
              autoComplete="one-time-code"
              className="input"
              value={otp}
              onChange={(e) => setOtp(e.target.value)}
            />
          </Field>
          <button className="btn-primary w-full" disabled={busy}>
            {busy ? 'Checking…' : 'Verify and continue'}
          </button>
          <button
            type="button"
            className="btn-quiet w-full"
            onClick={() => {
              setOtpSent(false);
              setOtp('');
              setMessage(null);
            }}
          >
            Use a different number
          </button>
        </form>,
      );
    }

    if (!isSignup && !fixedRole) {
      parts.push(
        <p key="role-note" className="muted-sm mt-4">
          Job seekers, employers and interviewers all log in here. We take you to the right place
          automatically.
        </p>,
      );
    }

    if (message) {
      parts.push(
        <div key="message" className="mt-4">
          <Notice tone={message.tone}>{message.text}</Notice>
        </div>,
      );
    }

    return <>{parts}</>;
  }
}

function ChoiceCard({
  selected,
  onSelect,
  icon,
  title,
  text,
}: {
  selected: boolean;
  onSelect: () => void;
  icon: ReactNode;
  title: string;
  text: string;
}) {
  return (
    <button
      type="button"
      role="radio"
      aria-checked={selected}
      onClick={onSelect}
      className="listing text-left"
      data-selected={selected}
      style={{ padding: '.85rem .9rem' }}
    >
      <span className="row">
        <span className="feature-icon" style={{ width: '2rem', height: '2rem', borderRadius: '.6rem' }}>
          {icon}
        </span>
        <span className="min-w-0">
          <strong className="block text-sm">{title}</strong>
          <span className="muted-sm block">{text}</span>
        </span>
      </span>
    </button>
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
  if (/already registered|already exists/i.test(message))
    return 'An account with this email already exists. Try logging in instead.';
  if (/rate limit|too many/i.test(message)) return 'Too many attempts. Wait a minute and try again.';
  if (/error sending confirmation|sending.*email|smtp|mailer/i.test(message))
    return 'We could not send the confirmation email. If you are running locally, check your Supabase Auth SMTP/Mailpit settings or turn off "Confirm email" in Supabase Auth → Providers → Email.';
  if (/unable to validate email|invalid format|email.*invalid/i.test(message))
    return 'This email address was rejected by the auth server. Use a standard domain (for example name@company.com) rather than .local or localhost.';
  if (/email not confirmed/i.test(message))
    return 'Confirm your email address from your inbox (or local Mailpit/Inbucket) before logging in.';
  if (/signups not allowed/i.test(message))
    return 'New account signups are currently disabled in Supabase Auth settings.';
  if (/database error saving new user/i.test(message))
    return 'The database could not create your profile. Make sure all Supabase migrations have been applied.';
  if (/failed to fetch|networkerror|fetch/i.test(message))
    return 'Cannot reach the Supabase server. Check VITE_SUPABASE_URL in .env.local and ensure Supabase is running.';
  if (/invalid login credentials/i.test(message))
    return 'Incorrect email or password.';
  if (/sms|phone|provider/i.test(message))
    return "Phone sign-in isn't available right now. Use email instead.";
  if (import.meta.env.DEV && message) {
    return `Something went wrong: ${message}`;
  }
  return 'Something went wrong. Check your details and try again.';
}
