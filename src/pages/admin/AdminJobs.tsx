import { useState } from 'react';
import { useRpcAction, useRpcQuery } from '../../company/useRpc';
import {
  Chip,
  Dialog,
  EmptyState,
  ErrorState,
  Flash,
  FormRow,
  IconBriefcase,
  JobStatusChip,
  Loading,
  Tabs,
  formatDate,
  formatDateTime,
  formatPlace,
  formatSalary,
} from '../../company/components/kit';
import {
  EMPLOYMENT_TYPE_LABEL,
  JOB_CATEGORY_LABEL,
  JOB_STATUS_LABEL,
  type EmploymentType,
  type JobStatus,
} from '../../types/domain';

interface QueueRow {
  job_id: string;
  title: string;
  status: JobStatus;
  org_id: string;
  org_name: string;
  org_verification: string;
  category: string | null;
  location_city: string | null;
  employment_type: EmploymentType;
  submitted_for_review_at: string | null;
  risk_flags: string[];
  previously_approved: boolean;
  review_note: string | null;
}

interface ReviewDetail {
  job: Record<string, unknown> & {
    id: string; title: string; description: string; status: JobStatus;
    responsibilities: string | null; requirements: string | null; benefits: string | null;
    working_conditions: string | null; education_details: string | null;
    location_city: string | null; location_country: string | null;
    salary_min: number | null; salary_max: number | null; salary_currency: string | null; salary_period: string | null;
    skills: string[];
  };
  fraud_screen: { blocking: string[]; warnings: string[] };
  changed_since_approval: boolean;
  organization: { name: string; website_url: string | null; verification_status: string };
  screening_questions: { prompt: string; kind: string; is_required: boolean }[];
  history: { from: JobStatus | null; to: JobStatus; actor_side: string; note: string | null; created_at: string }[];
}

type Tab = 'pending_review' | 'rejected' | 'published' | 'all';

/**
 * Job moderation. Every new vacancy, and every material edit to a live one,
 * waits here until an administrator approves it (migration 0017). Vacancies with
 * automatic warnings are listed first.
 */
export default function AdminJobs() {
  const [tab, setTab] = useState<Tab>('pending_review');
  const [open, setOpen] = useState<string | null>(null);
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const queue = useRpcQuery<QueueRow[]>('admin_list_jobs_for_review', { p_status: tab === 'all' ? null : tab });
  const rows = queue.data ?? [];

  return (
    <div className="stack-lg">
      <div>
        <h1 className="text-3xl font-bold">Job moderation</h1>
        <p className="mt-2 max-w-2xl text-muted">
          Nothing reaches candidates until it is approved here. Approved vacancies are live for 45
          days.
        </p>
      </div>
      {flash && <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>{flash.text}</Flash>}
      <Tabs
        label="Filter vacancies"
        active={tab}
        onChange={setTab}
        tabs={[
          { key: 'pending_review', label: 'Waiting for review' },
          { key: 'rejected', label: 'Sent back' },
          { key: 'published', label: 'Live' },
          { key: 'all', label: 'All' },
        ]}
      />
      {queue.loading && rows.length === 0 ? (
        <Loading rows={3} label="Loading the queue" />
      ) : queue.error ? (
        <ErrorState message={queue.error} onRetry={queue.reload} />
      ) : rows.length === 0 ? (
        <EmptyState icon={<IconBriefcase />} title="Nothing here" text="Submitted vacancies appear in this queue." />
      ) : (
        <div className="stack-sm">
          {rows.map((r) => (
            <article key={r.job_id} className="listing">
              <div className="row justify-between gap-3">
                <div className="min-w-0">
                  <div className="row">
                    <h2 className="listing-title truncate-1">{r.title}</h2>
                    <JobStatusChip status={r.status} />
                    {r.previously_approved && r.status === 'pending_review' && <Chip tone="info">Edited after approval</Chip>}
                    {r.risk_flags.length > 0 && <Chip tone="warn">{r.risk_flags.length} warning(s)</Chip>}
                  </div>
                  <p className="listing-meta">
                    <span>{r.org_name}</span>
                    <span>{EMPLOYMENT_TYPE_LABEL[r.employment_type]}</span>
                    {r.category && <span>{JOB_CATEGORY_LABEL[r.category as keyof typeof JOB_CATEGORY_LABEL] ?? r.category}</span>}
                    {r.location_city && <span>{r.location_city}</span>}
                    {r.submitted_for_review_at && <span>Submitted {formatDate(r.submitted_for_review_at)}</span>}
                  </p>
                </div>
                <button className="btn-primary btn btn-sm" onClick={() => setOpen(r.job_id)}>
                  {r.status === 'pending_review' ? 'Review' : 'Open'}
                </button>
              </div>
            </article>
          ))}
        </div>
      )}
      {open && (
        <ReviewDialog
          jobId={open}
          onClose={() => setOpen(null)}
          onDone={(text) => {
            setOpen(null);
            setFlash({ tone: 'success', text });
            queue.reload();
          }}
          onError={(text) => setFlash({ tone: 'error', text })}
        />
      )}
    </div>
  );
}

function ReviewDialog({
  jobId,
  onClose,
  onDone,
  onError,
}: {
  jobId: string;
  onClose: () => void;
  onDone: (text: string) => void;
  onError: (text: string) => void;
}) {
  const detail = useRpcQuery<ReviewDetail>('admin_get_job_for_review', { p_job: jobId });
  const { run, busy } = useRpcAction();
  const [note, setNote] = useState('');
  const d = detail.data;
  const pending = d?.job.status === 'pending_review';

  async function decide(approve: boolean) {
    const res = await run('admin_review_job', { p_job: jobId, p_approve: approve, p_note: note || null },
      'We could not record that decision.');
    if (!res.ok) {
      onError(res.message);
      return;
    }
    onDone(approve ? `"${d?.job.title}" is live for 45 days.` : `"${d?.job.title}" was sent back with your note.`);
  }

  return (
    <Dialog
      open
      wide
      title={d ? d.job.title : 'Vacancy'}
      description={d ? `${d.organization.name} · ${JOB_STATUS_LABEL[d.job.status]}` : undefined}
      onClose={onClose}
      footer={
        pending ? (
          <>
            <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>Close</button>
            <button className="btn-danger btn btn-sm" disabled={busy || note.trim().length < 3} onClick={() => void decide(false)}>
              Send back
            </button>
            <button className="btn-primary btn btn-sm" disabled={busy} onClick={() => void decide(true)}>
              {busy ? 'Working…' : 'Approve and publish'}
            </button>
          </>
        ) : (
          <button className="btn-secondary btn-sm" onClick={onClose}>Close</button>
        )
      }
    >
      {detail.loading && !d ? (
        <Loading rows={4} label="Loading the vacancy" />
      ) : detail.error ? (
        <ErrorState message={detail.error} onRetry={detail.reload} />
      ) : d ? (
        <div className="stack">
          {d.organization.verification_status !== 'verified' && (
            <Flash tone="error">This organization is not verified. Approval will be refused.</Flash>
          )}
          {d.fraud_screen.warnings.length > 0 ? (
            <div className="banner banner-warn">
              <span className="banner-grow">
                <strong className="block">Automatic warnings</strong>
                <ul className="mt-1 list-disc pl-5">{d.fraud_screen.warnings.map((w) => <li key={w}>{w}</li>)}</ul>
              </span>
            </div>
          ) : (
            <p><Chip tone="good" dot>No automatic warnings</Chip></p>
          )}
          {d.changed_since_approval && (
            <Flash tone="info">This vacancy was live before. It is back here because its content changed.</Flash>
          )}
          <p className="listing-meta">
            <span>{formatPlace(d.job.location_city, d.job.location_country)}</span>
            {formatSalary(d.job.salary_min, d.job.salary_max, d.job.salary_currency, d.job.salary_period) && (
              <span>{formatSalary(d.job.salary_min, d.job.salary_max, d.job.salary_currency, d.job.salary_period)}</span>
            )}
          </p>
          {d.job.skills.length > 0 && (
            <div className="row">{d.job.skills.map((s) => <Chip key={s} tone="info">{s}</Chip>)}</div>
          )}
          {(['description', 'responsibilities', 'requirements', 'benefits', 'education_details', 'working_conditions'] as const).map(
            (k) =>
              d.job[k] ? (
                <section key={k}>
                  <h3 className="font-display text-sm font-bold capitalize">{k.replace('_', ' ')}</h3>
                  <p className="mt-1 whitespace-pre-wrap text-sm text-muted">{String(d.job[k])}</p>
                </section>
              ) : null,
          )}
          {d.screening_questions.length > 0 && (
            <section>
              <h3 className="font-display text-sm font-bold">Screening questions</h3>
              <ol className="mt-1 list-decimal pl-5 text-sm">
                {d.screening_questions.map((q, i) => <li key={i}>{q.prompt}</li>)}
              </ol>
            </section>
          )}
          <section>
            <h3 className="font-display text-sm font-bold">History</h3>
            <ul className="timeline mt-2">
              {d.history.map((h, i) => (
                <li key={i} className="timeline-item text-sm">
                  {h.from ? `${JOB_STATUS_LABEL[h.from]} → ` : ''}{JOB_STATUS_LABEL[h.to]} · {h.actor_side} · {formatDateTime(h.created_at)}
                  {h.note && <p className="muted-sm">{h.note}</p>}
                </li>
              ))}
            </ul>
          </section>
          {pending && (
            <FormRow label="Note to the company" htmlFor="mod-note" hint="Required to send back. Say exactly what to change.">
              <textarea id="mod-note" className="input" rows={3} value={note} onChange={(e) => setNote(e.target.value)} />
            </FormRow>
          )}
        </div>
      ) : null}
    </Dialog>
  );
}
