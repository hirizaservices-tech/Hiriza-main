import { Link } from 'react-router-dom';
import { useCompany } from '../CompanyProvider';
import { useRpcQuery } from '../useRpc';
import {
  ApplicationStatusChip,
  Avatar,
  Card,
  EmptyState,
  ErrorState,
  IconBriefcase,
  IconExternal,
  Loading,
  PageHeader,
  Tile,
  TileSkeleton,
  relativeTime,
} from '../components/kit';
import {
  ORG_ROLE_LABEL,
  type CompanyDashboard,
} from '../../types/domain';

/**
 * The recruitment overview. Every number comes from company_dashboard(), which
 * counts real rows; nothing on this page is estimated or placeheld.
 */
export default function Dashboard() {
  const { org, role, basePath, can, isVerified } = useCompany();
  const dash = useRpcQuery<CompanyDashboard>('company_dashboard', { p_org: org?.org_id }, { skip: !org });
  if (dash.error) return <ErrorState message={dash.error} onRetry={dash.reload} />;

  const d = dash.data;
  const apps = d?.applications;
  const canSeeCandidates = can('applicant.view');
  const inPipeline = apps ? apps.in_review + apps.shortlisted + apps.interview + apps.offer : 0;

  const pipelineStages = apps
    ? [
        { label: 'New', count: apps.new, tone: '' },
        { label: 'In review', count: apps.in_review, tone: '' },
        { label: 'Shortlisted', count: apps.shortlisted, tone: '' },
        { label: 'Interview', count: apps.interview, tone: 'violet' },
        { label: 'Offer', count: apps.offer, tone: 'violet' },
        { label: 'Hired', count: apps.hired, tone: 'violet' },
      ]
    : [];
  const maxStage = Math.max(1, ...pipelineStages.map((s) => s.count));

  return (
    <div className="stack-lg">
      <PageHeader
        title={d ? d.organization.name : 'Dashboard'}
        subtitle={
          role
            ? `Signed in as ${ORG_ROLE_LABEL[role].toLowerCase()}. ${describeRole(role)}`
            : undefined
        }
        actions={
          <div className="row">
            {canSeeCandidates && (
              <Link className="btn-secondary btn-sm" to={`${basePath}/applicants`}>
                Review applicants
              </Link>
            )}
            {can('job.write') && (
              <Link className="btn-primary btn-sm" to={`${basePath}/jobs/new`}>
                Post a job
              </Link>
            )}
          </div>
        }
      />

      {!isVerified && (
        <div className="banner banner-warn">
          <span className="banner-grow">
            <strong className="block">Your business is not verified yet.</strong>
            You can draft vacancies and set up your team now. Publishing a job unlocks once Hiriza has approved your organization.
          </span>
          <Link className="btn-secondary btn-sm" to={`${basePath}/profile`}>
            Check verification
          </Link>
        </div>
      )}

      {/* Primary KPI strip */}
      {dash.loading && !d ? (
        <TileSkeleton count={4} />
      ) : (
        d && (
          <div className="tile-grid">
            <Tile
              label="Live jobs"
              value={d.jobs.published}
              note={`${d.jobs.pending_review} in review · ${d.jobs.draft} draft · ${d.jobs.rejected} need changes`}
              to={can('analytics.view') ? `${basePath}/jobs` : undefined}
            />
            {canSeeCandidates && apps && (
              <Tile
                label="New applications"
                value={apps.new}
                note={`${apps.last_7_days} received in last 7 days`}
                to={`${basePath}/applicants?status=submitted`}
              />
            )}
            {canSeeCandidates && apps && (
              <Tile
                label="In the pipeline"
                value={inPipeline}
                note={`${apps.shortlisted} shortlisted · ${apps.interview} interviewing`}
                to={`${basePath}/applicants`}
              />
            )}
            {canSeeCandidates && apps ? (
              <Tile
                label="Hired"
                value={apps.hired}
                note={`${d.candidates?.interested ?? 0} total applicants`}
              />
            ) : (
              d.views && (
                <Tile
                  label="Job views (30d)"
                  value={d.views.last_30_days.toLocaleString()}
                  note={`${d.views.total.toLocaleString()} all time`}
                />
              )
            )}
          </div>
        )
      )}

      <div className="grid gap-5 lg:grid-cols-2">
        {/* Recent applications */}
        {canSeeCandidates ? (
          <Card
            title="Latest applications"
            action={
              <Link className="btn-quiet btn-sm" to={`${basePath}/applicants`}>
                View all
              </Link>
            }
          >
            {dash.loading && !d ? (
              <Loading rows={3} label="Loading applications" />
            ) : d && d.recent_applications.length > 0 ? (
              <ul className="stack-sm">
                {d.recent_applications.map((a) => (
                  <li key={a.application_id}>
                    <Link
                      to={`${basePath}/applicants/${a.application_id}`}
                      className="row justify-between rounded-xl border border-line p-3 transition-colors hover:bg-mist"
                    >
                      <span className="row min-w-0">
                        <Avatar name={a.candidate_name} size={34} />
                        <span className="min-w-0">
                          <strong className="block truncate text-sm text-ink">
                            {a.candidate_name ?? 'Candidate'}
                          </strong>
                          <span className="muted-sm block truncate">{a.job_title}</span>
                        </span>
                      </span>
                      <span className="row shrink-0">
                        <ApplicationStatusChip status={a.status} />
                        <span className="muted-sm hidden sm:inline">{relativeTime(a.applied_at)}</span>
                      </span>
                    </Link>
                  </li>
                ))}
              </ul>
            ) : (
              <EmptyState
                icon={<IconBriefcase />}
                title="No applications yet"
                text={
                  isVerified
                    ? 'Publish a vacancy and applications will appear here as candidates apply.'
                    : 'Once your business is verified you can publish a vacancy, and applications will appear here.'
                }
                action={
                  can('job.write') ? (
                    <Link className="btn-primary btn-sm" to={`${basePath}/jobs/new`}>
                      Post a job
                    </Link>
                  ) : undefined
                }
              />
            )}
          </Card>
        ) : (
          <Card title="Your access">
            <p className="text-sm text-body">
              {role === 'analyst'
                ? 'Advanced analytics and candidate discovery are deferred from the current Company MVP. You can access the core company and job summary.'
                : 'Interview scheduling and assigned interview tools are deferred from the current Company MVP.'}
            </p>
          </Card>
        )}

        {/* Recruitment pipeline & workspace summary */}
        {canSeeCandidates && apps ? (
          <Card
            title="Recruitment pipeline"
            action={
              <Link className="btn-quiet btn-sm" to={`${basePath}/applicants`}>
                Open pipeline
              </Link>
            }
          >
            <div className="funnel">
              {pipelineStages.map((s) => (
                <div key={s.label} className="funnel-row">
                  <span className="funnel-label">{s.label}</span>
                  <div className="funnel-track">
                    <div
                      className="funnel-fill"
                      data-tone={s.tone || undefined}
                      style={{ width: s.count > 0 ? `${Math.max(8, Math.round((s.count / maxStage) * 100))}%` : '0%' }}
                    >
                      {s.count > 0 ? s.count : ''}
                    </div>
                  </div>
                  <span className="funnel-value text-sm text-ink">{s.count}</span>
                </div>
              ))}
            </div>
            {d && d.views && d.team && (
              <dl className="mt-5 grid grid-cols-3 gap-3 border-t border-line pt-4 text-center">
                <div>
                  <dt className="muted-sm">Job views (30d)</dt>
                  <dd className="mt-0.5 font-display text-base font-bold text-ink">{d.views.last_30_days.toLocaleString()}</dd>
                </div>
                <div>
                  <dt className="muted-sm">Team members</dt>
                  <dd className="mt-0.5 font-display text-base font-bold text-ink">{d.team.members}</dd>
                </div>
                <div>
                  <dt className="muted-sm">Total jobs</dt>
                  <dd className="mt-0.5 font-display text-base font-bold text-ink">{d.jobs.total}</dd>
                </div>
              </dl>
            )}
          </Card>
        ) : (
          d && d.views && d.team && (
            <Card title="Workspace summary">
              <dl className="grid grid-cols-3 gap-3 text-center">
                <div>
                  <dt className="muted-sm">Job views (30d)</dt>
                  <dd className="mt-0.5 font-display text-base font-bold text-ink">{d.views.last_30_days.toLocaleString()}</dd>
                </div>
                <div>
                  <dt className="muted-sm">Team members</dt>
                  <dd className="mt-0.5 font-display text-base font-bold text-ink">{d.team.members}</dd>
                </div>
                <div>
                  <dt className="muted-sm">Total jobs</dt>
                  <dd className="mt-0.5 font-display text-base font-bold text-ink">{d.jobs.total}</dd>
                </div>
              </dl>
            </Card>
          )
        )}
      </div>

      {/* Activity */}
      {can('audit.view') && d && d.recent_activity.length > 0 && (
        <Card
          title="Recent activity"
          action={
            <Link className="btn-quiet btn-sm" to={`${basePath}/settings#activity`}>
              Full log <IconExternal />
            </Link>
          }
        >
          <ul className="timeline">
            {d.recent_activity.map((a, i) => (
              <li key={`${a.created_at}-${i}`} className="timeline-item">
                <p className="text-sm">
                  <strong>{a.actor_name ?? 'Someone'}</strong> {describeAction(a.action)}
                </p>
                <p className="muted-sm">{relativeTime(a.created_at)}</p>
              </li>
            ))}
          </ul>
        </Card>
      )}
    </div>
  );
}

function describeRole(role: string): string {
  switch (role) {
    case 'owner':
      return 'You have full control of this organization.';
    case 'company_admin':
      return 'You can manage the organization, the team and all hiring.';
    case 'recruiter':
      return 'You can write and publish vacancies, and run the pipeline.';
    case 'hiring_manager':
      return 'You can review candidate applications and hiring decisions.';
    case 'interviewer':
      return 'Interview tools are deferred from the current Company MVP.';
    case 'analyst':
      return 'Advanced analytics are deferred from the current Company MVP.';
    default:
      return '';
  }
}

/** Turns an audit action key into a readable phrase. */
export function describeAction(action: string): string {
  const map: Record<string, string> = {
    'organization.created': 'created the organization',
    'organization.updated': 'updated the company profile',
    'organization.verification_requested': 'requested business verification',
    'organization.document_added': 'uploaded a verification document',
    'organization.member_invited': 'invited a team member',
    'organization.member_joined': 'joined the team',
    'organization.invitation_revoked': 'withdrew an invitation',
    'organization.member_role_changed': "changed a member's role",
    'organization.member_status_changed': "changed a member's status",
    'organization.ownership_transferred': 'transferred ownership',
    'organization.reviewed': 'had the business reviewed by Hiriza',
    'job.created': 'created a vacancy',
    'job.updated': 'edited a vacancy',
    'job.status_changed': 'changed a vacancy status',
    'job.duplicated': 'duplicated a vacancy',
    'job.screening_updated': 'updated screening questions',
    'application.status_changed': 'moved an application',
    'interview.scheduled': 'scheduled an interview',
    'interview.rescheduled': 'rescheduled an interview',
    'interview.status_changed': 'changed an interview status',
    'interview.interviewer_assigned': 'assigned an interviewer',
    'interview.interviewer_unassigned': 'removed an interviewer',
    'interview.evaluation_submitted': 'submitted an interview evaluation',
    'pool.created': 'created a shortlist',
    'pool.deleted': 'deleted a shortlist',
    'pool.candidate_added': 'saved a candidate',
    'pool.candidate_removed': 'removed a saved candidate',
    'resume.opened': 'opened a resume',
  };
  return map[action] ?? action.replace(/[._]/g, ' ');
}
