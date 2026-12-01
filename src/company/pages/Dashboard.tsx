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
 *
 * The current MVP exposes only the core Company dashboard. Advanced analytics
 * and interview tooling are deferred; the UI renders only the permitted core data.
 */
export default function Dashboard() {
  const { org, role, can, isVerified } = useCompany();
  const dash = useRpcQuery<CompanyDashboard>('company_dashboard', { p_org: org?.org_id }, { skip: !org });
  if (dash.error) return <ErrorState message={dash.error} onRetry={dash.reload} />;

  const d = dash.data;
  const apps = d?.applications;
  const canSeeCandidates = can('applicant.view');

  return (
    <div className="stack-lg">
      <PageHeader
        title={d ? `${d.organization.name}` : 'Dashboard'}
        subtitle={
          role
            ? `You are signed in as ${ORG_ROLE_LABEL[role].toLowerCase()}. ${describeRole(role)}`
            : undefined
        }
        actions={
          can('job.write') ? (
            <Link className="btn-primary btn-sm" to="/company/jobs/new">
              Post a job
            </Link>
          ) : undefined
        }
      />

      {!isVerified && (
        <div className="banner banner-warn">
          <span className="banner-grow">
            <strong className="block">Your business is not verified yet.</strong>
            You can draft vacancies and set up your team now. Publishing a job unlocks once Hiriza has approved your organization.
          </span>
          <Link className="btn-secondary btn-sm" to="/company/profile">
            Check verification
          </Link>
        </div>
      )}

      {/* Headline figures */}
      {dash.loading && !d ? (
        <TileSkeleton count={4} />
      ) : (
        d && (
          <div className="tile-grid">
            <Tile
              label="Live jobs"
              value={d.jobs.published}
              note={`${d.jobs.pending_review} in review · ${d.jobs.rejected} need changes · ${d.jobs.draft} draft · ${d.jobs.expired} expired`}
              to={can('analytics.view') ? '/company/jobs' : undefined}
            />
            {canSeeCandidates && apps && (
              <Tile
                label="New applications"
                value={apps.new}
                note={`${apps.last_7_days} in the last 7 days`}
                accent="violet"
                to="/company/applicants?status=submitted"
              />
            )}
            {canSeeCandidates && apps && (
              <Tile
                label="In the pipeline"
                value={apps.in_review + apps.shortlisted + apps.interview + apps.offer}
                note={`${apps.shortlisted} shortlisted, ${apps.interview} interviewing`}
                accent="amber"
                to="/company/applicants"
              />
            )}
          </div>
        )
      )}

      {d && d.candidates && (
        <div className="tile-grid">
          <Tile label="Interested candidates" value={d.candidates.interested} note="Distinct people who applied" accent="violet" />
          <Tile label="Shortlisted" value={d.candidates.shortlisted} note="Reached shortlist or later" />
          <Tile label="Hired" value={apps?.hired ?? 0} note="All time" accent="success" />
        </div>
      )}

      {d && d.views && d.team && (
        <div className="tile-grid">
          <Tile label="Job views" value={d.views.last_30_days.toLocaleString()} note={`${d.views.total.toLocaleString()} all time`} />
          <Tile
            label="Team"
            value={d.team.members}
            note={d.team.pending_invitations > 0 ? `${d.team.pending_invitations} invitation pending` : 'No pending invitations'}
          />
          <Tile label="Total jobs" value={d.jobs.total} note={`${d.jobs.closed} closed`} />
        </div>
      )}

      <div className="grid gap-5 lg:grid-cols-2">
        {/* Recent applications */}
        {canSeeCandidates ? (
          <Card
            title="Latest applications"
            action={
              <Link className="btn-quiet btn-sm" to="/company/applicants">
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
                      to={`/company/applicants/${a.application_id}`}
                      className="row justify-between rounded-xl border border-line p-3 hover:bg-mist"
                    >
                      <span className="row min-w-0">
                        <Avatar name={a.candidate_name} size={34} />
                        <span className="min-w-0">
                          <strong className="block truncate text-sm">
                            {a.candidate_name ?? 'Candidate'}
                          </strong>
                          <span className="muted-sm block truncate">{a.job_title}</span>
                        </span>
                      </span>
                      <span className="row">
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
                    <Link className="btn-primary btn-sm" to="/company/jobs/new">
                      Post a job
                    </Link>
                  ) : undefined
                }
              />
            )}
          </Card>
        ) : (
          <Card title="Your access">
            <p className="text-sm text-muted">
              {role === 'analyst'
                ? 'Advanced analytics and candidate discovery are deferred from the current Company MVP. You can access the core company and job summary.'
                : 'Interview scheduling and assigned interview tools are deferred from the current Company MVP.'}
            </p>
          </Card>
        )}
      </div>

      {/* Activity */}
      {can('audit.view') && d && d.recent_activity.length > 0 && (
        <Card
          title="Recent activity"
          action={
            <Link className="btn-quiet btn-sm" to="/company/settings#activity">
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
