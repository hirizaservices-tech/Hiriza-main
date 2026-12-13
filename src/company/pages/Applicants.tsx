import { useEffect, useMemo, useState } from 'react';
import { Link, useSearchParams } from 'react-router-dom';
import { useCompany } from '../CompanyProvider';
import { useRpcAction, useRpcQuery } from '../useRpc';
import {
  ApplicationStatusChip,
  Avatar,
  Card,
  Chip,
  Dialog,
  EmptyState,
  ErrorState,
  Flash,
  Form,
  FormRow,
  IconUsers,
  Loading,
  PageHeader,
  Pager,
  formatDate,
  relativeTime,
} from '../components/kit';
import {
  APPLICATION_STATUS_LABEL,
  PIPELINE_STAGES,
  applicationTransitionAllowed,
  type ApplicantRow,
  type ApplicationStatus,
  type CompanyJobRow,
} from '../../types/domain';

type View = 'table' | 'pipeline';

const PAGE = 25;

/**
 * Applicant management: review, filter, shortlist, reject, and move people
 * through the pipeline.
 *
 * Two views on the same rows. The table is for working through a long list; the
 * pipeline is for seeing the shape of the funnel. Both read
 * company_list_applications(), which refuses anyone without applicant.view.
 */
export default function Applicants() {
  const { org, basePath, can } = useCompany();
  const [params, setParams] = useSearchParams();
  const { run, busy } = useRpcAction();

  const jobFilter = params.get('job') ?? '';
  const statusFilter = (params.get('status') ?? '') as ApplicationStatus | '';
  const [query, setQuery] = useState(params.get('q') ?? '');
  const [debounced, setDebounced] = useState(query);
  const [offset, setOffset] = useState(0);
  const [view, setView] = useState<View>('table');
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [bulk, setBulk] = useState<ApplicationStatus | null>(null);
  const [bulkNote, setBulkNote] = useState('');

  // Typing should not fire a query per keystroke.
  useEffect(() => {
    const t = setTimeout(() => setDebounced(query), 300);
    return () => clearTimeout(t);
  }, [query]);

  useEffect(() => setOffset(0), [jobFilter, statusFilter, debounced]);

  const jobs = useRpcQuery<CompanyJobRow[]>(
    'company_list_jobs',
    { p_org: org?.org_id, p_status: null },
    { skip: !org || !can('analytics.view') },
  );

  const applicants = useRpcQuery<ApplicantRow[]>(
    'company_list_applications',
    {
      p_org: org?.org_id,
      p_job: jobFilter || null,
      p_status: view === 'pipeline' ? null : statusFilter || null,
      p_query: debounced || null,
      p_limit: view === 'pipeline' ? 200 : PAGE,
      p_offset: view === 'pipeline' ? 0 : offset,
    },
    { skip: !org || !can('applicant.view') },
  );

  const rows = applicants.data ?? [];
  const total = rows[0]?.total_count ?? 0;

  // Only rows that can actually make the move are offered for a bulk action.
  const eligibleForBulk = useMemo(() => {
    if (!bulk) return [];
    return rows.filter(
      (r) => selected.has(r.application_id) && applicationTransitionAllowed(r.status, bulk, 'company'),
    );
  }, [bulk, rows, selected]);

  function setParam(key: string, value: string) {
    const next = new URLSearchParams(params);
    if (value) next.set(key, value);
    else next.delete(key);
    setParams(next, { replace: true });
  }

  function toggle(id: string) {
    setSelected((s) => {
      const next = new Set(s);
      if (next.has(id)) next.delete(id);
      else next.add(id);
      return next;
    });
  }

  async function runBulk() {
    if (!bulk) return;
    const ids = eligibleForBulk.map((r) => r.application_id);
    if (ids.length === 0) {
      setFlash({ tone: 'error', text: 'None of the selected applications can make that move.' });
      setBulk(null);
      return;
    }
    const res = await run<{ updated: number; skipped: { id: string; reason: string }[] }>(
      'company_bulk_set_status',
      { p_apps: ids, p_status: bulk, p_note: bulkNote || null },
      'We could not update those applications.',
    );
    setBulk(null);
    setBulkNote('');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    const { updated, skipped } = res.data;
    setFlash({
      tone: skipped.length > 0 ? 'error' : 'success',
      text:
        skipped.length > 0
          ? `Moved ${updated}. ${skipped.length} could not move: ${skipped[0]?.reason ?? ''}`
          : `Moved ${updated} application${updated === 1 ? '' : 's'} to ${APPLICATION_STATUS_LABEL[bulk].toLowerCase()}.`,
    });
    setSelected(new Set());
    applicants.reload();
  }

  if (!can('applicant.view')) {
    return (
      <ErrorState message="Your role does not include applicant records. If you need them, ask an owner or company admin." />
    );
  }

  return (
    <div className="stack-lg">
      <PageHeader
        title="Applicants"
        subtitle="Everyone who has applied to your vacancies. Moving someone through the pipeline updates their own dashboard straight away."
        actions={
          <div className="row">
            <button
              className={view === 'table' ? 'btn-primary btn btn-sm' : 'btn-secondary btn-sm'}
              onClick={() => setView('table')}
              aria-pressed={view === 'table'}
            >
              List
            </button>
            <button
              className={view === 'pipeline' ? 'btn-primary btn btn-sm' : 'btn-secondary btn-sm'}
              onClick={() => setView('pipeline')}
              aria-pressed={view === 'pipeline'}
            >
              Pipeline
            </button>
          </div>
        }
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      <div className="filter-bar">
        <div className="filter-field filter-grow">
          <label htmlFor="a-q">Search</label>
          <input
            id="a-q"
            className="input"
            placeholder="Name, email or job title"
            value={query}
            onChange={(e) => {
              setQuery(e.target.value);
              setParam('q', e.target.value);
            }}
          />
        </div>
        <div className="filter-field">
          <label htmlFor="a-job">Vacancy</label>
          <select id="a-job" className="input" value={jobFilter} onChange={(e) => setParam('job', e.target.value)}>
            <option value="">All vacancies</option>
            {(jobs.data ?? []).map((j) => (
              <option key={j.job_id} value={j.job_id}>
                {j.title}
              </option>
            ))}
          </select>
        </div>
        {view === 'table' && (
          <div className="filter-field">
            <label htmlFor="a-status">Stage</label>
            <select
              id="a-status"
              className="input"
              value={statusFilter}
              onChange={(e) => setParam('status', e.target.value)}
            >
              <option value="">All stages</option>
              {(Object.keys(APPLICATION_STATUS_LABEL) as ApplicationStatus[]).map((s) => (
                <option key={s} value={s}>
                  {APPLICATION_STATUS_LABEL[s]}
                </option>
              ))}
            </select>
          </div>
        )}
        {(jobFilter || statusFilter || query) && (
          <button
            className="btn-quiet btn-sm"
            onClick={() => {
              setQuery('');
              setParams(new URLSearchParams(), { replace: true });
            }}
          >
            Clear filters
          </button>
        )}
      </div>

      {/* Bulk actions */}
      {view === 'table' && selected.size > 0 && can('applicant.decide') && (
        <div className="banner banner-info">
          <span className="banner-grow">
            {selected.size} selected. Applications that cannot make a move are skipped and reported.
          </span>
          <div className="row">
            <button className="btn-secondary btn-sm" onClick={() => setBulk('shortlisted')}>
              Shortlist
            </button>
            <button className="btn-secondary btn-sm" onClick={() => setBulk('in_review')}>
              Mark in review
            </button>
            <button className="btn-secondary btn-sm" onClick={() => setBulk('rejected')}>
              Reject
            </button>
            <button className="btn-quiet btn-sm" onClick={() => setSelected(new Set())}>
              Clear
            </button>
          </div>
        </div>
      )}

      {applicants.loading && rows.length === 0 ? (
        <Loading label="Loading applicants" rows={4} />
      ) : applicants.error ? (
        <ErrorState message={applicants.error} onRetry={applicants.reload} />
      ) : rows.length === 0 ? (
        <EmptyState
          icon={<IconUsers />}
          title={query || jobFilter || statusFilter ? 'Nothing matches those filters' : 'No applications yet'}
          text={
            query || jobFilter || statusFilter
              ? 'Try a different vacancy, stage or search term.'
              : 'Once a published vacancy starts receiving applications, they appear here.'
          }
          action={
            query || jobFilter || statusFilter ? (
              <button
                className="btn-secondary btn-sm"
                onClick={() => {
                  setQuery('');
                  setParams(new URLSearchParams(), { replace: true });
                }}
              >
                Clear filters
              </button>
            ) : (
              <Link className="btn-primary btn-sm" to={`${basePath}/jobs`}>
                View your jobs
              </Link>
            )
          }
        />
      ) : view === 'pipeline' ? (
        <Pipeline rows={rows} />
      ) : (
        <>
          <div className="table-wrap">
            <table className="dtable">
              <caption className="sr-only">Applicants, with their current stage</caption>
              <thead>
                <tr>
                  {can('applicant.decide') && (
                    <th scope="col" style={{ width: '2.5rem' }}>
                      <input
                        type="checkbox"
                        aria-label="Select all on this page"
                        checked={rows.length > 0 && rows.every((r) => selected.has(r.application_id))}
                        onChange={(e) =>
                          setSelected(e.target.checked ? new Set(rows.map((r) => r.application_id)) : new Set())
                        }
                      />
                    </th>
                  )}
                  <th scope="col">Candidate</th>
                  <th scope="col">Vacancy</th>
                  <th scope="col">Stage</th>
                  <th scope="col">Education</th>
                  <th scope="col" className="dtable-num">Score</th>
                  <th scope="col">Applied</th>
                  <th scope="col"><span className="sr-only">Actions</span></th>
                </tr>
              </thead>
              <tbody>
                {rows.map((r) => (
                  <tr key={r.application_id} data-selected={selected.has(r.application_id)}>
                    {can('applicant.decide') && (
                      <td>
                        <input
                          type="checkbox"
                          aria-label={`Select ${r.candidate_name ?? 'candidate'}`}
                          checked={selected.has(r.application_id)}
                          onChange={() => toggle(r.application_id)}
                        />
                      </td>
                    )}
                    <td>
                      <Link
                        to={`${basePath}/applicants/${r.application_id}`}
                        className="row min-w-0 hover:text-brand"
                      >
                        <Avatar name={r.candidate_name} size={32} />
                        <span className="min-w-0">
                          <span className="block truncate font-semibold">
                            {r.candidate_name ?? 'Candidate'}
                          </span>
                          <span className="muted-sm block truncate">
                            {r.candidate_location ?? r.candidate_email ?? ''}
                          </span>
                        </span>
                      </Link>
                    </td>
                    <td className="max-w-[12rem]">
                      <span className="block truncate">{r.job_title}</span>
                      {r.interview_count > 0 && (
                        <span className="muted-sm">
                          {r.interview_count} interview{r.interview_count === 1 ? '' : 's'}
                        </span>
                      )}
                    </td>
                    <td>
                      <ApplicationStatusChip status={r.status} />
                    </td>
                    <td className="max-w-[11rem]">
                      <span className="block truncate">{r.college ?? '—'}</span>
                      <span className="muted-sm block truncate">
                        {[r.degree, r.graduation_year].filter(Boolean).join(' · ')}
                      </span>
                    </td>
                    <td className="dtable-num">
                      {r.best_ai_score != null ? (
                        <Chip tone={r.best_ai_score >= 70 ? 'good' : 'neutral'}>{Math.round(r.best_ai_score)}</Chip>
                      ) : (
                        <span className="muted-sm">—</span>
                      )}
                    </td>
                    <td>
                      <span title={formatDate(r.applied_at)}>{relativeTime(r.applied_at)}</span>
                    </td>
                    <td>
                      <Link className="btn-secondary btn-sm" to={`${basePath}/applicants/${r.application_id}`}>
                        Review
                      </Link>
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          <Pager offset={offset} limit={PAGE} total={Number(total)} onChange={setOffset} />
        </>
      )}

      {/* Bulk confirmation */}
      <Dialog
        open={bulk !== null}
        title={bulk ? `Move ${eligibleForBulk.length} application(s) to ${APPLICATION_STATUS_LABEL[bulk].toLowerCase()}` : ''}
        description={
          bulk === 'rejected'
            ? 'Each candidate is told their application was not taken forward. Record why, for your own records.'
            : 'Each candidate sees the new stage on their dashboard.'
        }
        onClose={() => setBulk(null)}
        footer={
          <>
            <button className="btn-secondary btn-sm" onClick={() => setBulk(null)} disabled={busy}>
              Cancel
            </button>
            <button
              className={`${bulk === 'rejected' ? 'btn-danger' : 'btn-primary'} btn btn-sm`}
              disabled={busy || eligibleForBulk.length === 0 || (bulk === 'rejected' && bulkNote.trim().length < 3)}
              onClick={() => void runBulk()}
            >
              {busy ? 'Working…' : 'Confirm'}
            </button>
          </>
        }
      >
        <Form onSubmit={() => void runBulk()}>
          {selected.size !== eligibleForBulk.length && (
            <Flash tone="info">
              {selected.size - eligibleForBulk.length} of the {selected.size} selected cannot make
              this move, usually because they are already hired, rejected or withdrawn. They will be
              left alone.
            </Flash>
          )}
          <FormRow
            label={bulk === 'rejected' ? 'Reason (internal)' : 'Note (optional)'}
            htmlFor="bulk-note"
            required={bulk === 'rejected'}
            hint={
              bulk === 'rejected'
                ? 'Kept in your records and the application history. Not shown to the candidate.'
                : 'Added to each application history.'
            }
          >
            <textarea
              id="bulk-note"
              className="input"
              rows={3}
              value={bulkNote}
              onChange={(e) => setBulkNote(e.target.value)}
            />
          </FormRow>
        </Form>
      </Dialog>
    </div>
  );
}

// ---------------------------------------------------------------------------
// Pipeline view
// ---------------------------------------------------------------------------

function Pipeline({ rows }: { rows: ApplicantRow[] }) {
  const { basePath } = useCompany();
  const byStage = PIPELINE_STAGES.map((stage) => ({
    stage,
    items: rows.filter((r) => r.status === stage),
  }));
  const closed = rows.filter((r) => r.status === 'rejected' || r.status === 'withdrawn');

  return (
    <div className="stack">
      <div className="pipeline">
        {byStage.map(({ stage, items }) => (
          <section key={stage} className="pipeline-col" aria-label={APPLICATION_STATUS_LABEL[stage]}>
            <header className="pipeline-head">
              <span className="pipeline-name">{APPLICATION_STATUS_LABEL[stage]}</span>
              <Chip tone={items.length > 0 ? 'info' : 'neutral'}>{items.length}</Chip>
            </header>
            <div className="pipeline-body">
              {items.length === 0 && <p className="muted-sm px-1">Nobody here.</p>}
              {items.map((r) => (
                <Link key={r.application_id} to={`${basePath}/applicants/${r.application_id}`} className="pipeline-card">
                  <span className="row min-w-0">
                    <Avatar name={r.candidate_name} size={26} />
                    <span className="min-w-0 flex-1">
                      <span className="block truncate text-sm font-semibold">
                        {r.candidate_name ?? 'Candidate'}
                      </span>
                      <span className="muted-sm block truncate" style={{ fontSize: '.68rem' }}>
                        {r.job_title}
                      </span>
                    </span>
                  </span>
                  <span className="muted-sm mt-1.5 flex items-center justify-between" style={{ fontSize: '.66rem' }}>
                    <span>{relativeTime(r.status_changed_at)}</span>
                    {r.best_ai_score != null && <span>{Math.round(r.best_ai_score)}</span>}
                  </span>
                </Link>
              ))}
            </div>
          </section>
        ))}
      </div>

      {closed.length > 0 && (
        <Card title={`Closed (${closed.length})`}>
          <ul className="stack-sm">
            {closed.slice(0, 12).map((r) => (
              <li key={r.application_id}>
                <Link
                  to={`${basePath}/applicants/${r.application_id}`}
                  className="row justify-between rounded-lg px-2 py-1.5 hover:bg-mist"
                >
                  <span className="row min-w-0">
                    <Avatar name={r.candidate_name} size={26} />
                    <span className="min-w-0">
                      <span className="block truncate text-sm">{r.candidate_name ?? 'Candidate'}</span>
                      <span className="muted-sm block truncate">{r.job_title}</span>
                    </span>
                  </span>
                  <ApplicationStatusChip status={r.status} />
                </Link>
              </li>
            ))}
          </ul>
          {closed.length > 12 && (
            <p className="muted-sm mt-3">
              Showing 12 of {closed.length}. Use the list view and the stage filter to see them all.
            </p>
          )}
        </Card>
      )}
    </div>
  );
}
