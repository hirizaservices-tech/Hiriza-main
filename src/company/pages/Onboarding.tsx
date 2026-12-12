import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../../auth/AuthProvider';
import { Logo } from '../../components/Logo';
import { useCompany } from '../CompanyProvider';
import { useRpcAction, useRpcQuery } from '../useRpc';
import { supabase } from '../../lib/supabase';
import {
  Card,
  Chip,
  Flash,
  Form,
  FormGrid,
  FormRow,
  IconCheck,
  IconShield,
  Loading,
  formatDate,
} from '../components/kit';
import { fieldErrors, otpSchema, phoneSchema } from '../../lib/validation';
import {
  organizationProfileSchema,
  validateDocumentFile,
  verificationDetailsSchema,
} from '../../lib/companyValidation';
import {
  COMPANY_SIZES,
  ORG_ROLE_LABEL,
  type CompanyOnboarding,
  type OrgInvitationForMe,
} from '../../types/domain';

/**
 * Where a work account lands until its business has been approved.
 *
 * The important property of this screen is that it grants nothing. Creating an
 * organization, filling in details and uploading documents are all possible
 * here, and none of them make the account able to publish a job or see a
 * candidate. Only an administrator's approval does that, through
 * admin_review_organization(), and the database enforces it independently of
 * anything this page does.
 */
export default function Onboarding() {
  const { onboarding, refresh, loading, session } = useCompany();
  const invitations = useRpcQuery<OrgInvitationForMe[]>('my_invitations', {});

  if (loading) {
    return (
      <Frame>
        <Loading label="Checking your account" rows={3} />
      </Frame>
    );
  }

  const pendingInvites = invitations.data ?? [];

  return (
    <Frame>
      {session && (session.suspended_memberships ?? 0) > 0 && (session.active_memberships ?? 0) === 0 && (
        <Flash tone="error">
          Your access to your organization has been suspended by an owner or company admin. Contact
          them to have it restored.
        </Flash>
      )}

      {pendingInvites.length > 0 && (
        <InvitationList
          invitations={pendingInvites}
          onJoined={async () => {
            await refresh();
            invitations.reload();
          }}
        />
      )}

      {session && session.email_confirmed === false ? (
        <Card title="Confirm your email address">
          <p className="text-sm text-muted">
            We sent a confirmation link to your email address. Open it, then come back here. Until the
            address is confirmed you cannot create an organization or accept an invitation, because
            an invitation is tied to the address it was sent to.
          </p>
          <button className="btn-secondary btn-sm mt-4" onClick={() => void refresh()}>
            I have confirmed it
          </button>
        </Card>
      ) : !onboarding || onboarding.state === 'no_organization' ? (
        <CreateOrganization
          onCreated={refresh}
          hasInvites={pendingInvites.length > 0}
          initialName={session?.signup_org_name ?? ''}
        />
      ) : (
        <VerificationFlow onboarding={onboarding} onChanged={refresh} />
      )}
    </Frame>
  );
}

function Frame({ children }: { children: React.ReactNode }) {
  const { signOut, email } = useAuth();
  return (
    <div className="min-h-screen bg-mist">
      <header className="border-b border-line bg-paper">
        <div className="mx-auto flex h-16 max-w-4xl items-center justify-between px-5">
          <Link to="/" aria-label="Hiriza home">
            <Logo />
          </Link>
          <div className="row">
            <span className="muted-sm hidden sm:inline">{email}</span>
            <button className="btn-secondary btn-sm" onClick={() => void signOut()}>
              Sign out
            </button>
          </div>
        </div>
      </header>
      <main className="mx-auto max-w-4xl px-5 py-10">
        <div className="stack-lg">{children}</div>
      </main>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Pending invitations
// ---------------------------------------------------------------------------

function InvitationList({
  invitations,
  onJoined,
}: {
  invitations: OrgInvitationForMe[];
  onJoined: () => void | Promise<void>;
}) {
  const { run, busy } = useRpcAction();
  const { refresh: refreshAuth } = useAuth();
  const [message, setMessage] = useState<string | null>(null);

  async function accept(token: string) {
    const res = await run('org_accept_invitation', { p_token: token }, 'We could not accept that invitation.');
    if (!res.ok) {
      setMessage(res.message);
      return;
    }
    await refreshAuth();
    await onJoined();
  }

  return (
    <Card title="You have been invited to a team">
      {message && (
        <div className="mb-4">
          <Flash tone="error" onDismiss={() => setMessage(null)}>
            {message}
          </Flash>
        </div>
      )}
      <ul className="stack-sm">
        {invitations.map((inv) => (
          <li key={inv.invitation_id} className="row justify-between rounded-xl border border-line p-3">
            <span className="min-w-0">
              <strong className="block truncate">{inv.org_name}</strong>
              <span className="muted-sm block">
                As {ORG_ROLE_LABEL[inv.role].toLowerCase()}
                {inv.job_title ? ` · ${inv.job_title}` : ''}
                {inv.invited_by_name ? ` · invited by ${inv.invited_by_name}` : ''}
              </span>
              <span className="muted-sm block">Expires {formatDate(inv.expires_at)}</span>
            </span>
            <button className="btn-primary btn-sm" disabled={busy} onClick={() => void accept(inv.token)}>
              {busy ? 'Joining…' : 'Accept'}
            </button>
          </li>
        ))}
      </ul>
      <p className="muted-sm mt-4">
        Joining a verified organization activates your account straight away. Joining one that is
        still being reviewed does not: approval still has to come from Hiriza.
      </p>
    </Card>
  );
}

// ---------------------------------------------------------------------------
// Step 1: create the organization
// ---------------------------------------------------------------------------

function CreateOrganization({
  onCreated,
  hasInvites,
  initialName,
}: {
  onCreated: () => void | Promise<void>;
  hasInvites: boolean;
  initialName: string;
}) {
  const { run, busy } = useRpcAction();
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<string | null>(null);
  const [phoneNumber, setPhoneNumber] = useState('');
  const [phoneCode, setPhoneCode] = useState('');
  const [phoneOtpSent, setPhoneOtpSent] = useState(false);
  const [phoneVerified, setPhoneVerified] = useState(false);
  const [phoneBusy, setPhoneBusy] = useState(false);
  const [employerTermsAccepted, setEmployerTermsAccepted] = useState(false);
  const EMPLOYER_TERMS_VERSION = '2026-11-28-v1';
  const [form, setForm] = useState({
    name: initialName,
    websiteUrl: '',
    industry: '',
    companySize: '' as '' | (typeof COMPANY_SIZES)[number],
    contactEmail: '',
    registrationNumber: '',
    taxId: '',
    hqCity: '',
    hqCountry: '',
  });

  useEffect(() => {
    let active = true;
    void supabase?.auth.getUser().then(({ data, error }) => {
      if (!active || error || !data.user) return;
      const metadata = data.user.user_metadata ?? {};
      const phoneState = data.user as typeof data.user & { phone_confirmed_at?: string | null };
      setPhoneNumber(data.user.phone ?? String(metadata.contact_phone ?? ''));
      setPhoneVerified(Boolean(data.user.phone && phoneState.phone_confirmed_at));
      setEmployerTermsAccepted(
        metadata.employer_terms_accepted === true && metadata.employer_terms_version === EMPLOYER_TERMS_VERSION,
      );
    });
    return () => { active = false; };
  }, []);

  function set<K extends keyof typeof form>(key: K, value: (typeof form)[K]) {
    setForm((f) => ({ ...f, [key]: value }));
  }

  async function sendPhoneCode() {
    setMessage(null);
    const checked = phoneSchema.safeParse(phoneNumber);
    if (!checked.success) {
      setMessage(checked.error.issues[0]?.message ?? 'Enter a valid phone number.');
      return;
    }
    if (!supabase) return;
    setPhoneBusy(true);
    const { error } = await supabase.auth.updateUser({ phone: checked.data });
    setPhoneBusy(false);
    if (error) {
      setMessage(`We could not send the verification code: ${error.message}`);
      return;
    }
    setPhoneNumber(checked.data);
    setPhoneOtpSent(true);
    setPhoneVerified(false);
    setMessage('A 6-digit verification code was sent to this mobile number.');
  }

  async function verifyPhoneCode() {
    setMessage(null);
    const checkedPhone = phoneSchema.safeParse(phoneNumber);
    const checkedCode = otpSchema.safeParse(phoneCode);
    if (!checkedPhone.success || !checkedCode.success) {
      setMessage(!checkedPhone.success ? checkedPhone.error.issues[0]?.message ?? 'Enter a valid phone number.' : 'Enter the 6-digit code.');
      return;
    }
    if (!supabase) return;
    setPhoneBusy(true);
    const { error } = await supabase.auth.verifyOtp({
      phone: checkedPhone.data,
      token: checkedCode.data,
      type: 'phone_change',
    });
    if (error) {
      setPhoneBusy(false);
      setMessage(`Phone verification failed: ${error.message}`);
      return;
    }
    const { data, error: refreshError } = await supabase.auth.getUser();
    setPhoneBusy(false);
    const user = data.user as (typeof data.user & { phone_confirmed_at?: string | null }) | null;
    if (refreshError || !user?.phone_confirmed_at || user.phone !== checkedPhone.data) {
      setPhoneVerified(false);
      setMessage('The phone verification could not be confirmed by the account service. Request a new code and retry.');
      return;
    }
    setPhoneVerified(true);
    setPhoneOtpSent(false);
    setPhoneCode('');
    setMessage('Mobile number verified.');
  }

  async function submit() {
    setMessage(null);
    if (!phoneVerified) {
      setMessage('Verify the company representative mobile number before creating the organization.');
      return;
    }
    if (!employerTermsAccepted) {
      setMessage('Accept the Employer Terms before creating the organization.');
      return;
    }
    if (!supabase) {
      setMessage('Authentication is unavailable. Refresh and sign in again.');
      return;
    }
    const terms = await supabase.rpc('company_accept_employer_terms', { p_version: EMPLOYER_TERMS_VERSION });
    if (terms.error) {
      setMessage(terms.error.message || 'We could not record your Employer Terms acceptance.');
      return;
    }
    const parsed = organizationProfileSchema.safeParse({
      name: form.name,
      websiteUrl: form.websiteUrl,
      industry: form.industry,
      companySize: form.companySize === '' ? null : form.companySize,
      contactEmail: form.contactEmail,
    });
    if (!parsed.success) {
      setErrors(fieldErrors(parsed.error));
      return;
    }
    setErrors({});

    const res = await run<string>(
      'company_create_organization',
      {
        p_name: form.name,
        p_website: form.websiteUrl || null,
        p_industry: form.industry || null,
        p_size: form.companySize || null,
        p_contact_email: form.contactEmail || null,
        p_registration_number: form.registrationNumber || null,
        p_tax_id: form.taxId || null,
        p_hq_city: form.hqCity || null,
        p_hq_country: form.hqCountry || null,
      },
      'We could not create your organization.',
    );
    if (!res.ok) {
      setMessage(res.message);
      return;
    }
    await onCreated();
  }

  return (
    <Card title={hasInvites ? 'Or set up your own organization' : 'Set up your organization'}>
      <p className="text-sm text-muted">
        Tell us who you are hiring for. You can change any of this later, and nothing is published
        to candidates until Hiriza has verified the business.
      </p>

      {message && (
        <div className="mt-4">
          <Flash tone="error" onDismiss={() => setMessage(null)}>
            {message}
          </Flash>
        </div>
      )}

      <div className="mt-5 rounded-xl border border-line p-4">
        <div className="row items-center justify-between gap-3">
          <div>
            <p className="font-semibold">Verify company representative mobile</p>
            <p className="muted-sm">A confirmed phone number is required before an organization can be created.</p>
          </div>
          {phoneVerified && <Chip tone="good" dot>Verified</Chip>}
        </div>
        <div className="mt-3 grid gap-3 sm:grid-cols-[1fr_auto]">
          <input className="input" type="tel" autoComplete="tel" value={phoneNumber}
            placeholder="+919876543210" onChange={(e) => { setPhoneNumber(e.target.value); setPhoneVerified(false); }} />
          <button type="button" className="btn-secondary btn-sm" disabled={phoneBusy || phoneVerified}
            onClick={() => void sendPhoneCode()}>{phoneBusy ? 'Please wait…' : phoneOtpSent ? 'Resend code' : 'Send code'}</button>
        </div>
        {phoneOtpSent && !phoneVerified && (
          <div className="mt-3 grid gap-3 sm:grid-cols-[1fr_auto]">
            <input className="input" inputMode="numeric" autoComplete="one-time-code" maxLength={6}
              value={phoneCode} placeholder="6-digit SMS code" onChange={(e) => setPhoneCode(e.target.value.replace(/\D/g, '').slice(0, 6))} />
            <button type="button" className="btn-primary btn-sm" disabled={phoneBusy || phoneCode.length !== 6}
              onClick={() => void verifyPhoneCode()}>{phoneBusy ? 'Verifying…' : 'Verify mobile'}</button>
          </div>
        )}
      </div>

      {!employerTermsAccepted && (
        <label className="row cursor-pointer items-start gap-2 text-sm mt-4">
          <input type="checkbox" checked={employerTermsAccepted} onChange={(e) => setEmployerTermsAccepted(e.target.checked)} />
          <span>I am authorised to represent this organization and accept the <Link className="underline" to="/employer-terms">Employer Terms</Link>.</span>
        </label>
      )}
      {employerTermsAccepted && (
        <p className="muted-sm mt-3">Employer Terms acceptance recorded at company registration. <Link className="underline" to="/employer-terms">Review terms</Link>.</p>
      )}

      <Form onSubmit={submit} className="stack mt-5">
        <FormRow label="Organization name" htmlFor="org-name" required error={errors.name}>
          <input
            id="org-name"
            className="input"
            value={form.name}
            onChange={(e) => set('name', e.target.value)}
            autoComplete="organization"
          />
        </FormRow>

        <FormGrid>
          <FormRow
            label="Company website"
            htmlFor="org-website"
            error={errors.websiteUrl}
            hint="Needed for verification. A company domain speeds this up."
          >
            <input
              id="org-website"
              className="input"
              placeholder="https://"
              value={form.websiteUrl}
              onChange={(e) => set('websiteUrl', e.target.value)}
              autoComplete="url"
            />
          </FormRow>
          <FormRow label="Industry" htmlFor="org-industry" error={errors.industry}>
            <input
              id="org-industry"
              className="input"
              placeholder="Software, manufacturing, healthcare…"
              value={form.industry}
              onChange={(e) => set('industry', e.target.value)}
            />
          </FormRow>
          <FormRow label="Company size" htmlFor="org-size">
            <select
              id="org-size"
              className="input"
              value={form.companySize}
              onChange={(e) => set('companySize', e.target.value as typeof form.companySize)}
            >
              <option value="">Prefer not to say</option>
              {COMPANY_SIZES.map((s) => (
                <option key={s} value={s}>
                  {s} people
                </option>
              ))}
            </select>
          </FormRow>
          <FormRow
            label="Hiring contact email"
            htmlFor="org-contact"
            error={errors.contactEmail}
            hint="Shown to candidates on your company profile."
          >
            <input
              id="org-contact"
              type="email"
              className="input"
              value={form.contactEmail}
              onChange={(e) => set('contactEmail', e.target.value)}
            />
          </FormRow>
          <FormRow label="Head office city" htmlFor="org-city">
            <input
              id="org-city"
              className="input"
              value={form.hqCity}
              onChange={(e) => set('hqCity', e.target.value)}
              autoComplete="address-level2"
            />
          </FormRow>
          <FormRow label="Country" htmlFor="org-country">
            <input
              id="org-country"
              className="input"
              value={form.hqCountry}
              onChange={(e) => set('hqCountry', e.target.value)}
              autoComplete="country-name"
            />
          </FormRow>
        </FormGrid>

        <div className="rounded-xl border border-line bg-mist p-4">
          <p className="row text-sm font-semibold">
            <IconShield /> Business details for verification
          </p>
          <p className="muted-sm mt-1">
            These are seen only by the Hiriza review team. They are never shown to candidates.
          </p>
          <FormGrid>
            <FormRow label="Business registration number" htmlFor="org-reg">
              <input
                id="org-reg"
                className="input"
                value={form.registrationNumber}
                onChange={(e) => set('registrationNumber', e.target.value)}
              />
            </FormRow>
            <FormRow label="Tax identifier" htmlFor="org-tax" hint="Optional (GSTIN, VAT, EIN…)">
              <input
                id="org-tax"
                className="input"
                value={form.taxId}
                onChange={(e) => set('taxId', e.target.value)}
              />
            </FormRow>
          </FormGrid>
        </div>

        <div className="row justify-end">
          <button className="btn-primary" disabled={busy || !phoneVerified || !employerTermsAccepted}>
            {busy ? 'Creating…' : 'Create organization'}
          </button>
        </div>
      </Form>
    </Card>
  );
}

// ---------------------------------------------------------------------------
// Step 2: verification
// ---------------------------------------------------------------------------

function VerificationFlow({
  onboarding,
  onChanged,
}: {
  onboarding: CompanyOnboarding;
  onChanged: () => void | Promise<void>;
}) {
  const orgId = onboarding.org_id!;
  const { run, busy } = useRpcAction();
  const [message, setMessage] = useState<{ tone: 'error' | 'success'; text: string } | null>(null);
  const [uploading, setUploading] = useState(false);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [details, setDetails] = useState({
    registrationNumber: '',
    taxId: '',
    websiteUrl: '',
  });

  const awaiting = onboarding.state === 'awaiting_review';
  const rejected = onboarding.state === 'rejected';
  const ready =
    Boolean(onboarding.has_registration_number) && Boolean(onboarding.has_website);

  async function saveDetails() {
    setMessage(null);
    const parsed = verificationDetailsSchema.safeParse(details);
    if (!parsed.success) {
      setErrors(fieldErrors(parsed.error));
      return;
    }
    setErrors({});
    const res = await run(
      'company_update_organization',
      {
        p_org: orgId,
        p_patch: {
          registration_number: details.registrationNumber,
          tax_id: details.taxId || null,
          website_url: details.websiteUrl,
        },
      },
      'We could not save those details.',
    );
    if (!res.ok) {
      setMessage({ tone: 'error', text: res.message });
      return;
    }
    setMessage({ tone: 'success', text: 'Saved.' });
    await onChanged();
  }

  async function upload(file: File, kind: string) {
    setMessage(null);
    const problem = validateDocumentFile(file);
    if (problem) {
      setMessage({ tone: 'error', text: problem });
      return;
    }
    if (!supabase) return;
    setUploading(true);
    let saved = false;
    const safeName = file.name.replace(/[^a-zA-Z0-9._-]/g, '_').slice(-80);
    const path = `${orgId}/${Date.now()}-${safeName}`;
    try {
      const up = await supabase.storage.from('org-documents').upload(path, file, { upsert: false });
      if (up.error) {
        setMessage({ tone: 'error', text: 'The upload failed. Check the file and try again.' });
        return;
      }
      const res = await run(
        'company_add_document',
        { p_org: orgId, p_kind: kind, p_path: path, p_original_name: file.name },
        'The file uploaded but we could not record it.',
      );
      if (!res.ok) {
        let cleanupFailed = false;
        try {
          const cleanup = await supabase.storage.from('org-documents').remove([path]);
          cleanupFailed = Boolean(cleanup.error);
        } catch {
          cleanupFailed = true;
        }
        setMessage({
          tone: 'error',
          text: cleanupFailed
            ? 'The document could not be recorded or removed automatically. Contact Hiriza support before retrying.'
            : res.message,
        });
        return;
      }
      saved = true;
    } catch {
      setMessage({ tone: 'error', text: 'The document upload could not be completed. Check your connection and try again.' });
    } finally {
      setUploading(false);
    }
    if (saved) {
      setMessage({ tone: 'success', text: 'Document uploaded.' });
      await onChanged();
    }
  }

  async function submitForReview() {
    setMessage(null);
    const res = await run(
      'company_submit_verification',
      { p_org: orgId },
      'We could not submit your request.',
    );
    if (!res.ok) {
      setMessage({ tone: 'error', text: res.message });
      return;
    }
    await onChanged();
  }

  if (awaiting) {
    return (
      <Card title="Your business is being reviewed">
        <div className="state-block" style={{ border: 'none', padding: '1rem 0' }}>
          <span className="state-icon" aria-hidden="true">
            <IconShield />
          </span>
          <p className="state-title">{onboarding.org_name} is with the Hiriza review team</p>
          <p className="state-text">
            We check every employer before they can reach candidates. You submitted this on{' '}
            {formatDate(onboarding.submitted_at)}. You will get a notification as soon as it is
            decided, and you do not need to do anything in the meantime.
          </p>
        </div>
        <div className="banner banner-info mt-2">
          <span className="banner-grow">
            Signing in will keep bringing you here until the review is finished. That is deliberate:
            an unapproved account cannot post a job or see a candidate.
          </span>
        </div>
      </Card>
    );
  }

  return (
    <div className="stack">
      {rejected && (
        <Flash tone="error">
          <strong className="block">Your verification request was not approved.</strong>
          {onboarding.verification_note || 'Review your details and submit again.'}
        </Flash>
      )}

      <Card title={`Verify ${onboarding.org_name ?? 'your organization'}`}>
        <p className="text-sm text-muted">
          Hiriza verifies every employer so candidates are not exposed to fraudulent job adverts.
          Your website and business registration number are required. Supporting documents are optional for the MVP and can help the review team.
        </p>

        <ol className="steps mt-5">
          <Step done={Boolean(onboarding.has_website)} n={1} title="A company website">
            The address candidates would recognise.
          </Step>
          <Step done={Boolean(onboarding.has_registration_number)} n={2} title="Your business registration number">
            Seen only by the review team.
          </Step>
          <Step done={(onboarding.document_count ?? 0) > 0} n={3} title="Optional supporting document">
            A registration certificate, tax document or proof of domain ownership can help, but is not required to submit.
          </Step>
        </ol>

        {message && (
          <div className="mt-5">
            <Flash tone={message.tone} onDismiss={() => setMessage(null)}>
              {message.text}
            </Flash>
          </div>
        )}

        {(!onboarding.has_registration_number || !onboarding.has_website || rejected) && (
          <Form onSubmit={saveDetails} className="stack mt-5">
            <FormGrid>
              <FormRow
                label="Company website"
                htmlFor="v-website"
                required
                error={errors.websiteUrl}
              >
                <input
                  id="v-website"
                  className="input"
                  placeholder="https://"
                  value={details.websiteUrl}
                  onChange={(e) => setDetails((d) => ({ ...d, websiteUrl: e.target.value }))}
                />
              </FormRow>
              <FormRow
                label="Business registration number"
                htmlFor="v-reg"
                required
                error={errors.registrationNumber}
              >
                <input
                  id="v-reg"
                  className="input"
                  value={details.registrationNumber}
                  onChange={(e) => setDetails((d) => ({ ...d, registrationNumber: e.target.value }))}
                />
              </FormRow>
              <FormRow label="Tax identifier" htmlFor="v-tax" hint="Optional" error={errors.taxId}>
                <input
                  id="v-tax"
                  className="input"
                  value={details.taxId}
                  onChange={(e) => setDetails((d) => ({ ...d, taxId: e.target.value }))}
                />
              </FormRow>
            </FormGrid>
            <div className="row justify-end">
              <button className="btn-secondary btn-sm" disabled={busy}>
                {busy ? 'Saving…' : 'Save details'}
              </button>
            </div>
          </Form>
        )}

        <div className="mt-6 rounded-xl border border-line p-4">
          <p className="text-sm font-semibold">Business documents</p>
          <p className="muted-sm mt-1">
            PDF, JPG or PNG, up to 10 MB. Stored privately and visible only to the Hiriza review
            team and your own owners and admins.
          </p>
          <p className="muted-sm mt-2">
            {(onboarding.document_count ?? 0) > 0 ? (
              <Chip tone="good" dot>
                {onboarding.document_count} uploaded
              </Chip>
            ) : (
              <Chip tone="warn">None uploaded yet</Chip>
            )}
          </p>
          <div className="mt-3 grid gap-2 sm:grid-cols-3">
            {(
              [
                ['registration_certificate', 'Registration certificate'],
                ['tax_document', 'Tax document'],
                ['domain_proof', 'Proof of domain'],
              ] as const
            ).map(([kind, label]) => (
              <label key={kind} className="btn-secondary btn-sm cursor-pointer justify-center">
                <input
                  type="file"
                  className="sr-only"
                  accept="application/pdf,image/jpeg,image/png"
                  disabled={uploading}
                  onChange={(e) => {
                    const f = e.target.files?.[0];
                    e.target.value = '';
                    if (f) void upload(f, kind);
                  }}
                />
                {uploading ? 'Uploading…' : label}
              </label>
            ))}
          </div>
        </div>

        <div className="row mt-6 justify-end">
          <button className="btn-primary" disabled={busy || !ready} onClick={() => void submitForReview()}>
            {busy ? 'Submitting…' : 'Submit for review'}
          </button>
        </div>
        {!ready && (
          <p className="muted-sm mt-2 text-right">
            Add the company website and registration number. Documents are optional.
          </p>
        )}
      </Card>

      <Card title="What you can do before approval">
        <ul className="stack-sm text-sm">
          {[
            ['Draft vacancies', 'Write and save as many as you like. Publishing needs approval.'],
            ['Build your team', 'Invite colleagues and set their roles now.'],
            ['Complete your company profile', 'The page candidates see alongside your adverts.'],
          ].map(([title, text]) => (
            <li key={title} className="row items-start gap-2">
              <span className="text-success" aria-hidden="true">
                <IconCheck />
              </span>
              <span>
                <strong>{title}.</strong> <span className="text-muted">{text}</span>
              </span>
            </li>
          ))}
        </ul>
      </Card>
    </div>
  );
}

function Step({
  n,
  title,
  done,
  children,
}: {
  n: number;
  title: string;
  done: boolean;
  children: React.ReactNode;
}) {
  return (
    <li className="step-row" data-done={done} data-current={!done}>
      <span className="step-dot" aria-hidden="true">
        {done ? <IconCheck /> : n}
      </span>
      <span>
        <strong className="text-sm">
          {title} {done && <span className="sr-only">(done)</span>}
        </strong>
        <span className="muted-sm block">{children}</span>
      </span>
    </li>
  );
}
