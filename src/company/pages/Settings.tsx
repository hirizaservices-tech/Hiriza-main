import { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { useAuth } from '../../auth/AuthProvider';
import { useCompany } from '../CompanyProvider';
import { invalidateRpcCache, useRpcAction, useRpcQuery } from '../useRpc';
import { supabase } from '../../lib/supabase';
import { MyDetails } from './CompanyProfile';
import { ChangePasswordPanel } from '../../components/ChangePasswordPanel';
import {
  Card,
  Chip,
  EmptyState,
  ErrorState,
  Flash,
  FormRow,
  Loading,
  PageHeader,
  Tabs,
  VerificationChip,
  formatDateTime,
  relativeTime,
} from '../components/kit';
import { describeAction } from './Dashboard';
import { ORG_ROLE_DESCRIPTION, ORG_ROLE_LABEL, type AuditLogRow } from '../../types/domain';
import { capabilitiesOf } from '../../lib/permissions';

type Tab = 'account' | 'security' | 'preferences' | 'notifications' | 'integrations' | 'requests' | 'activity' | 'organization';
type FlashMsg = { tone: 'success' | 'error'; text: string };

/**
 * Settings: the person's own account, their security, and the organization's
 * audit trail.
 *
 * The audit trail is restricted to owners and company admins by
 * company_audit_log(), and it only ever contains rows tagged with this
 * organization's id, so one company can never read another's history.
 */
export default function Settings() {
  const { email, fullName, signOut } = useAuth();
  const { org, role, can } = useCompany();
  const [tab, setTab] = useState<Tab>('account');
  const [flash, setFlash] = useState<FlashMsg | null>(null);

  const audit = useRpcQuery<AuditLogRow[]>(
    'company_audit_log',
    { p_org: org?.org_id, p_limit: 200 },
    { skip: !org || !can('audit.view') || tab !== 'activity' },
  );

  return (
    <div className="stack-lg">
      <PageHeader title="Settings" subtitle="Your account, your security, and your organization's record of activity." />

      <Tabs
        label="Settings sections"
        active={tab}
        onChange={setTab}
        tabs={[
          { key: 'account', label: 'Account' },
          { key: 'security', label: 'Security' },
          { key: 'preferences', label: 'Preferences & privacy' },
          { key: 'notifications', label: 'Notifications' },
          ...(can('org.settings') ? ([{ key: 'integrations' as Tab, label: 'Integrations' }]) : []),
          { key: 'requests', label: 'Requests' },
          { key: 'organization', label: 'Organization' },
          ...(can('audit.view') ? ([{ key: 'activity' as Tab, label: 'Activity log' }]) : []),
        ]}
      />

      {flash && <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>{flash.text}</Flash>}

      {tab === 'preferences' && org && <PreferencesPanel orgId={org.org_id} onFlash={setFlash} />}
      {tab === 'notifications' && <NotificationsPanel onFlash={setFlash} />}
      {tab === 'requests' && org && <RequestsPanel orgId={org.org_id} onFlash={setFlash} />}
      {tab === 'integrations' && org && can('org.settings') && <IntegrationsPanel orgId={org.org_id} onFlash={setFlash} />}

      {tab === 'account' && (
        <div className="stack">
          <AccountOverview />
          {org && <MyDetails orgId={org.org_id} onFlash={setFlash} />}
          <Card title="Your account">
            <dl className="grid gap-4 sm:grid-cols-2">
              <Row label="Name" value={fullName} />
              <Row label="Email" value={email} />
              <Row label="Organization" value={org?.name} />
              <Row label="Your role" value={role ? ORG_ROLE_LABEL[role] : undefined} />
            </dl>
            {role && (
              <div className="mt-5 rounded-xl border border-line bg-mist p-4">
                <p className="text-sm font-semibold">{ORG_ROLE_LABEL[role]}</p>
                <p className="muted-sm mt-1">{ORG_ROLE_DESCRIPTION[role]}</p>
                <div className="row mt-2">
                  {capabilitiesOf(role).map((c) => (
                    <Chip key={c} tone="neutral">
                      {c}
                    </Chip>
                  ))}
                </div>
                <p className="muted-sm mt-3">
                  Only an owner or company admin can change your role. These limits are enforced by
                  the database, so they hold even outside this interface.
                </p>
              </div>
            )}
          </Card>

          <Card title="Membership">
            <p className="text-sm text-muted">
              Your account belongs to {org?.name ?? 'your organization'}. Everything you did stays in
              the organization's record if you leave.
            </p>
            <div className="row mt-4">
              {can('org.members') && (
                <Link className="btn-secondary btn-sm" to="/company/team">
                  Manage the team
                </Link>
              )}
              {org && role !== 'owner' && <LeaveButton orgId={org.org_id} orgName={org.name} onFlash={setFlash} />}
            </div>
            {role === 'owner' && (
              <p className="muted-sm mt-2">As the owner, transfer ownership from the Team page before leaving.</p>
            )}
          </Card>

          <Card title="Sign out">
            <p className="text-sm text-muted">
              Signing out ends this session on this device only.
            </p>
            <button className="btn-secondary btn-sm mt-4" onClick={() => void signOut()}>
              Sign out
            </button>
          </Card>
        </div>
      )}

      {tab === 'security' && (
        <div className="stack">
          <ChangePasswordPanel />
          <SignOutEverywhere onFlash={setFlash} />
          <Card title="How your organization's data is protected">
            <ul className="stack-sm text-sm text-muted">
              {[
                'Every read and write is checked against your organization membership inside the database, not just in this interface.',
                'One organization can never read another organization’s vacancies, applicants, messages, shortlists or activity.',
                'Candidate resumes can only be opened when the candidate applied to you, and every single access is recorded where the candidate can see it.',
                'Candidate contact details are released only once you shortlist an application; until then you reach candidates through Hiriza.',
                'Publishing a vacancy and searching candidates both require business verification, which only Hiriza can grant.',
              ].map((line) => (
                <li key={line} className="row items-start gap-2">
                  <span aria-hidden="true" className="text-success">
                    •
                  </span>
                  <span>{line}</span>
                </li>
              ))}
            </ul>
          </Card>
        </div>
      )}

      {tab === 'organization' && (
        <div className="stack">
          <Card title="Organization">
            <dl className="grid gap-4 sm:grid-cols-2">
              <Row label="Name" value={org?.name} />
              <Row label="Members" value={org?.member_count?.toString()} />
            </dl>
            <div className="row mt-4">
              {org && <VerificationChip status={org.verification_status} />}
            </div>
            <Link className="btn-secondary btn-sm mt-4" to="/company/profile">
              Edit the company profile
            </Link>
          </Card>

          {can('org.delete') && (
            <Card title="Deleting this organization">
              <p className="text-sm text-muted">
                Deleting an organization would remove its vacancies, applications, interviews and
                messages, and would affect every candidate who has applied to you. Because that
                reaches well beyond your own account, it is handled by the Hiriza team rather than
                by a button here. Contact them and they will walk through it with you.
              </p>
            </Card>
          )}
        </div>
      )}

      {tab === 'activity' && (
        <Card title="Activity log" action={<span className="muted-sm">Last 200 actions</span>}>
          <p className="muted-sm">
            Every sensitive action taken for this organization: vacancy changes, pipeline moves,
            interviews, team changes and resume access. Owners and company admins can read it.
          </p>
          {audit.loading && !audit.data ? (
            <div className="mt-4">
              <Loading label="Loading the activity log" rows={4} />
            </div>
          ) : audit.error ? (
            <div className="mt-4">
              <ErrorState message={audit.error} onRetry={audit.reload} />
            </div>
          ) : (audit.data ?? []).length === 0 ? (
            <div className="mt-4">
              <EmptyState title="Nothing recorded yet" text="Actions appear here as your team works." />
            </div>
          ) : (
            <div className="table-wrap mt-4" style={{ border: 'none' }}>
              <table className="dtable">
                <caption className="sr-only">Activity log</caption>
                <thead>
                  <tr>
                    <th scope="col">When</th>
                    <th scope="col">Who</th>
                    <th scope="col">What</th>
                  </tr>
                </thead>
                <tbody>
                  {(audit.data ?? []).map((l) => (
                    <tr key={l.log_id}>
                      <td style={{ whiteSpace: 'nowrap' }} title={formatDateTime(l.created_at)}>
                        {relativeTime(l.created_at)}
                      </td>
                      <td className="max-w-[12rem]">
                        <span className="block truncate">{l.actor_name ?? 'Unknown'}</span>
                        <span className="muted-sm block truncate">{l.actor_email ?? ''}</span>
                      </td>
                      <td>
                        <span className="block">{describeAction(l.action)}</span>
                        {l.entity_type && (
                          <span className="muted-sm block">
                            {l.entity_type}
                            {l.entity_id ? ` ${String(l.entity_id).slice(0, 8)}` : ''}
                          </span>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </Card>
      )}
    </div>
  );
}

function Row({ label, value }: { label: string; value?: string | null }) {
  return (
    <div>
      <dt className="tile-label">{label}</dt>
      <dd className="mt-0.5 text-sm">{value || '—'}</dd>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Account
// ---------------------------------------------------------------------------
interface AccountOverviewData {
  full_name: string | null;
  email: string | null;
  account_status: string;
  created_at: string;
  email_confirmed: boolean;
  last_sign_in_at: string | null;
  memberships: { org_id: string; name: string; role: keyof typeof ORG_ROLE_LABEL; status: string }[];
}

function AccountOverview() {
  const q = useRpcQuery<AccountOverviewData>('my_account_overview', {});
  const d = q.data;
  return (
    <Card title="Account information">
      {q.loading && !d ? (
        <Loading rows={2} label="Loading your account" />
      ) : q.error ? (
        <ErrorState message={q.error} onRetry={q.reload} />
      ) : d ? (
        <dl className="grid gap-4 sm:grid-cols-2">
          <Row label="Email" value={d.email} />
          <Row label="Email confirmed" value={d.email_confirmed ? 'Yes' : 'Not yet'} />
          <Row label="Account status" value={d.account_status} />
          <Row label="Member since" value={formatDateTime(d.created_at)} />
          <Row label="Last sign-in" value={d.last_sign_in_at ? formatDateTime(d.last_sign_in_at) : null} />
          <Row
            label="Organizations"
            value={d.memberships.map((m) => `${m.name} (${ORG_ROLE_LABEL[m.role]}${m.status !== 'active' ? `, ${m.status}` : ''})`).join(', ')}
          />
        </dl>
      ) : null}
    </Card>
  );
}

function LeaveButton({ orgId, orgName, onFlash }: { orgId: string; orgName: string; onFlash: (f: FlashMsg) => void }) {
  const { run, busy } = useRpcAction();
  const { refresh } = useCompany();
  const navigate = useNavigate();
  const [confirming, setConfirming] = useState(false);
  if (!confirming) {
    return (
      <button className="btn-quiet btn-sm" onClick={() => setConfirming(true)}>
        Leave {orgName}
      </button>
    );
  }
  return (
    <span className="row">
      <span className="muted-sm">You will lose access straight away.</span>
      <button className="btn-quiet btn-sm" disabled={busy} onClick={() => setConfirming(false)}>Keep access</button>
      <button
        className="btn-danger btn btn-sm"
        disabled={busy}
        onClick={async () => {
          const res = await run('org_leave_organization', { p_org: orgId }, 'We could not remove you from the team.');
          if (!res.ok) {
            onFlash({ tone: 'error', text: res.message });
            return;
          }
          await refresh();
          navigate('/company');
        }}
      >
        Leave
      </button>
    </span>
  );
}

function SignOutEverywhere({ onFlash }: { onFlash: (f: FlashMsg) => void }) {
  const [busy, setBusy] = useState(false);
  return (
    <Card title="Sessions">
      <p className="text-sm text-muted">
        Signed in on a shared or lost device? This signs you out on every device, including this one.
      </p>
      <button
        className="btn-secondary btn-sm mt-4"
        disabled={busy || !supabase}
        onClick={async () => {
          if (!supabase) return;
          setBusy(true);
          const { error } = await supabase.auth.signOut({ scope: 'global' });
          setBusy(false);
          if (error) onFlash({ tone: 'error', text: 'We could not sign you out everywhere. Try again.' });
        }}
      >
        {busy ? 'Signing out…' : 'Sign out everywhere'}
      </button>
    </Card>
  );
}

// ---------------------------------------------------------------------------
// Organization preferences and privacy (company_get_settings / company_update_settings)
// ---------------------------------------------------------------------------
interface OrgSettings {
  timezone: string;
  default_salary_currency: string;
  default_salary_public: boolean;
  default_interview_minutes: number;
  show_company_size: boolean;
  show_office_locations: boolean;
  show_website: boolean;
  can_edit: boolean;
  updated_at: string | null;
}

const TIMEZONES = [
  'Asia/Kolkata', 'UTC', 'Asia/Dubai', 'Asia/Singapore', 'Asia/Tokyo', 'Europe/London', 'Europe/Berlin',
  'America/New_York', 'America/Chicago', 'America/Los_Angeles', 'Australia/Sydney',
];

function PreferencesPanel({ orgId, onFlash }: { orgId: string; onFlash: (f: FlashMsg) => void }) {
  const q = useRpcQuery<OrgSettings>('company_get_settings', { p_org: orgId }, { cacheTtlMs: 60_000 });
  const { run, busy } = useRpcAction();
  const [form, setForm] = useState<OrgSettings | null>(null);
  useEffect(() => {
    if (q.data) setForm(q.data);
  }, [q.data]);

  if (q.loading && !form) return <Loading rows={3} label="Loading settings" />;
  if (q.error) return <ErrorState message={q.error} onRetry={q.reload} />;
  if (!form) return null;
  const ro = !form.can_edit;
  const set = <K extends keyof OrgSettings>(k: K, v: OrgSettings[K]) => setForm({ ...form, [k]: v });

  async function save() {
    if (!form) return;
    const patch = {
      timezone: form.timezone,
      default_salary_currency: form.default_salary_currency,
      default_salary_public: form.default_salary_public,
      default_interview_minutes: Number(form.default_interview_minutes),
      show_company_size: form.show_company_size,
      show_office_locations: form.show_office_locations,
      show_website: form.show_website,
    };
    const previous = q.data;
    q.setData((current) => current ? { ...current, ...patch } : current);
    const res = await run('company_update_settings', { p_org: orgId, p_patch: patch }, 'We could not save the settings.');
    if (!res.ok) {
      q.setData(previous);
      if (previous) setForm(previous);
      onFlash({ tone: 'error', text: res.message });
      return;
    }
    // Invalidate all cached copies after the server accepted the edit.
    invalidateRpcCache('company_get_settings', { p_org: orgId });
    onFlash({ tone: 'success', text: 'Settings saved.' });
    q.reload();
  }

  const toggle = (k: 'default_salary_public' | 'show_company_size' | 'show_office_locations' | 'show_website', label: string, hint: string) => (
    <label className="row items-start gap-3 text-sm">
      <input type="checkbox" checked={form[k]} disabled={ro} onChange={(e) => set(k, e.target.checked)} />
      <span>
        <strong className="block">{label}</strong>
        <span className="muted-sm">{hint}</span>
      </span>
    </label>
  );

  return (
    <div className="stack">
      {ro && <Flash tone="info">Only the owner or a company admin can change these settings.</Flash>}
      <Card title="Account preferences">
        <div className="grid gap-4 sm:grid-cols-2">
          <FormRow label="Time zone" htmlFor="set-tz" hint="Times in emails Hiriza sends your team use this zone.">
            <select id="set-tz" className="input" disabled={ro} value={form.timezone} onChange={(e) => set('timezone', e.target.value)}>
              {(TIMEZONES.includes(form.timezone) ? TIMEZONES : [form.timezone, ...TIMEZONES]).map((t) => (
                <option key={t} value={t}>{t}</option>
              ))}
            </select>
          </FormRow>
          <FormRow label="Default salary currency" htmlFor="set-cur" hint="Three letters, for example INR or USD.">
            <input id="set-cur" className="input" maxLength={3} disabled={ro} value={form.default_salary_currency}
              onChange={(e) => set('default_salary_currency', e.target.value.toUpperCase())} />
          </FormRow>
          <FormRow label="Default interview length (minutes)" htmlFor="set-min">
            <input id="set-min" type="number" min={10} max={480} className="input" disabled={ro}
              value={form.default_interview_minutes}
              onChange={(e) => set('default_interview_minutes', Number(e.target.value))} />
          </FormRow>
        </div>
        <div className="mt-4">
          {toggle('default_salary_public', 'Show salary on new vacancies by default', 'Each vacancy can still override this.')}
        </div>
      </Card>
      <Card title="Privacy controls">
        <p className="muted-sm mb-3">What candidates see about your organization on vacancy pages. Your team always sees everything.</p>
        <div className="stack-sm">
          {toggle('show_company_size', 'Show company size', 'The headcount band from your company profile.')}
          {toggle('show_office_locations', 'Show office locations', 'The offices listed on your company profile.')}
          {toggle('show_website', 'Show website', 'A link to your website.')}
        </div>
      </Card>
      {!ro && (
        <div className="row justify-end">
          <button className="btn-primary btn btn-sm" disabled={busy} onClick={() => void save()}>
            {busy ? 'Saving…' : 'Save settings'}
          </button>
        </div>
      )}
      <p className="muted-sm">Billing and subscriptions are not part of this release.</p>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Notification preferences (personal, across every organization)
// ---------------------------------------------------------------------------
interface PrefRow { category: string; in_app: boolean; email: boolean; locked: boolean }
const CATEGORY_LABEL: Record<string, string> = {
  applications: 'Applications', interviews: 'Interviews', messages: 'Messages', jobs: 'Vacancies and moderation',
  team: 'Team invitations', verification: 'Business verification', other: 'Everything else',
  security: 'Security alerts', account: 'Account requests',
};

function NotificationsPanel({ onFlash }: { onFlash: (f: FlashMsg) => void }) {
  const q = useRpcQuery<PrefRow[]>('my_notification_preferences', {});
  const { run, busy } = useRpcAction();
  async function change(row: PrefRow, inApp: boolean, email: boolean) {
    const previous = q.data ?? [];
    q.setData((current) => (current ?? []).map((item) =>
      item.category === row.category ? { ...item, in_app: inApp, email } : item,
    ));
    const res = await run('set_my_notification_preference', { p_category: row.category, p_in_app: inApp, p_email: email },
      'We could not save that preference.');
    if (!res.ok) {
      q.setData(previous);
      onFlash({ tone: 'error', text: res.message });
      return;
    }
    q.reload();
  }
  if (q.loading && !q.data) return <Loading rows={4} label="Loading preferences" />;
  if (q.error) return <ErrorState message={q.error} onRetry={q.reload} />;
  return (
    <Card title="Notification preferences">
      <p className="muted-sm">These are yours alone and apply in every organization you belong to.</p>
      <div className="table-wrap mt-4" style={{ border: 'none' }}>
        <table className="dtable">
          <thead>
            <tr><th scope="col">Topic</th><th scope="col">In the app</th><th scope="col">Email</th></tr>
          </thead>
          <tbody>
            {(q.data ?? []).map((r) => (
              <tr key={r.category}>
                <td>
                  {CATEGORY_LABEL[r.category] ?? r.category}
                  {r.locked && <span className="muted-sm block">Always on</span>}
                </td>
                <td>
                  <input type="checkbox" aria-label={`${CATEGORY_LABEL[r.category]} in the app`} checked={r.in_app}
                    disabled={busy || r.locked} onChange={(e) => void change(r, e.target.checked, r.email)} />
                </td>
                <td>
                  <input type="checkbox" aria-label={`${CATEGORY_LABEL[r.category]} by email`} checked={r.email}
                    disabled={busy || r.locked} onChange={(e) => void change(r, r.in_app, e.target.checked)} />
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </Card>
  );
}

// ---------------------------------------------------------------------------
// Account requests
// ---------------------------------------------------------------------------
interface RequestRow {
  request_id: string; kind: string; label: string; details: string; status: string;
  admin_note: string | null; requested_by_name: string | null; mine: boolean; created_at: string;
}
const REQUEST_KINDS: { kind: string; label: string; capability?: 'org.delete' | 'org.settings' }[] = [
  { kind: 'change_legal_name', label: 'Correct the verified legal name', capability: 'org.settings' },
  { kind: 'data_export', label: "Export the organization's data", capability: 'org.settings' },
  { kind: 'delete_organization', label: 'Delete the organization', capability: 'org.delete' },
  { kind: 'ownership_recovery', label: 'Recover ownership (the owner is unreachable)' },
  { kind: 'close_my_account', label: 'Close my account' },
  { kind: 'other', label: 'Something else' },
];

function RequestsPanel({ orgId, onFlash }: { orgId: string; onFlash: (f: FlashMsg) => void }) {
  const { can, role } = useCompany();
  const q = useRpcQuery<RequestRow[]>('company_list_account_requests', { p_org: orgId });
  const { run, busy } = useRpcAction();
  const kinds = REQUEST_KINDS.filter((k) => (!k.capability || can(k.capability)) && !(k.kind === 'ownership_recovery' && role === 'owner'));
  const [kind, setKind] = useState(kinds[0]?.kind ?? 'other');
  const [details, setDetails] = useState('');

  async function submit() {
    const res = await run('company_create_account_request', { p_org: orgId, p_kind: kind, p_details: details },
      'We could not send that request.');
    if (!res.ok) {
      onFlash({ tone: 'error', text: res.message });
      return;
    }
    setDetails('');
    onFlash({ tone: 'success', text: 'Request sent. Hiriza will reply here and by notification.' });
    q.reload();
  }
  async function cancel(id: string) {
    const res = await run('company_cancel_account_request', { p_request: id }, 'We could not cancel that request.');
    if (!res.ok) onFlash({ tone: 'error', text: res.message });
    q.reload();
  }

  return (
    <div className="stack">
      <Card title="Ask Hiriza">
        <p className="muted-sm">For changes that reach beyond your own account. A Hiriza administrator handles each one.</p>
        <div className="stack-sm mt-3">
          <FormRow label="What do you need?" htmlFor="req-kind">
            <select id="req-kind" className="input" value={kind} onChange={(e) => setKind(e.target.value)}>
              {kinds.map((k) => <option key={k.kind} value={k.kind}>{k.label}</option>)}
            </select>
          </FormRow>
          <FormRow label="Details" htmlFor="req-details" hint="At least a sentence. Do not include passwords.">
            <textarea id="req-details" className="input" rows={3} maxLength={2000} value={details}
              onChange={(e) => setDetails(e.target.value)} />
          </FormRow>
          <div className="row justify-end">
            <button className="btn-primary btn btn-sm" disabled={busy || details.trim().length < 10} onClick={() => void submit()}>
              Send request
            </button>
          </div>
        </div>
      </Card>
      <Card title="Requests">
        {q.loading && !q.data ? (
          <Loading rows={2} label="Loading requests" />
        ) : q.error ? (
          <ErrorState message={q.error} onRetry={q.reload} />
        ) : (q.data ?? []).length === 0 ? (
          <EmptyState title="No requests" text="Requests you or your team send appear here." />
        ) : (
          <ul className="stack-sm">
            {(q.data ?? []).map((r) => (
              <li key={r.request_id} className="rounded-xl border border-line p-3 text-sm">
                <span className="row justify-between gap-2">
                  <strong>{r.label}</strong>
                  <Chip tone={r.status === 'resolved' ? 'good' : r.status === 'declined' ? 'neutral' : r.status === 'cancelled' ? 'neutral' : 'warn'}>
                    {r.status.replace('_', ' ')}
                  </Chip>
                </span>
                <span className="muted-sm block">
                  {r.mine ? 'You' : r.requested_by_name ?? 'A team member'} · {relativeTime(r.created_at)}
                </span>
                <p className="mt-1 whitespace-pre-wrap">{r.details}</p>
                {r.admin_note && <p className="mt-1 text-muted">Hiriza: {r.admin_note}</p>}
                {r.mine && (r.status === 'open' || r.status === 'in_progress') && (
                  <button className="btn-quiet btn-sm mt-2" disabled={busy} onClick={() => void cancel(r.request_id)}>Cancel request</button>
                )}
              </li>
            ))}
          </ul>
        )}
      </Card>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Integrations: Slack, Microsoft Teams and signed webhooks (migration 0027)
// ---------------------------------------------------------------------------
type WebhookChannel = 'slack' | 'teams' | 'generic';
interface WebhookRow {
  webhook_id: string; channel: WebhookChannel; label: string; url_hint: string; events: string[];
  active: boolean; created_at: string; last_success_at: string | null; last_failure_at: string | null;
  last_error: string | null; consecutive_failures: number; pending: number;
}
const CHANNEL_LABEL: Record<WebhookChannel, string> = {
  slack: 'Slack', teams: 'Microsoft Teams', generic: 'Webhook (other apps, WhatsApp via a provider)',
};
const CHANNEL_HINT: Record<WebhookChannel, string> = {
  slack: 'In Slack, add the "Incoming Webhooks" app to a channel and copy its URL (https://hooks.slack.com/services/…).',
  teams: 'In the Teams channel, add the workflow "Post to a channel when a webhook request is received" and copy its URL.',
  generic: 'Any https address with a domain name. Requests are signed; you will see the signing secret once.',
};
const EVENT_LABEL: Record<string, string> = {
  application_received: 'New application',
  interview_response: 'Candidate replied to an interview',
  job_submitted: 'Vacancy submitted for review',
  job_approved: 'Vacancy approved',
  job_rejected: 'Vacancy needs changes',
  job_expiring: 'Vacancy expiring soon',
  job_expired: 'Vacancy expired',
  job_closed: 'Vacancy closed',
  verification_decided: 'Business verification decided',
};
const ALL_EVENTS = Object.keys(EVENT_LABEL);

function IntegrationsPanel({ orgId, onFlash }: { orgId: string; onFlash: (f: FlashMsg) => void }) {
  const q = useRpcQuery<WebhookRow[]>('company_list_webhooks', { p_org: orgId });
  const { run, busy } = useRpcAction();
  const [channel, setChannel] = useState<WebhookChannel>('slack');
  const [label, setLabel] = useState('');
  const [url, setUrl] = useState('');
  const [events, setEvents] = useState<string[]>(['application_received', 'interview_response']);
  const [secret, setSecret] = useState<string | null>(null);

  async function add() {
    const res = await run<{ webhook_id: string; secret: string | null }>(
      'company_save_webhook',
      { p_org: orgId, p_id: null, p_channel: channel, p_label: label, p_url: url, p_events: events, p_active: true },
      'We could not add that destination.',
    );
    if (!res.ok) {
      onFlash({ tone: 'error', text: res.message });
      return;
    }
    setUrl('');
    setLabel('');
    setSecret(res.data?.secret ?? null);
    onFlash({ tone: 'success', text: 'Connected. Send a test message to check it.' });
    q.reload();
  }

  async function act(fn: string, args: Record<string, unknown>, ok: string, fail: string) {
    const res = await run<unknown>(fn, args, fail);
    if (!res.ok) onFlash({ tone: 'error', text: res.message });
    else onFlash({ tone: 'success', text: ok });
    q.reload();
    return res;
  }

  async function toggleWebhook(webhook: WebhookRow) {
    const previous = q.data ?? [];
    const nextActive = !webhook.active;
    q.setData((current) => (current ?? []).map((item) =>
      item.webhook_id === webhook.webhook_id ? { ...item, active: nextActive } : item,
    ));
    const res = await run('company_save_webhook', {
      p_org: orgId,
      p_id: webhook.webhook_id,
      p_channel: webhook.channel,
      p_label: webhook.label,
      p_url: null,
      p_events: webhook.events,
      p_active: nextActive,
    }, 'We could not change that destination.');
    if (!res.ok) {
      q.setData(previous);
      onFlash({ tone: 'error', text: res.message });
      return;
    }
    onFlash({ tone: 'success', text: nextActive ? 'Turned back on.' : 'Paused.' });
    q.reload();
  }

  const rows = q.data ?? [];
  return (
    <div className="stack">
      <Card title="Send Hiriza updates to your team's chat">
        <p className="muted-sm">
          Messages say what happened, for which vacancy, with a link into Hiriza. They never include a candidate's
          name, contact details, resume or answers, because chat channels are often wider than the hiring team.
        </p>
        <div className="stack-sm mt-4">
          <FormRow label="Where to" htmlFor="wh-channel" hint={CHANNEL_HINT[channel]}>
            <select id="wh-channel" className="input" value={channel} onChange={(e) => setChannel(e.target.value as WebhookChannel)}>
              {(Object.keys(CHANNEL_LABEL) as WebhookChannel[]).map((c) => <option key={c} value={c}>{CHANNEL_LABEL[c]}</option>)}
            </select>
          </FormRow>
          <FormRow label="Name" htmlFor="wh-label" hint="For your own reference, e.g. #hiring.">
            <input id="wh-label" className="input" maxLength={80} value={label} onChange={(e) => setLabel(e.target.value)} />
          </FormRow>
          <FormRow label="Webhook URL" htmlFor="wh-url" hint="Treat it like a password: anyone with it can post to the channel.">
            <input id="wh-url" className="input" type="url" autoComplete="off" value={url} onChange={(e) => setUrl(e.target.value)} />
          </FormRow>
          <fieldset>
            <legend className="text-sm font-semibold">Send these events</legend>
            <div className="mt-1 grid gap-1 sm:grid-cols-2">
              {ALL_EVENTS.map((ev) => (
                <label key={ev} className="row cursor-pointer text-sm">
                  <input type="checkbox" checked={events.includes(ev)}
                    onChange={(e) => setEvents(e.target.checked ? [...events, ev] : events.filter((x) => x !== ev))} />
                  {EVENT_LABEL[ev]}
                </label>
              ))}
            </div>
          </fieldset>
          <div className="row justify-end">
            <button className="btn-primary btn btn-sm" disabled={busy || !label.trim() || !url.trim() || events.length === 0}
              onClick={() => void add()}>
              Connect
            </button>
          </div>
        </div>
      </Card>

      {secret && (
        <Flash tone="info" onDismiss={() => setSecret(null)}>
          Signing secret (shown once, copy it now): <code className="break-all">{secret}</code>. Your receiver checks the
          X-Hiriza-Signature header with it.
        </Flash>
      )}

      <Card title="Connected destinations">
        {q.loading && !q.data ? (
          <Loading rows={2} label="Loading destinations" />
        ) : q.error ? (
          <ErrorState message={q.error} onRetry={q.reload} />
        ) : rows.length === 0 ? (
          <EmptyState title="Nothing connected" text="Connect Slack, Teams or a webhook above." />
        ) : (
          <ul className="stack-sm">
            {rows.map((w) => (
              <li key={w.webhook_id} className="rounded-xl border border-line p-3 text-sm">
                <span className="row justify-between gap-2">
                  <strong>{w.label} · {CHANNEL_LABEL[w.channel].split(' (')[0]}</strong>
                  <Chip tone={w.active ? 'good' : 'warn'}>{w.active ? 'On' : 'Paused'}</Chip>
                </span>
                <span className="muted-sm block">
                  {w.url_hint} · {w.events.map((e) => EVENT_LABEL[e] ?? e).join(', ')}
                </span>
                <span className="muted-sm block">
                  {w.last_success_at ? `Last delivered ${relativeTime(w.last_success_at)}` : 'Nothing delivered yet'}
                  {w.pending > 0 ? ` · ${w.pending} waiting` : ''}
                </span>
                {w.last_error && (
                  <span className="block text-sm text-danger">
                    Last problem{w.last_failure_at ? ` ${relativeTime(w.last_failure_at)}` : ''}: {w.last_error}
                    {!w.active && w.consecutive_failures >= 10 ? ' (paused after 10 failed deliveries)' : ''}
                  </span>
                )}
                <div className="row mt-2 justify-end">
                  <button className="btn-secondary btn-sm" disabled={busy}
                    onClick={() => void act('company_test_webhook', { p_id: w.webhook_id },
                      'Test message queued. It should arrive within a minute or two.', 'We could not send a test.')}>
                    Send test
                  </button>
                  <button className="btn-secondary btn-sm" disabled={busy}
                    onClick={() => void toggleWebhook(w)}>
                    {w.active ? 'Pause' : 'Turn on'}
                  </button>
                  {w.channel === 'generic' && (
                    <button className="btn-secondary btn-sm" disabled={busy}
                      onClick={async () => {
                        const res = await run<string>('company_rotate_webhook_secret', { p_id: w.webhook_id },
                          'We could not create a new secret.');
                        if (!res.ok) onFlash({ tone: 'error', text: res.message });
                        else setSecret(res.data ?? null);
                      }}>
                      New secret
                    </button>
                  )}
                  <button className="btn-quiet btn-sm" disabled={busy}
                    onClick={() => void act('company_delete_webhook', { p_id: w.webhook_id }, 'Disconnected.',
                      'We could not remove that destination.')}>
                    Remove
                  </button>
                </div>
              </li>
            ))}
          </ul>
        )}
      </Card>
    </div>
  );
}
