import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useCompany } from '../CompanyProvider';
import { useRpcAction, useRpcQuery } from '../useRpc';
import {
  Chip,
  ConfirmDialog,
  EmptyState,
  ErrorState,
  Flash,
  IconBriefcase,
  IconPlus,
  JobStatusChip,
  Loading,
  PageHeader,
  Tabs,
  formatBusinessDate,
  formatDate,
  formatPlace,
  relativeTime,
} from '../components/kit';
import {
  EMPLOYMENT_TYPE_LABEL,
  WORK_ARRANGEMENT_LABEL,
  type CompanyJobRow,
  type JobStatus,
} from '../../types/domain';

type Filter = 'all' | JobStatus;

/**
 * The vacancy list. Each row carries its own live pipeline counts, which come
 * straight from company_list_jobs(); the page never adds them up itself.
 */
export default function Jobs() {
  const { org, basePath, can, isVerified } = useCompany();
  const [filter, setFilter] = useState<Filter>('all');
  const [query, setQuery] = useState('');
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [confirm, setConfirm] = useState<{ job: CompanyJobRow; next: JobStatus } | null>(null);
  const { run, busy } = useRpcAction();

  const jobs = useRpcQuery<CompanyJobRow[]>(
    'company_list_jobs',
    { p_org: org?.org_id, p_status: null },
    { skip: !org },
  );

  const rows = jobs.data ?? [];
  const qLower = query.trim().toLowerCase();
  const statusFiltered = filter === 'all' ? rows : rows.filter((j) => j.status === filter);
  const shown = qLower
    ? statusFiltered.filter(
        (j) =>
          j.title.toLowerCase().includes(qLower) ||
          (j.track_name ?? '').toLowerCase().includes(qLower) ||
          (j.location_city ?? '').toLowerCase().includes(qLower) ||
          (j.location_country ?? '').toLowerCase().includes(qLower),
      )
    : statusFiltered;
  const count = (s: JobStatus) => rows.filter((j) => j.status === s).length;

  async function setStatus(job: CompanyJobRow, next: JobStatus) {
    const previous = jobs.data;
    jobs.setData((current) => (current ?? []).map((item) =>
      item.job_id === job.job_id ? { ...item, status: next } : item,
    ));
    const res = await run(
      'company_set_job_status',
      { p_job: job.job_id, p_status: next },
      'We could not change that vacancy.',
    );
    setConfirm(null);
    if (!res.ok) {
      jobs.setData(previous);
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({
      tone: 'success',
      text:
        next === 'published'
          ? `"${job.title}" is live again.`
          : next === 'paused'
            ? `"${job.title}" is paused. It is hidden from candidate search, and people already in the pipeline keep access.`
            : `"${job.title}" is closed.`,
    });
    jobs.reload();
  }

  async function action(job: CompanyJobRow, fn: string, success: string) {
    const res = await run(fn, { p_job: job.job_id }, 'We could not update that vacancy.');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: success });
    jobs.reload();
  }

  async function duplicate(job: CompanyJobRow) {
    const res = await run('company_duplicate_job', { p_job: job.job_id }, 'We could not duplicate that vacancy.');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: `Copied "${job.title}" as a new draft.` });
    jobs.reload();
  }

  return (
    <div className="stack-lg">
      <PageHeader
        title="Jobs"
        subtitle="Create, publish, pause and close your vacancies. Published vacancies appear in candidate job search straight away."
        actions={
          can('job.write') ? (
            <Link className="btn-primary btn-sm" to={`${basePath}/jobs/new`}>
              <IconPlus /> Post a job
            </Link>
          ) : undefined
        }
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      {!isVerified && can('job.write') && (
        <div className="banner banner-warn">
          <span className="banner-grow">
            You can write and save drafts now. Submitting for review unlocks when Hiriza verifies your business.
          </span>
          <Link className="btn-secondary btn-sm" to={`${basePath}/profile`}>
            Verification
          </Link>
        </div>
      )}

      <Tabs
        label="Filter vacancies by status"
        active={filter}
        onChange={setFilter}
        tabs={[
          { key: 'all', label: 'All', count: rows.length },
          { key: 'published', label: 'Live', count: count('published') },
          { key: 'pending_review', label: 'In review', count: count('pending_review') },
          { key: 'rejected', label: 'Needs changes', count: count('rejected') },
          { key: 'draft', label: 'Drafts', count: count('draft') },
          { key: 'paused', label: 'Paused', count: count('paused') },
          { key: 'expired', label: 'Expired', count: count('expired') },
          { key: 'closed', label: 'Closed', count: count('closed') },
        ]}
      />

      {rows.length > 0 && (
        <div className="filter-bar">
          <div className="filter-field filter-grow">
            <label htmlFor="cj-search">Search vacancies</label>
            <input
              id="cj-search"
              type="search"
              className="input"
              placeholder="Filter by title, location, or track…"
              value={query}
              onChange={(e) => setQuery(e.target.value)}
            />
          </div>
          {query && (
            <button type="button" className="btn-quiet btn-sm" onClick={() => setQuery('')}>
              Clear search
            </button>
          )}
          <p className="muted-sm w-full sm:w-auto sm:self-center">
            Lifecycle: Draft → In review → Live (45 days) → Paused / Closed
          </p>
        </div>
      )}

      {jobs.loading && rows.length === 0 ? (
        <Loading label="Loading your vacancies" rows={3} />
      ) : jobs.error ? (
        <ErrorState message={jobs.error} onRetry={jobs.reload} />
      ) : shown.length === 0 ? (
        <EmptyState
          icon={<IconBriefcase />}
          title={rows.length === 0 ? 'No vacancies yet' : `No ${filter} vacancies`}
          text={
            rows.length === 0
              ? 'Write your first vacancy. You can save it as a draft and publish it when you are ready.'
              : 'Try another tab to see your other vacancies.'
          }
          action={
            can('job.write') && rows.length === 0 ? (
              <Link className="btn-primary btn-sm" to={`${basePath}/jobs/new`}>
                Post a job
              </Link>
            ) : undefined
          }
        />
      ) : (
        <div className="stack-sm">
          {shown.map((job) => (
            <article key={job.job_id} className="listing">
              <div className="flex flex-col justify-between gap-3 sm:flex-row sm:items-start">
                <div className="min-w-0 flex-1">
                  <div className="row">
                    <h2 className="listing-title truncate-1">
                      <Link to={`${basePath}/jobs/${job.job_id}`} className="hover:text-brand">
                        {job.title}
                      </Link>
                    </h2>
                    <JobStatusChip status={job.status} />
                    {job.new_count > 0 && <Chip tone="violet">{job.new_count} new</Chip>}
                  </div>
                  <p className="listing-meta">
                    <span>{EMPLOYMENT_TYPE_LABEL[job.employment_type]}</span>
                    <span>{WORK_ARRANGEMENT_LABEL[job.work_arrangement]}</span>
                    <span>{formatPlace(job.location_city, job.location_country)}</span>
                    {job.track_name && <span>{job.track_name}</span>}
                    <span>
                      {job.openings} opening{job.openings === 1 ? '' : 's'}
                    </span>
                  </p>
                  <p className="listing-meta">
                    {job.status === 'published' && job.published_at ? (
                      <span>Published {relativeTime(job.published_at)}</span>
                    ) : (
                      <span>Created {relativeTime(job.created_at)}</span>
                    )}
                    {job.application_deadline && <span>Closes {formatBusinessDate(job.application_deadline)}</span>}
                    {job.hiring_manager_name && <span>Hiring manager: {job.hiring_manager_name}</span>}
                  </p>
                </div>

                {/* Pipeline summary */}
                <div className="grid shrink-0 grid-cols-4 gap-3 text-center sm:gap-4">
                  {[
                    ['Views', job.view_count],
                    ['Applied', job.application_count],
                    ['Shortlist', job.shortlisted_count],
                    ['Hired', job.hired_count],
                  ].map(([label, value]) => (
                    <div key={label as string}>
                      <p className="font-display text-base font-bold">{(value as number).toLocaleString()}</p>
                      <p className="muted-sm" style={{ fontSize: '.66rem' }}>
                        {label}
                      </p>
                    </div>
                  ))}
                </div>
              </div>

              {/* Pipeline progress bar */}
              {job.application_count > 0 && (
                <div className="mt-3">
                  <div className="pipeline-bar">
                    <span
                      style={{
                        width: `${Math.round(((job.shortlisted_count + job.interview_count + job.hired_count) / job.application_count) * 100)}%`,
                      }}
                    />
                  </div>
                  <p className="muted-sm mt-1">
                    {job.shortlisted_count + job.interview_count + job.hired_count} of{' '}
                    {job.application_count} applications have moved past review.
                  </p>
                </div>
              )}

              {job.status === 'rejected' && job.review_note && (
                <div className="banner banner-bad mt-3" style={{ padding: '.6rem .75rem', fontSize: '.82rem' }}>
                  <span className="banner-grow">
                    <strong>Moderator feedback:</strong> {job.review_note}
                  </span>
                </div>
              )}
              {job.status === 'pending_review' && (
                <p className="muted-sm mt-3">
                  Waiting for the Hiriza moderator since {formatDate(job.submitted_for_review_at)}. It is
                  not visible to candidates yet.
                </p>
              )}
              {(job.status === 'published' || job.status === 'paused') && job.days_left != null && (
                <p className={`mt-3 text-sm ${job.days_left <= 10 ? 'font-semibold text-brand' : 'muted-sm'}`}>
                  {job.days_left === 0 ? 'Expires today' : `${job.days_left} day${job.days_left === 1 ? '' : 's'} left`}{' '}
                  (until {formatDate(job.expires_at)}).
                  {job.renewal_count > 0 && ` Renewed ${job.renewal_count} time${job.renewal_count === 1 ? '' : 's'}.`}
                </p>
              )}
              {job.status === 'expired' && (
                <p className="mt-3 text-sm text-brand">
                  Expired after 45 days.{' '}
                  {job.can_renew ? 'You can renew it for another 45 days.' : 'It changed since approval, so it needs review.'}
                </p>
              )}

              <div className="row mt-3 justify-end border-t border-line pt-3">
                {can('applicant.view') && job.application_count > 0 && (
                  <Link className="btn-secondary btn-sm" to={`${basePath}/applicants?job=${job.job_id}`}>
                    {job.application_count} applicant{job.application_count === 1 ? '' : 's'}
                  </Link>
                )}
                {can('job.write') && (
                  <>
                    <Link className="btn-secondary btn-sm" to={`${basePath}/jobs/${job.job_id}`}>
                      Edit
                    </Link>
                    <button className="btn-quiet btn-sm" disabled={busy} onClick={() => void duplicate(job)}>
                      Duplicate
                    </button>
                  </>
                )}
                {can('job.publish') && (job.status === 'draft' || job.status === 'rejected') && (
                  <button
                    className="btn-primary btn btn-sm"
                    disabled={busy || !isVerified}
                    title={isVerified ? undefined : 'Your business has to be verified first'}
                    onClick={() => void action(job, 'company_submit_job', `"${job.title}" is with the Hiriza moderator. You will be notified of the decision.`)}
                  >
                    {job.status === 'rejected' ? 'Resubmit for review' : 'Submit for review'}
                  </button>
                )}
                {can('job.write') && job.status === 'pending_review' && (
                  <button className="btn-quiet btn-sm" disabled={busy}
                    onClick={() => void action(job, 'company_withdraw_job', `"${job.title}" is back to a draft.`)}>
                    Withdraw from review
                  </button>
                )}
                {can('job.publish') && job.status === 'paused' && (
                  <button className="btn-primary btn btn-sm" disabled={busy || job.changed_since_approval}
                    title={job.changed_since_approval ? 'It changed since approval and needs review' : undefined}
                    onClick={() => void setStatus(job, 'published')}>
                    Resume
                  </button>
                )}
                {can('job.publish') && job.can_renew && (
                  <button className="btn-primary btn btn-sm" disabled={busy}
                    onClick={() => void action(job, 'company_renew_job', `"${job.title}" is renewed for another 45 days.`)}>
                    Renew for 45 days
                  </button>
                )}
                {can('job.write') && job.status === 'published' && (
                  <button className="btn-secondary btn-sm" disabled={busy} onClick={() => setConfirm({ job, next: 'paused' })}>
                    Pause
                  </button>
                )}
                {can('job.write') && job.status !== 'closed' && (
                  <button className="btn-quiet btn-sm" disabled={busy} onClick={() => setConfirm({ job, next: 'closed' })}>
                    Close
                  </button>
                )}
              </div>
            </article>
          ))}
        </div>
      )}

      <ConfirmDialog
        open={confirm !== null}
        title={confirm?.next === 'closed' ? 'Close this vacancy?' : 'Pause this vacancy?'}
        body={
          confirm?.next === 'closed' ? (
            <>
              <p>
                <strong>{confirm?.job.title}</strong> will stop accepting applications and disappear
                from candidate search.
              </p>
              <p className="text-muted">
                The {confirm?.job.application_count ?? 0} application(s) already received stay in
                your pipeline, and the people in it keep access to the advert. Reopening a closed
                vacancy means publishing it again as a draft.
              </p>
            </>
          ) : (
            <>
              <p>
                <strong>{confirm?.job.title}</strong> will be hidden from candidate search and stop
                taking new applications.
              </p>
              <p className="text-muted">
                Candidates already in the pipeline keep access to the advert. You can publish it
                again at any time.
              </p>
            </>
          )
        }
        confirmLabel={confirm?.next === 'closed' ? 'Close vacancy' : 'Pause vacancy'}
        danger={confirm?.next === 'closed'}
        busy={busy}
        requireText={confirm?.next === 'closed' ? 'close' : undefined}
        onConfirm={() => confirm && void setStatus(confirm.job, confirm.next)}
        onClose={() => setConfirm(null)}
      />
    </div>
  );
}
