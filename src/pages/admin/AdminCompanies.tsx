import { useEffect, useState } from 'react';
import { supabase } from '../../lib/supabase';
import { signedUrl, useRpcAction, useRpcQuery } from '../../company/useRpc';
import {
  Card,
  Chip,
  Dialog,
  EmptyState,
  ErrorState,
  Flash,
  Form,
  FormRow,
  IconBuilding,
  IconDoc,
  IconExternal,
  IconShield,
  Loading,
  Tabs,
  Tile,
  VerificationChip,
  formatDate,
  relativeTime,
} from '../../company/components/kit';
import type {
  Organization,
  AdminCompanyOverview,
  AdminOrganizationRow,
  OrgVerificationStatus,
} from '../../types/domain';

type Tab = 'pending' | 'verified' | 'rejected' | 'all';

/**
 * Business verification review.
 *
 * This is the step that actually grants company privileges on HIRIZA. Until an
 * administrator approves an organization here, its members can sign in and draft
 * things and reach nothing else: they cannot publish a vacancy or see a
 * candidate. admin_review_organization() performs the approval, activates the
 * team's accounts and writes an audit record in one transaction.
 */
export default function AdminCompanies() {
  const [tab, setTab] = useState<Tab>('pending');
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [reviewing, setReviewing] = useState<AdminOrganizationRow | null>(null);

  const statusFor: Record<Tab, OrgVerificationStatus | null> = {
    pending: 'pending',
    verified: 'verified',
    rejected: 'rejected',
    all: null,
  };

  const overview = useRpcQuery<AdminCompanyOverview>('admin_company_overview', {});
  const orgs = useRpcQuery<AdminOrganizationRow[]>('admin_list_organizations', {
    p_status: statusFor[tab],
  });

  const rows = orgs.data ?? [];
  const o = overview.data;

  return (
    <div className="stack-lg">
      <div>
        <h1 className="text-3xl font-bold">Companies</h1>
        <p className="mt-2 max-w-2xl text-muted">
          Review and approve employer organizations. Approval is what lets a company publish
          vacancies and search candidates, so it is the gate that protects candidates from
          fraudulent job adverts.
        </p>
      </div>

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      {o && (
        <div className="tile-grid">
          <Tile
            label="Awaiting review"
            value={o.organizations.pending}
            note="Submitted and waiting for a decision"
            accent="amber"
          />
          <Tile label="Verified" value={o.organizations.verified} note={`of ${o.organizations.total} organizations`} accent="success" />
          <Tile label="Published vacancies" value={o.jobs.published} note={`${o.jobs.total} in total`} />
          <Tile
            label="Discoverable candidates"
            value={o.discoverable_candidates}
            note="Consented and assessed"
            accent="violet"
          />
        </div>
      )}

      {o && (
        <Card title="Platform activity">
          <dl className="grid gap-4 sm:grid-cols-4">
            <Stat label="Applications" value={o.applications.total} />
            <Stat label="Hires" value={o.applications.hired} />
            <Stat label="Interviews" value={o.interviews} />
            <Stat label="Rejected businesses" value={o.organizations.rejected} />
          </dl>
        </Card>
      )}

      <Tabs
        label="Filter organizations"
        active={tab}
        onChange={setTab}
        tabs={[
          { key: 'pending', label: 'Awaiting review', count: o?.organizations.pending },
          { key: 'verified', label: 'Verified', count: o?.organizations.verified },
          { key: 'rejected', label: 'Rejected', count: o?.organizations.rejected },
          { key: 'all', label: 'All', count: o?.organizations.total },
        ]}
      />

      {orgs.loading && rows.length === 0 ? (
        <Loading label="Loading organizations" rows={3} />
      ) : orgs.error ? (
        <ErrorState message={orgs.error} onRetry={orgs.reload} />
      ) : rows.length === 0 ? (
        <EmptyState
          icon={<IconBuilding />}
          title={tab === 'pending' ? 'Nothing waiting for review' : 'No organizations here'}
          text={
            tab === 'pending'
              ? 'When a company submits its business documents for verification, it appears here.'
              : 'Try another tab.'
          }
        />
      ) : (
        <div className="stack-sm">
          {rows.map((org) => (
            <article key={org.org_id} className="listing">
              <div className="row justify-between gap-3">
                <div className="min-w-0">
                  <div className="row">
                    <h2 className="listing-title truncate-1">{org.name}</h2>
                    <VerificationChip status={org.verification_status} />
                  </div>
                  <p className="listing-meta">
                    {org.industry && <span>{org.industry}</span>}
                    <span>{org.member_count} member(s)</span>
                    <span>{org.document_count} document(s)</span>
                    <span>{org.job_count} vacancy/vacancies</span>
                  </p>
                  <p className="listing-meta">
                    <span>Owner: {org.owner_name || org.owner_email || 'unknown'}</span>
                    {org.owner_email && <span>{org.owner_email}</span>}
                  </p>
                  <p className="listing-meta">
                    {org.submitted_at ? (
                      <span>Submitted {relativeTime(org.submitted_at ?? '')}</span>
                    ) : (
                      <span>Created {relativeTime(org.created_at)}</span>
                    )}
                    {org.registration_number && <span>Reg: {org.registration_number}</span>}
                    {org.tax_id && <span>Tax: {org.tax_id}</span>}
                  </p>
                  {org.website_url && (
                    <a
                      className="mt-2 inline-flex items-center gap-1 text-sm text-brand underline"
                      href={org.website_url}
                      target="_blank"
                      rel="noopener noreferrer nofollow"
                    >
                      {org.website_url} <IconExternal />
                    </a>
                  )}
                  {org.verification_note && (
                    <p className="muted-sm mt-2">Note on file: {org.verification_note}</p>
                  )}
                </div>
              </div>

              <div className="row mt-3 justify-end border-t border-line pt-3">
                <button className="btn-primary btn btn-sm" onClick={() => setReviewing(org)}>
                  {org.verification_status === 'pending' ? 'Review' : 'Open'}
                </button>
              </div>
            </article>
          ))}
        </div>
      )}

      {reviewing && (
        <ReviewDialog
          org={reviewing}
          onClose={() => setReviewing(null)}
          onDecided={(text) => {
            setReviewing(null);
            setFlash({ tone: 'success', text });
            orgs.reload();
            overview.reload();
          }}
          onError={(text) => setFlash({ tone: 'error', text })}
        />
      )}
      <AccountRequests />
    </div>
  );
}

interface AdminRequestRow {
  request_id: string; org_name: string | null; label: string; details: string; status: string;
  requested_by_name: string | null; requested_by_email: string | null; requester_role: string | null;
  created_at: string;
}

/** Company account requests (migration 0020): changes a company cannot make itself. */
function AccountRequests() {
  const q = useRpcQuery<AdminRequestRow[]>('admin_list_account_requests', { p_status: null });
  const { run, busy } = useRpcAction();
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [msg, setMsg] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);

  async function act(id: string, status: 'in_progress' | 'resolved' | 'declined') {
    const res = await run('admin_update_account_request', { p_request: id, p_status: status, p_note: notes[id] || null },
      'We could not update that request.');
    setMsg(res.ok ? { tone: 'success', text: 'Request updated and the company notified.' } : { tone: 'error', text: res.message });
    if (res.ok) q.reload();
  }

  const rows = q.data ?? [];
  return (
    <Card title={`Account requests (${rows.length} open)`}>
      {msg && <Flash tone={msg.tone} onDismiss={() => setMsg(null)}>{msg.text}</Flash>}
      {q.loading && !q.data ? (
        <Loading rows={2} label="Loading requests" />
      ) : q.error ? (
        <ErrorState message={q.error} onRetry={q.reload} />
      ) : rows.length === 0 ? (
        <EmptyState title="No open requests" text="Requests companies send from their settings appear here." />
      ) : (
        <ul className="stack-sm">
          {rows.map((r) => (
            <li key={r.request_id} className="rounded-xl border border-line p-3 text-sm">
              <span className="row justify-between gap-2">
                <strong>{r.label} · {r.org_name ?? 'No organization'}</strong>
                <Chip tone="warn">{r.status.replace('_', ' ')}</Chip>
              </span>
              <span className="muted-sm block">
                {r.requested_by_name ?? 'Unknown'} ({r.requested_by_email ?? '—'}{r.requester_role ? `, ${r.requester_role}` : ''}) · {relativeTime(r.created_at)}
              </span>
              <p className="mt-1 whitespace-pre-wrap">{r.details}</p>
              <textarea className="input mt-2" rows={2} placeholder="Note to the company (required to resolve or decline)"
                value={notes[r.request_id] ?? ''} onChange={(e) => setNotes({ ...notes, [r.request_id]: e.target.value })} />
              <div className="row mt-2 justify-end">
                {r.status === 'open' && (
                  <button className="btn-secondary btn-sm" disabled={busy} onClick={() => void act(r.request_id, 'in_progress')}>Mark in progress</button>
                )}
                <button className="btn-quiet btn-sm" disabled={busy || !(notes[r.request_id] ?? '').trim()} onClick={() => void act(r.request_id, 'declined')}>Decline</button>
                <button className="btn-primary btn btn-sm" disabled={busy || !(notes[r.request_id] ?? '').trim()} onClick={() => void act(r.request_id, 'resolved')}>Resolve</button>
              </div>
            </li>
          ))}
        </ul>
      )}
    </Card>
  );
}

function Stat({ label, value }: { label: string; value: number }) {
  return (
    <div>
      <dt className="tile-label">{label}</dt>
      <dd className="mt-0.5 font-display text-lg font-bold">{value.toLocaleString()}</dd>
    </div>
  );
}

interface OrgReview {
  organization: Organization;
  signals: {
    owner_email: string | null;
    website_host: string | null;
    free_email: boolean;
    email_matches_website: boolean;
    warnings: string[];
  };
  history: {
    attempt: number;
    submitted_at: string;
    decision: string;
    decision_note: string | null;
  }[];
}

interface DocRow {
  id: string;
  kind: string;
  file_path: string;
  original_name: string | null;
  created_at: string;
}

function ReviewDialog({
  org,
  onClose,
  onDecided,
  onError,
}: {
  org: AdminOrganizationRow;
  onClose: () => void;
  onDecided: (message: string) => void;
  onError: (message: string) => void;
}) {
  const { run, busy } = useRpcAction();
  const review = useRpcQuery<OrgReview>('admin_get_organization_review', { p_org: org.org_id });
  const [docs, setDocs] = useState<DocRow[] | null>(null);
  const [note, setNote] = useState(org.verification_note ?? '');
  const [decision, setDecision] = useState<OrgVerificationStatus | ''>('');

  useEffect(() => {
    if (!supabase) return;
    let cancelled = false;
    void supabase
      .from('organization_documents')
      .select('id, kind, file_path, original_name, created_at')
      .eq('org_id', org.org_id)
      .order('created_at', { ascending: false })
      .then(({ data }) => {
        if (!cancelled) setDocs((data as DocRow[] | null) ?? []);
      });
    return () => {
      cancelled = true;
    };
  }, [org.org_id]);

  async function openDoc(path: string) {
    const url = await signedUrl('org-documents', path, 300);
    if (!url) {
      onError('We could not open that document.');
      return;
    }
    window.open(url, '_blank', 'noopener,noreferrer');
  }

  async function decide(status: OrgVerificationStatus) {
    if (status === 'rejected' && note.trim().length < 3) {
      onError('Give a reason so the company knows what to fix.');
      return;
    }
    const res = await run(
      'admin_review_organization',
      { p_org: org.org_id, p_decision: status, p_note: note || null },
      'We could not record that decision.',
    );
    if (!res.ok) {
      onError(res.message);
      return;
    }
    onDecided(
      status === 'verified'
        ? `${org.name} is verified. Its team can now publish vacancies and search candidates.`
        : status === 'rejected'
          ? `${org.name} was not approved, and the team has been told why.`
          : `${org.name} has been reset to unverified.`,
    );
  }

  return (
    <Dialog
      open
      wide
      title={`Review ${org.name}`}
      description="Check the business details and documents against the website before deciding."
      onClose={onClose}
      footer={
        <>
          <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>
            Close
          </button>
          {org.verification_status !== 'unverified' && (
            <button
              className="btn-quiet btn-sm"
              disabled={busy}
              onClick={() => void decide('unverified')}
            >
              Reset to unverified
            </button>
          )}
          <button
            className="btn-danger btn btn-sm"
            disabled={busy || note.trim().length < 3}
            onClick={() => void decide('rejected')}
          >
            Reject
          </button>
          <button
            className="btn-primary btn btn-sm"
            disabled={busy || org.verification_status === 'verified'}
            onClick={() => void decide('verified')}
          >
            {busy ? 'Working…' : 'Approve'}
          </button>
        </>
      }
    >
      <div className="stack">
        <div className="banner banner-info">
          <span className="banner-grow">
            <strong className="row">
              <IconShield /> Approving grants real privileges
            </strong>
            Approval verifies the business and activates every pending account on its team. Those
            people will immediately be able to publish vacancies that candidates see, and to search
            candidates who have consented to be discoverable.
          </span>
        </div>

        {review.data && review.data.signals.warnings.length > 0 && (
          <div className="banner banner-info">
            <span className="banner-grow">
              <strong className="block">Additional review signals (informational)</strong>
              <ul className="mt-1 list-disc pl-5">
                {review.data.signals.warnings.map((w) => (
                  <li key={w}>{w}</li>
                ))}
              </ul>
            </span>
          </div>
        )}
        {review.data && review.data.signals.warnings.length === 0 && (
          <p className="row text-sm">
            <Chip tone="good" dot>
              No automatic warnings
            </Chip>
            <span className="muted-sm">Owner email domain matches the website.</span>
          </p>
        )}

        <dl className="grid gap-4 sm:grid-cols-2">
          <Detail label="Owner email" value={review.data?.signals.owner_email} />
          <Detail label="Website host" value={review.data?.signals.website_host} />
          <Detail
            label="Registered office"
            value={[
              review.data?.organization.registered_address_line1,
              review.data?.organization.registered_city,
              review.data?.organization.registered_postal_code,
              review.data?.organization.registered_country,
            ]
              .filter(Boolean)
              .join(', ')}
          />
          <Detail label="Identifier type" value={review.data?.organization.business_id_type?.toUpperCase()} />
          <Detail label="Organization" value={org.name} />
          <Detail label="Slug" value={org.slug} />
          <Detail label="Industry" value={org.industry} />
          <Detail label="Website" value={org.website_url} />
          <Detail label="Registration number" value={org.registration_number} />
          <Detail label="Tax identifier" value={org.tax_id} />
          <Detail label="Owner" value={org.owner_name} />
          <Detail label="Owner email" value={org.owner_email} />
          <Detail label="Team size" value={`${org.member_count} active member(s)`} />
          <Detail label="Submitted" value={org.submitted_at ? formatDate(org.submitted_at) : 'Not submitted'} />
        </dl>

        <section>
          <h3 className="font-display text-base font-bold">Business documents</h3>
          {docs === null ? (
            <div className="mt-2">
              <Loading label="Loading documents" rows={1} />
            </div>
          ) : docs.length === 0 ? (
            <p className="muted-sm mt-2">
              No documents uploaded. An organization cannot normally submit without one, so treat
              this as incomplete.
            </p>
          ) : (
            <ul className="stack-sm mt-2">
              {docs.map((d) => (
                <li key={d.id} className="row justify-between rounded-xl border border-line p-3">
                  <span className="min-w-0">
                    <strong className="block truncate text-sm">{d.original_name ?? d.kind}</strong>
                    <span className="muted-sm block">
                      {d.kind.replace(/_/g, ' ')} · uploaded {formatDate(d.created_at)}
                    </span>
                  </span>
                  <button className="btn-secondary btn-sm" onClick={() => void openDoc(d.file_path)}>
                    <IconDoc /> Open
                  </button>
                </li>
              ))}
            </ul>
          )}
        </section>

        {review.data && review.data.history.length > 1 && (
          <section>
            <h3 className="font-display text-base font-bold">Earlier attempts</h3>
            <ul className="stack-sm mt-2">
              {review.data.history.slice(1).map((h) => (
                <li key={h.attempt} className="rounded-xl border border-line p-3 text-sm">
                  <strong>Attempt {h.attempt}</strong> · {formatDate(h.submitted_at)} · {h.decision}
                  {h.decision_note && <p className="muted-sm mt-1">{h.decision_note}</p>}
                </li>
              ))}
            </ul>
          </section>
        )}

        <Form onSubmit={() => decision && void decide(decision as OrgVerificationStatus)}>
          <FormRow
            label="Note"
            htmlFor="rev-note"
            required={false}
            hint="Required to reject. The company sees this, so say plainly what they need to fix."
          >
            <textarea
              id="rev-note"
              className="input"
              rows={3}
              value={note}
              onChange={(e) => {
                setNote(e.target.value);
                setDecision('');
              }}
              placeholder="Registration certificate does not match the company name on the website."
            />
          </FormRow>
        </Form>

        {org.verification_status === 'verified' && (
          <p className="row">
            <Chip tone="good" dot>
              Already verified
            </Chip>
          </p>
        )}
      </div>
    </Dialog>
  );
}

function Detail({ label, value }: { label: string; value?: string | null }) {
  return (
    <div>
      <dt className="tile-label">{label}</dt>
      <dd className="mt-0.5 break-words text-sm">{value || '—'}</dd>
    </div>
  );
}
