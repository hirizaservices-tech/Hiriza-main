import { useState } from 'react';
import { useCompany } from '../CompanyProvider';
import { useRpcQuery } from '../useRpc';
import {
  BarChart,
  Card,
  Chip,
  EmptyState,
  ErrorState,
  FunnelChart,
  IconChart,
  JobStatusChip,
  Loading,
  PageHeader,
  Tile,
  TileSkeleton,
  formatDate,
} from '../components/kit';
import type {
  CompanyFunnel,
  CompanyJobRow,
  JobPerformanceRow,
  TimeseriesPoint,
} from '../../types/domain';

const WINDOWS = [
  { days: 30, label: 'Last 30 days' },
  { days: 90, label: 'Last 90 days' },
  { days: 180, label: 'Last 6 months' },
  { days: 365, label: 'Last year' },
];

/**
 * Recruitment reporting.
 *
 * Available to the analyst role as well as the recruiting roles, and
 * deliberately free of candidate names: everything here is a count, a rate or a
 * vacancy. company_funnel() and company_job_performance() both require only
 * analytics.view, which is exactly the point of having that role.
 */
export default function Analytics() {
  const { org, can } = useCompany();
  const [days, setDays] = useState(90);
  const [jobId, setJobId] = useState('');

  const jobs = useRpcQuery<CompanyJobRow[]>(
    'company_list_jobs',
    { p_org: org?.org_id, p_status: null },
    { skip: !org },
  );
  const funnel = useRpcQuery<CompanyFunnel>(
    'company_funnel',
    { p_org: org?.org_id, p_job: jobId || null, p_days: days },
    { skip: !org },
  );
  const series = useRpcQuery<TimeseriesPoint[]>(
    'company_timeseries',
    { p_org: org?.org_id, p_days: Math.min(days, 90) },
    { skip: !org },
  );
  const performance = useRpcQuery<JobPerformanceRow[]>(
    'company_job_performance',
    { p_org: org?.org_id, p_days: days },
    { skip: !org },
  );

  if (!can('analytics.view')) {
    return <ErrorState message="Your role does not include reporting." />;
  }

  const f = funnel.data;
  const rates = f?.rates;
  const points = (series.data ?? []).map((p) => ({
    day: p.day,
    primary: p.applications,
    secondary: p.views,
  }));
  const perf = performance.data ?? [];
  const hasAnything = (f?.stages ?? []).some((s) => s.count > 0);

  return (
    <div className="stack-lg">
      <PageHeader
        title="Analytics"
        subtitle="How your vacancies are performing, and where candidates drop out of your process."
      />

      <div className="filter-bar">
        <div className="filter-field">
          <label htmlFor="an-window">Period</label>
          <select
            id="an-window"
            className="input"
            value={days}
            onChange={(e) => setDays(Number(e.target.value))}
          >
            {WINDOWS.map((w) => (
              <option key={w.days} value={w.days}>
                {w.label}
              </option>
            ))}
          </select>
        </div>
        <div className="filter-field filter-grow">
          <label htmlFor="an-job">Vacancy</label>
          <select id="an-job" className="input" value={jobId} onChange={(e) => setJobId(e.target.value)}>
            <option value="">All vacancies</option>
            {(jobs.data ?? []).map((j) => (
              <option key={j.job_id} value={j.job_id}>
                {j.title}
              </option>
            ))}
          </select>
        </div>
      </div>

      {funnel.error ? (
        <ErrorState message={funnel.error} onRetry={funnel.reload} />
      ) : funnel.loading && !f ? (
        <TileSkeleton count={4} />
      ) : !hasAnything ? (
        <EmptyState
          icon={<IconChart />}
          title="Nothing to report yet"
          text="Once a published vacancy starts getting views and applications, the funnel and the conversion rates appear here."
        />
      ) : (
        <>
          <div className="tile-grid">
            <Tile
              label="View to application"
              value={rates?.view_to_application != null ? `${rates.view_to_application}%` : '—'}
              note="How many viewers go on to apply"
            />
            <Tile
              label="Application to shortlist"
              value={rates?.application_to_shortlist != null ? `${rates.application_to_shortlist}%` : '—'}
              note="How selective your first pass is"
              accent="violet"
            />
            <Tile
              label="Interview to offer"
              value={rates?.interview_to_offer != null ? `${rates.interview_to_offer}%` : '—'}
              note="How often an interview leads to an offer"
              accent="amber"
            />
            <Tile
              label="Median time to hire"
              value={f?.median_days_to_hire != null ? `${f.median_days_to_hire} days` : '—'}
              note="From application to hire"
              accent="success"
            />
          </div>

          <Card title={`Hiring funnel${jobId ? ' for this vacancy' : ''}`}>
            {f && <FunnelChart stages={f.stages} />}
            <p className="muted-sm mt-4">
              Each stage counts everyone who reached it at any point, taken from the application
              history, so somebody who has since moved on still counts.
            </p>
            {rates && (
              <dl className="mt-4 grid gap-3 sm:grid-cols-3">
                {[
                  ['Shortlist to interview', rates.shortlist_to_interview],
                  ['Offer to hire', rates.offer_to_hire],
                  ['Application to hire', rates.application_to_hire],
                ].map(([label, value]) => (
                  <div key={label as string} className="rounded-xl border border-line p-3">
                    <dt className="tile-label">{label}</dt>
                    <dd className="mt-1 font-display text-lg font-bold">
                      {value != null ? `${value}%` : '—'}
                    </dd>
                  </div>
                ))}
              </dl>
            )}
          </Card>

          <Card title={`Applications and views, last ${Math.min(days, 90)} days`}>
            {series.loading && points.length === 0 ? (
              <Loading label="Loading the chart" rows={2} />
            ) : series.error ? (
              <ErrorState message={series.error} onRetry={series.reload} />
            ) : (
              <BarChart points={points} primaryLabel="Applications" secondaryLabel="Views" />
            )}
          </Card>

          <Card title="Vacancy performance">
            {performance.loading && perf.length === 0 ? (
              <Loading label="Loading vacancy performance" rows={3} />
            ) : performance.error ? (
              <ErrorState message={performance.error} onRetry={performance.reload} />
            ) : perf.length === 0 ? (
              <EmptyState title="No vacancies yet" text="Publish a vacancy to start collecting figures." />
            ) : (
              <div className="table-wrap" style={{ border: 'none' }}>
                <table className="dtable">
                  <caption className="sr-only">Performance of each vacancy</caption>
                  <thead>
                    <tr>
                      <th scope="col">Vacancy</th>
                      <th scope="col">Status</th>
                      <th scope="col" className="dtable-num">Views</th>
                      <th scope="col" className="dtable-num">Applied</th>
                      <th scope="col" className="dtable-num">Shortlisted</th>
                      <th scope="col" className="dtable-num">Interviewed</th>
                      <th scope="col" className="dtable-num">Hired</th>
                      <th scope="col" className="dtable-num">Apply rate</th>
                      <th scope="col" className="dtable-num">Days to shortlist</th>
                    </tr>
                  </thead>
                  <tbody>
                    {perf.map((r) => (
                      <tr key={r.job_id}>
                        <td className="max-w-[14rem]">
                          <span className="block truncate font-semibold">{r.title}</span>
                          {r.published_at && (
                            <span className="muted-sm">Published {formatDate(r.published_at)}</span>
                          )}
                        </td>
                        <td>
                          <JobStatusChip status={r.status} />
                        </td>
                        <td className="dtable-num">{r.views.toLocaleString()}</td>
                        <td className="dtable-num">{r.applications.toLocaleString()}</td>
                        <td className="dtable-num">{r.shortlisted}</td>
                        <td className="dtable-num">{r.interviewed}</td>
                        <td className="dtable-num">
                          {r.hired > 0 ? <Chip tone="good">{r.hired}</Chip> : '0'}
                        </td>
                        <td className="dtable-num">
                          {r.conversion_rate != null ? `${r.conversion_rate}%` : '—'}
                        </td>
                        <td className="dtable-num">
                          {r.avg_days_to_shortlist != null ? r.avg_days_to_shortlist : '—'}
                        </td>
                      </tr>
                    ))}
                  </tbody>
                </table>
              </div>
            )}
          </Card>
        </>
      )}
    </div>
  );
}
