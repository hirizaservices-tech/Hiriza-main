import { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { useCompany } from '../CompanyProvider';
import { openResume, useRpcAction, useRpcQuery } from '../useRpc';
import {
  ApplicationStatusChip,
  Avatar,
  Card,
  Chip,
  CopyButton,
  Dialog,
  EmptyState,
  ErrorState,
  Flash,
  Form,
  FormRow,
  IconDoc,
  IconExternal,
  Loading,
  PageHeader,
  Tabs,
  formatDate,
  formatDateTime,
  relativeTime,
} from '../components/kit';
import {
  APPLICATION_STATUS_LABEL,
  applicationTransitionAllowed,
  type ApplicationEligibility,
  type EligibilityStatus,
  type ApplicationDetail,
  type ApplicationStatus,
} from '../../types/domain';

type Tone = 'good' | 'warn' | 'bad' | 'info' | 'neutral';
const ELIGIBILITY_OVERALL: Record<ApplicationEligibility['overall'], { label: string; tone: Tone }> = {
  meets_all: { label: 'Meets every listed requirement', tone: 'good' },
  review: { label: 'Worth a closer look', tone: 'warn' },
  gaps: { label: 'Has gaps', tone: 'warn' }, // skill gaps are apricot, never red
};
const ELIGIBILITY_LABEL: Record<EligibilityStatus, string> = {
  met: 'Met', partial: 'Partly', not_met: 'Not met', unknown: 'Not stated', not_required: '—',
};
const ELIGIBILITY_TONE: Record<EligibilityStatus, Tone> = {
  met: 'good', partial: 'warn', not_met: 'warn', unknown: 'neutral', not_required: 'neutral',
};
type Tab = 'profile' | 'screening' | 'assessments' | 'history' | 'notes';

/**
 * One application, in full. This is the screen a recruiter spends the most time
 * on, so everything needed to make a decision is here: the profile, the
 * screening answers, Hiriza assessment results, the resume, the history of who
 * moved what, and the team's internal notes.
 *
 * Opening the resume goes through company-resume-url. The Edge Function invokes
 * company_request_resume() as the caller, records access, then creates a short-lived URL.
 */
export default function ApplicantDetail() {
  const { applicationId } = useParams<{ applicationId: string }>();
  const { org, basePath, can } = useCompany();
  const { run, busy } = useRpcAction();

  const [tab, setTab] = useState<Tab>('profile');
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [move, setMove] = useState<ApplicationStatus | null>(null);
  const [note, setNote] = useState('');
  const [candidateMessage, setCandidateMessage] = useState('');
  const [newNote, setNewNote] = useState('');
  const [resumeBusy, setResumeBusy] = useState(false);

  const detail = useRpcQuery<ApplicationDetail>(
    'company_get_application',
    { p_app: applicationId },
    { skip: !applicationId },
  );

  if (detail.loading && !detail.data) return <Loading label="Loading this application" rows={5} />;
  if (detail.error) return <ErrorState message={detail.error} onRetry={detail.reload} />;
  if (!detail.data) return <ErrorState message="That application could not be found." />;

  const { application: app, job, candidate, assessments, screening_answers, history, notes } = detail.data;
  const eligibility = detail.data.eligibility ?? null;

  const nextStages = (Object.keys(APPLICATION_STATUS_LABEL) as ApplicationStatus[]).filter(
    (s) => s !== app.status && applicationTransitionAllowed(app.status, s, 'company'),
  );

  async function doMove() {
    if (!move) return;
    const res = await run(
      'company_set_application_status',
      {
        p_app: applicationId,
        p_status: move,
        p_note: note || null,
        p_candidate_message: candidateMessage || null,
      },
      'We could not move this application.',
    );
    setMove(null);
    setNote('');
    setCandidateMessage('');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({
      tone: 'success',
      text: `Moved to ${APPLICATION_STATUS_LABEL[move].toLowerCase()}. ${candidate.full_name ?? 'The candidate'} can see this on their dashboard.`,
    });
    detail.reload();
  }

  async function rate(value: number) {
    const res = await run(
      'company_rate_application',
      { p_app: applicationId, p_rating: value },
      'We could not save that rating.',
    );
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    detail.reload();
  }

  async function addNote() {
    if (newNote.trim().length === 0) return;
    const res = await run(
      'company_add_application_note',
      { p_app: applicationId, p_body: newNote },
      'We could not save that note.',
    );
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setNewNote('');
    detail.reload();
  }

  async function viewResume() {
    if (!org) return;
    setResumeBusy(true);
    const res = await openResume(org.org_id, candidate.id);
    setResumeBusy(false);
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    window.open(res.url, '_blank', 'noopener,noreferrer');
  }


  return (
    <div className="stack-lg">
      <PageHeader
        title={candidate.full_name ?? 'Candidate'}
        subtitle={`Applied for ${job.title} · ${relativeTime(app.applied_at)}`}
        actions={
          <Link className="btn-quiet btn-sm" to={`${basePath}/applicants`}>
            Back to applicants
          </Link>
        }
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      <div className="row justify-between">
        <div className="row">
          <ApplicationStatusChip status={app.status} />
          {app.source !== 'direct' && <Chip tone="violet">{app.source}</Chip>}
          <span className="muted-sm">Last change {relativeTime(app.status_changed_at)}</span>
        </div>
        {can('applicant.decide') && (
          <div className="row">
            {app.has_resume && (
              <button className="btn-secondary btn-sm" disabled={resumeBusy} onClick={() => void viewResume()}>
                <IconDoc /> {resumeBusy ? 'Opening…' : 'Resume'}
              </button>
            )}
            {nextStages.map((s) => (
              <button
                key={s}
                className={
                  s === 'rejected'
                    ? 'btn-quiet btn-sm'
                    : s === 'hired' || s === 'shortlisted'
                      ? 'btn-primary btn btn-sm'
                      : 'btn-secondary btn-sm'
                }
                onClick={() => setMove(s)}
              >
                {moveLabel(s)}
              </button>
            ))}
          </div>
        )}
      </div>

      {app.candidate_message && (
        <div className="banner banner-info">
          <span className="banner-grow">
            <strong className="block">Message shown to the candidate</strong>
            {app.candidate_message}
          </span>
        </div>
      )}

      <div className="grid gap-5 lg:grid-cols-[minmax(0,2fr)_minmax(0,1fr)]">
        <div className="stack">
          <Tabs
            label="Application sections"
            active={tab}
            onChange={setTab}
            tabs={[
              { key: 'profile', label: 'Profile' },
              { key: 'screening', label: 'Screening', count: screening_answers.length },
              { key: 'assessments', label: 'Assessments', count: assessments.length },
              { key: 'history', label: 'History', count: history.length },
              { key: 'notes', label: 'Team notes', count: notes.length },
            ]}
          />

          {tab === 'profile' && (
            <Card>
              <div className="row items-start">
                <Avatar name={candidate.full_name} size={56} />
                <div className="min-w-0 flex-1">
                  <h2 className="font-display text-lg font-bold">{candidate.full_name ?? 'Candidate'}</h2>
                  <p className="listing-meta">
                    {candidate.career_track && <span>{candidate.career_track}</span>}
                    {candidate.location && <span>{candidate.location}</span>}
                    {candidate.email && (
                      <span className="inline-flex items-center gap-1">
                        {candidate.email}
                        <CopyButton value={candidate.email} label="Copy email" />
                      </span>
                    )}
                    {candidate.phone && <span>{candidate.phone}</span>}
                    {!candidate.email && !candidate.phone && <span>Contact details hidden until shortlisted</span>}
                  </p>
                  <div className="row mt-2">
                    {[
                      ['GitHub', candidate.github_url],
                      ['LinkedIn', candidate.linkedin_url],
                      ['Portfolio', candidate.portfolio_url],
                    ]
                      .filter(([, url]) => url)
                      .map(([label, url]) => (
                        <a
                          key={label as string}
                          className="btn-quiet btn-sm"
                          href={url as string}
                          target="_blank"
                          rel="noopener noreferrer nofollow"
                        >
                          {label} <IconExternal />
                        </a>
                      ))}
                  </div>
                </div>
              </div>

              {candidate.bio && <p className="mt-5 whitespace-pre-wrap text-sm text-muted">{candidate.bio}</p>}

              <dl className="mt-5 grid gap-4 sm:grid-cols-2">
                <Detail label="College" value={candidate.college} />
                <Detail label="Degree" value={[candidate.degree, candidate.branch].filter(Boolean).join(' · ')} />
                <Detail label="Graduating" value={candidate.graduation_year?.toString()} />
                <Detail label="Applied" value={formatDate(app.applied_at)} />
              </dl>

              {candidate.skills.length > 0 && (
                <div className="mt-5">
                  <p className="tile-label">Skills</p>
                  <div className="row mt-2">
                    {candidate.skills.map((s) => (
                      <Chip key={s} tone="info">
                        {s}
                      </Chip>
                    ))}
                  </div>
                </div>
              )}

              {app.cover_note && (
                <div className="mt-5 rounded-xl border border-line bg-mist p-4">
                  <p className="tile-label">Cover note</p>
                  <p className="mt-1.5 whitespace-pre-wrap text-sm">{app.cover_note}</p>
                </div>
              )}

              {candidate.experiences.length > 0 && (
                <section className="mt-6">
                  <h3 className="font-display text-base font-bold">Experience</h3>
                  <ul className="stack-sm mt-2">
                    {candidate.experiences.map((e, i) => (
                      <li key={i} className="rounded-xl border border-line p-3">
                        <p className="text-sm font-semibold">
                          {e.role_title} · {e.organization}
                        </p>
                        <p className="muted-sm">
                          {formatDate(e.start_date)} – {e.end_date ? formatDate(e.end_date) : 'present'}
                        </p>
                        {e.description && <p className="mt-1.5 whitespace-pre-wrap text-sm text-muted">{e.description}</p>}
                      </li>
                    ))}
                  </ul>
                </section>
              )}

              {candidate.projects.length > 0 && (
                <section className="mt-6">
                  <h3 className="font-display text-base font-bold">Projects</h3>
                  <ul className="stack-sm mt-2">
                    {candidate.projects.map((p, i) => (
                      <li key={i} className="rounded-xl border border-line p-3">
                        <p className="text-sm font-semibold">{p.title}</p>
                        {p.description && <p className="mt-1 whitespace-pre-wrap text-sm text-muted">{p.description}</p>}
                        {p.url && (
                          <a
                            className="mt-1.5 inline-flex items-center gap-1 text-sm text-brand underline"
                            href={p.url}
                            target="_blank"
                            rel="noopener noreferrer nofollow"
                          >
                            View project <IconExternal />
                          </a>
                        )}
                      </li>
                    ))}
                  </ul>
                </section>
              )}
            </Card>
          )}

          {tab === 'screening' && (
            <Card title="Screening answers">
              {screening_answers.length === 0 ? (
                <EmptyState title="No screening questions" text="This vacancy did not ask any." />
              ) : (
                <ol className="stack">
                  {screening_answers.map((a, i) => (
                    <li key={i}>
                      <p className="text-sm font-semibold">{a.prompt}</p>
                      <p className="mt-1 text-sm text-muted">
                        {a.answer_bool != null
                          ? a.answer_bool
                            ? 'Yes'
                            : 'No'
                          : a.answer_number != null
                            ? a.answer_number
                            : a.answer_text || <span className="muted-sm">No answer</span>}
                      </p>
                    </li>
                  ))}
                </ol>
              )}
            </Card>
          )}

          {tab === 'assessments' && (
            <Card title="Hiriza assessment results">
              <p className="muted-sm">
                Only verified, non-simulated results are shown. These come from the candidate's own
                assessments on the platform.
              </p>
              {assessments.length === 0 ? (
                <div className="mt-4">
                  <EmptyState
                    title="No assessment results"
                    text="This candidate has not completed a scored Hiriza assessment yet."
                  />
                </div>
              ) : (
                <ul className="stack-sm mt-4">
                  {assessments.map((a, i) => (
                    <li key={i} className="rounded-xl border border-line p-3">
                      <div className="row justify-between">
                        <span>
                          <strong className="text-sm">
                            {a.kind === 'ai_interview' ? 'AI interview' : 'Online assessment'}
                          </strong>
                          {a.track && <span className="muted-sm"> · {a.track}</span>}
                        </span>
                        <Chip tone={(a.score ?? 0) >= 70 ? 'good' : 'neutral'}>
                          {a.score != null ? `${Math.round(a.score)} / 100` : 'Not scored'}
                        </Chip>
                      </div>
                      {a.dimension_scores && Object.keys(a.dimension_scores).length > 0 && (
                        <dl className="mt-2.5 grid gap-2 sm:grid-cols-2">
                          {Object.entries(a.dimension_scores).map(([k, v]) => (
                            <div key={k} className="row justify-between gap-2">
                              <dt className="muted-sm capitalize">{k.replace(/_/g, ' ')}</dt>
                              <dd className="text-sm font-semibold">{v}</dd>
                            </div>
                          ))}
                        </dl>
                      )}
                      <p className="muted-sm mt-2">{formatDate(a.created_at)}</p>
                    </li>
                  ))}
                </ul>
              )}
            </Card>
          )}

          {tab === 'history' && (
            <Card title="History">
              <ul className="timeline">
                {history.map((h, i) => (
                  <li key={i} className="timeline-item">
                    <p className="text-sm">
                      {h.from_status ? (
                        <>
                          Moved from <strong>{APPLICATION_STATUS_LABEL[h.from_status]}</strong> to{' '}
                          <strong>{APPLICATION_STATUS_LABEL[h.to_status]}</strong>
                        </>
                      ) : (
                        <>
                          Application <strong>submitted</strong>
                        </>
                      )}
                    </p>
                    <p className="muted-sm">
                      {h.actor_side === 'system'
                        ? 'Automatic'
                        : h.actor_side === 'candidate'
                          ? 'By the candidate'
                          : `By ${h.actor_name ?? 'a team member'}`}{' '}
                      · {formatDateTime(h.created_at)}
                    </p>
                    {h.note && <p className="mt-1 text-sm text-muted">{h.note}</p>}
                  </li>
                ))}
              </ul>
            </Card>
          )}

          {tab === 'notes' && (
            <Card title="Team notes">
              <p className="muted-sm">
                Visible to your hiring team only. The candidate never sees these.
              </p>
              <Form onSubmit={() => void addNote()} className="mt-4">
                <FormRow label="Add a note" htmlFor="note-body">
                  <textarea
                    id="note-body"
                    className="input"
                    rows={3}
                    value={newNote}
                    onChange={(e) => setNewNote(e.target.value)}
                    placeholder="Ask about the robotics simulator project."
                  />
                </FormRow>
                <div className="row justify-end">
                  <button className="btn-primary btn-sm" disabled={busy || newNote.trim().length === 0}>
                    {busy ? 'Saving…' : 'Add note'}
                  </button>
                </div>
              </Form>
              {notes.length > 0 && (
                <ul className="stack-sm mt-5">
                  {notes.map((n) => (
                    <li key={n.id} className="rounded-xl border border-line p-3">
                      <p className="whitespace-pre-wrap text-sm">{n.body}</p>
                      <p className="muted-sm mt-1.5">
                        {n.author_name ?? 'A team member'} · {relativeTime(n.created_at)}
                      </p>
                    </li>
                  ))}
                </ul>
              )}
            </Card>
          )}
        </div>

        {/* Side column */}
        <div className="stack">
          {eligibility && (
            <Card title="Eligibility">
              <p className="row">
                <Chip tone={ELIGIBILITY_OVERALL[eligibility.overall].tone} dot>
                  {ELIGIBILITY_OVERALL[eligibility.overall].label}
                </Chip>
                <span className="muted-sm">
                  {eligibility.met} of {eligibility.considered} requirements met
                </span>
              </p>
              <ul className="stack-sm mt-3">
                {eligibility.checks
                  .filter((c) => c.status !== 'not_required')
                  .map((c) => (
                    <li key={c.key} className="text-sm">
                      <span className="row justify-between gap-2">
                        <strong>{c.label}</strong>
                        <Chip tone={ELIGIBILITY_TONE[c.status]}>{ELIGIBILITY_LABEL[c.status]}</Chip>
                      </span>
                      <span className="muted-sm block">{c.detail}</span>
                    </li>
                  ))}
              </ul>
              <p className="muted-sm mt-3">Advisory, from the candidate's profile. Your team makes the decision.</p>
            </Card>
          )}

          <Card title="Contact">
            {candidate.contact_released ? (
              <ul className="stack-sm text-sm">
                {candidate.email && <li>{candidate.email}</li>}
                {candidate.phone && <li>{candidate.phone}</li>}
              </ul>
            ) : (
              <p className="text-sm text-muted">
                Email and phone are released when you shortlist this candidate. Until then, their
                contact details remain private.
              </p>
            )}
          </Card>



          <Card title="Your assessment">
            <p className="tile-label">Internal rating</p>
            <div className="row mt-2" role="group" aria-label="Rate this candidate from 1 to 5">
              {[1, 2, 3, 4, 5].map((n) => (
                <button
                  key={n}
                  className={app.internal_rating === n ? 'btn-primary btn btn-sm' : 'btn-secondary btn-sm'}
                  aria-pressed={app.internal_rating === n}
                  disabled={busy || !can('applicant.decide')}
                  onClick={() => void rate(n)}
                >
                  {n}
                </button>
              ))}
              {app.internal_rating != null && can('applicant.decide') && (
                <button className="btn-quiet btn-sm" disabled={busy} onClick={() => void rate(0)} title="Clear">
                  Clear
                </button>
              )}
            </div>
            <p className="muted-sm mt-2">Your team sees this. The candidate does not.</p>

            {app.rejection_reason && (
              <div className="mt-4 rounded-xl border border-line bg-mist p-3">
                <p className="tile-label">Recorded reason</p>
                <p className="mt-1 text-sm">{app.rejection_reason}</p>
              </div>
            )}
          </Card>

          <Card title="Resume">
            {app.has_resume ? (
              <>
                <button className="btn-primary btn-sm w-full" disabled={resumeBusy} onClick={() => void viewResume()}>
                  <IconDoc /> {resumeBusy ? 'Opening…' : 'Open resume'}
                </button>
                <p className="muted-sm mt-3">
                  This is the resume as it was when they applied. Every time someone on your team
                  opens it, the access is recorded and the candidate can see that record.
                </p>
              </>
            ) : (
              <p className="muted-sm">This candidate did not attach a resume.</p>
            )}
          </Card>
        </div>
      </div>

      {/* Move dialog */}
      <Dialog
        open={move !== null}
        title={move ? `Move to ${APPLICATION_STATUS_LABEL[move].toLowerCase()}` : ''}
        description={
          move === 'rejected'
            ? 'The candidate is told their application was not taken forward. Your internal reason stays internal.'
            : 'The candidate sees the new stage on their own dashboard straight away.'
        }
        onClose={() => setMove(null)}
        footer={
          <>
            <button className="btn-secondary btn-sm" onClick={() => setMove(null)} disabled={busy}>
              Cancel
            </button>
            <button
              className={`${move === 'rejected' ? 'btn-danger' : 'btn-primary'} btn btn-sm`}
              disabled={busy || (move === 'rejected' && note.trim().length < 3)}
              onClick={() => void doMove()}
            >
              {busy ? 'Working…' : 'Confirm'}
            </button>
          </>
        }
      >
        <Form onSubmit={() => void doMove()}>
          <FormRow
            label={move === 'rejected' ? 'Reason (internal)' : 'Note (optional)'}
            htmlFor="move-note"
            required={move === 'rejected'}
            hint="Added to the application history for your team."
          >
            <textarea
              id="move-note"
              className="input"
              rows={3}
              value={note}
              onChange={(e) => setNote(e.target.value)}
            />
          </FormRow>
          <FormRow
            label="Message to the candidate (optional)"
            htmlFor="move-message"
            hint="Shown on their dashboard with the new status. Keep it short and kind."
          >
            <textarea
              id="move-message"
              className="input"
              rows={3}
              value={candidateMessage}
              onChange={(e) => setCandidateMessage(e.target.value)}
              placeholder={
                move === 'shortlisted'
                  ? 'We would like to speak with you.'
                  : move === 'hired'
                    ? 'Welcome to the team.'
                    : ''
              }
            />
          </FormRow>
        </Form>
      </Dialog>


    </div>
  );
}

function Detail({ label, value }: { label: string; value?: string | null }) {
  return (
    <div>
      <dt className="tile-label">{label}</dt>
      <dd className="mt-0.5 text-sm">{value || '—'}</dd>
    </div>
  );
}

function moveLabel(s: ApplicationStatus): string {
  switch (s) {
    case 'in_review':
      return 'Mark in review';
    case 'shortlisted':
      return 'Shortlist';
    case 'interview':
      return 'Move to interview';
    case 'offer':
      return 'Make an offer';
    case 'hired':
      return 'Mark as hired';
    case 'rejected':
      return 'Reject';
    default:
      return APPLICATION_STATUS_LABEL[s];
  }
}
