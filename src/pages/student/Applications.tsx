import { useState } from 'react';
import { Link, useLocation } from 'react-router-dom';
import { useRpcAction, useRpcQuery } from '../../company/useRpc';
import {
  ApplicationStatusChip,
  Card,
  Chip,
  ConfirmDialog,
  EmptyState,
  ErrorState,
  Flash,
  IconBriefcase,
  Loading,
  PageHeader,
  Tabs,
  formatDateTime,
  formatPlace,
  relativeTime,
} from '../../company/components/kit';
import {
  CANDIDATE_STATUS_LABEL,
  EMPLOYMENT_TYPE_LABEL,
  WORK_ARRANGEMENT_LABEL,
  applicationTransitionAllowed,
  type MyApplicationRow,
} from '../../types/domain';

type Tab = 'active' | 'closed' | 'all';

/**
 * The candidate's own applications.
 *
 * The status on each row is the exact value the employer set on the shared
 * applications table, so this page updates the moment they move someone through
 * their pipeline. Nothing internal to the employer is visible here: no notes, no
 * ratings, no rejection reasons, only the message they chose to send.
 */
export default function Applications() {
  const location = useLocation() as { state?: { justApplied?: string } };
  const { run, busy } = useRpcAction();
  const [tab, setTab] = useState<Tab>('active');
  const [withdrawing, setWithdrawing] = useState<MyApplicationRow | null>(null);
  const [reason, setReason] = useState('');
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(
    location.state?.justApplied
      ? {
          tone: 'success',
          text: `Your application for ${location.state.justApplied} has been sent. The employer can see it now.`,
        }
      : null,
  );

  const apps = useRpcQuery<MyApplicationRow[]>('my_applications', {});
  const rows = apps.data ?? [];

  const isClosed = (r: MyApplicationRow) =>
    r.status === 'rejected' || r.status === 'withdrawn' || r.status === 'hired';
  const active = rows.filter((r) => !isClosed(r));
  const closed = rows.filter(isClosed);
  const shown = tab === 'active' ? active : tab === 'closed' ? closed : rows;

  async function withdraw() {
    if (!withdrawing) return;
    const res = await run(
      'withdraw_application',
      { p_app: withdrawing.application_id, p_reason: reason || null },
      'We could not withdraw that application.',
    );
    setWithdrawing(null);
    setReason('');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({
      tone: 'success',
      text: `Your application for ${withdrawing.job_title} has been withdrawn.`,
    });
    apps.reload();
  }

  return (
    <div className="stack-lg">
      <PageHeader
        title="My applications"
        subtitle="Every job you have applied for, with the stage the employer has you at."
        actions={
          <Link className="btn-primary btn-sm" to="/student/jobs">
            Find more jobs
          </Link>
        }
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      <Tabs
        label="Filter applications"
        active={tab}
        onChange={setTab}
        tabs={[
          { key: 'active', label: 'In progress', count: active.length },
          { key: 'closed', label: 'Closed', count: closed.length },
          { key: 'all', label: 'All', count: rows.length },
        ]}
      />

      {apps.loading && rows.length === 0 ? (
        <Loading label="Loading your applications" rows={3} />
      ) : apps.error ? (
        <ErrorState message={apps.error} onRetry={apps.reload} />
      ) : shown.length === 0 ? (
        <EmptyState
          icon={<IconBriefcase />}
          title={rows.length === 0 ? 'No applications yet' : tab === 'active' ? 'Nothing in progress' : 'Nothing closed'}
          text={
            rows.length === 0
              ? 'When you apply for a job it appears here, and you can follow exactly where it is.'
              : 'Try another tab.'
          }
          action={
            rows.length === 0 ? (
              <Link className="btn-primary btn-sm" to="/student/jobs">
                Browse jobs
              </Link>
            ) : undefined
          }
        />
      ) : (
        <div className="stack-sm">
          {shown.map((r) => {
            const canWithdraw = applicationTransitionAllowed(r.status, 'withdrawn', 'candidate');
            return (
              <article key={r.application_id} className="listing">
                <div className="row justify-between gap-3">
                  <div className="min-w-0">
                    <h2 className="listing-title truncate-1">
                      <Link to={`/student/jobs/${r.job_id}`} className="hover:text-brand">
                        {r.job_title}
                      </Link>
                    </h2>
                    <p className="mt-0.5 text-sm font-semibold text-brand">{r.org_name}</p>
                    <p className="listing-meta">
                      <span>{EMPLOYMENT_TYPE_LABEL[r.employment_type]}</span>
                      <span>{WORK_ARRANGEMENT_LABEL[r.work_arrangement]}</span>
                      <span>{formatPlace(r.location_city, r.location_country)}</span>
                    </p>
                    <p className="listing-meta">
                      <span>Applied {relativeTime(r.applied_at)}</span>
                      <span>Last update {relativeTime(r.status_changed_at)}</span>
                    </p>
                  </div>
                  <div className="shrink-0 text-right">
                    <ApplicationStatusChip status={r.status} label={CANDIDATE_STATUS_LABEL[r.status]} />
                    {r.interview_count > 0 && (
                      <p className="muted-sm mt-2">
                        {r.interview_count} interview{r.interview_count === 1 ? '' : 's'}
                      </p>
                    )}
                  </div>
                </div>

                {r.candidate_message && (
                  <div className="banner banner-info mt-3" style={{ padding: '.7rem .85rem', fontSize: '.84rem' }}>
                    <span className="banner-grow">
                      <strong className="block">Message from {r.org_name}</strong>
                      {r.candidate_message}
                    </span>
                  </div>
                )}

                {r.next_interview_at && (
                  <p className="row mt-3 text-sm">
                    <Chip tone="good" dot>
                      Interview {relativeTime(r.next_interview_at)}
                    </Chip>
                    <span className="muted-sm">{formatDateTime(r.next_interview_at)}</span>
                  </p>
                )}

                <div className="row mt-3 justify-end border-t border-line pt-3">
                  <Link className="btn-quiet btn-sm" to={`/student/jobs/${r.job_id}`}>
                    View the job
                  </Link>
                  {r.interview_count > 0 && (
                    <Link className="btn-secondary btn-sm" to="/student/interviews">
                      My interviews
                    </Link>
                  )}
                  {canWithdraw && (
                    <button className="btn-quiet btn-sm" onClick={() => setWithdrawing(r)}>
                      Withdraw
                    </button>
                  )}
                </div>
              </article>
            );
          })}
        </div>
      )}

      <Card title="What the stages mean">
        <dl className="grid gap-3 sm:grid-cols-2">
          {[
            ['Application sent', 'The employer has it and has not looked yet.'],
            ['Under review', 'Someone is reading your application.'],
            ['Shortlisted', 'You are through the first cut.'],
            ['Interview stage', 'An interview is arranged or being arranged.'],
            ['Offer received', 'The employer wants to make you an offer.'],
            ['Not selected', 'They are not taking this one forward.'],
          ].map(([label, text]) => (
            <div key={label}>
              <dt className="text-sm font-semibold">{label}</dt>
              <dd className="muted-sm">{text}</dd>
            </div>
          ))}
        </dl>
        <p className="muted-sm mt-4">
          Employers keep private notes you cannot see, which is normal. What you see here is the
          stage they have actually put you at, not a guess.
        </p>
      </Card>

      <ConfirmDialog
        open={withdrawing !== null}
        title="Withdraw this application?"
        body={
          <div className="stack-sm">
            <p>
              You will be withdrawing from <strong>{withdrawing?.job_title}</strong> at{' '}
              {withdrawing?.org_name}.
            </p>
            <p className="text-muted">
              The employer is told you withdrew. You cannot undo this, though you could apply again
              if they reopen the vacancy.
            </p>
            <div>
              <label htmlFor="wd-reason" className="mb-1 block text-sm font-medium">
                Reason (optional)
              </label>
              <textarea
                id="wd-reason"
                className="input"
                rows={2}
                value={reason}
                onChange={(e) => setReason(e.target.value)}
                placeholder="Accepted another offer."
              />
            </div>
          </div>
        }
        confirmLabel="Withdraw application"
        danger
        busy={busy}
        onConfirm={() => void withdraw()}
        onClose={() => {
          setWithdrawing(null);
          setReason('');
        }}
      />
    </div>
  );
}
