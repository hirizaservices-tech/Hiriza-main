import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useCompany } from '../CompanyProvider';
import { useRpcAction, useRpcQuery } from '../useRpc';
import { formatSlot } from '../../lib/interviewSlots';
import {
  Avatar,
  Chip,
  Dialog,
  EmptyState,
  ErrorState,
  Flash,
  Form,
  FormRow,
  IconCalendar,
  IconExternal,
  InterviewStatusChip,
  Loading,
  PageHeader,
  Tabs,
  formatDateTime,
  relativeTime,
} from '../components/kit';
import { EvaluationDialog } from './interviewDialogs';
import {
  INTERVIEW_MODE_LABEL,
  INTERVIEW_RESPONSE_LABEL,
  INTERVIEW_STATUS_LABEL,
  RECOMMENDATION_LABEL,
  type CompanyInterviewRow,
  type InterviewEvaluation,
  type InterviewStatus,
} from '../../types/domain';

type Tab = 'upcoming' | 'past' | 'all';

/**
 * The interview schedule.
 *
 * What appears here depends on the role, and that is decided by
 * company_list_interviews(): someone with the interviewer role gets only the
 * rounds they are assigned to, everyone else with interview.manage gets the
 * whole organization's calendar. This page renders whatever came back.
 */
export default function Interviews() {
  const { org, can, role } = useCompany();
  const { run, busy } = useRpcAction();
  const [tab, setTab] = useState<Tab>('upcoming');
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [evaluating, setEvaluating] = useState<CompanyInterviewRow | null>(null);
  const [viewing, setViewing] = useState<CompanyInterviewRow | null>(null);
  const [rescheduling, setRescheduling] = useState<CompanyInterviewRow | null>(null);
  const [cancelling, setCancelling] = useState<CompanyInterviewRow | null>(null);
  const [newTime, setNewTime] = useState('');
  const [reason, setReason] = useState('');

  const interviews = useRpcQuery<CompanyInterviewRow[]>(
    'company_list_interviews',
    { p_org: org?.org_id, p_from: null, p_to: null, p_status: null },
    { skip: !org },
  );

  const rows = interviews.data ?? [];
  const now = Date.now();
  const upcoming = rows.filter(
    (r) => new Date(r.scheduled_at).getTime() >= now && !['cancelled', 'completed'].includes(r.status),
  );
  const past = rows.filter(
    (r) => new Date(r.scheduled_at).getTime() < now || ['cancelled', 'completed'].includes(r.status),
  );
  const shown = tab === 'upcoming' ? upcoming : tab === 'past' ? past : rows;

  async function setStatus(row: CompanyInterviewRow, status: InterviewStatus, why?: string) {
    const res = await run(
      'company_set_interview_status',
      { p_interview: row.interview_id, p_status: status, p_reason: why || null },
      'We could not update that interview.',
    );
    setCancelling(null);
    setReason('');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({
      tone: 'success',
      text:
        status === 'cancelled'
          ? 'Interview cancelled. The candidate has been told why.'
          : `Marked as ${INTERVIEW_STATUS_LABEL[status].toLowerCase()}.`,
    });
    interviews.reload();
  }

  async function reschedule() {
    if (!rescheduling || !newTime) return;
    const res = await run(
      'company_reschedule_interview',
      {
        p_interview: rescheduling.interview_id,
        p_scheduled_at: new Date(newTime).toISOString(),
        p_note: reason || null,
      },
      'We could not move that interview.',
    );
    setRescheduling(null);
    setNewTime('');
    setReason('');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: 'Interview moved. The candidate has been notified.' });
    interviews.reload();
  }

  // One click on a time the candidate suggested (0025). It moves the interview like
  // "Reschedule" does, which tells the candidate and clears their request.
  async function applySuggestedTime(r: CompanyInterviewRow, slot: string) {
    const res = await run(
      'company_reschedule_interview',
      { p_interview: r.interview_id, p_scheduled_at: slot, p_note: null },
      'We could not move that interview.',
    );
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    setFlash({ tone: 'success', text: `Moved to ${formatSlot(slot)}, as the candidate suggested. They have been notified.` });
    interviews.reload();
  }

  if (!can('interview.evaluate')) {
    return <ErrorState message="Your role does not include interviews." />;
  }

  return (
    <div className="stack-lg">
      <PageHeader
        title="Interviews"
        subtitle={
          role === 'interviewer'
            ? 'The interviews assigned to you, and your own evaluations.'
            : 'Schedule, reschedule and monitor interviews across your organization.'
        }
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      {role === 'interviewer' && (
        <div className="banner banner-info">
          <span className="banner-grow">
            As an interviewer you see only the rounds you are running, and only your own evaluation.
            Your colleagues' evaluations are not shown to you, so each assessment stays independent.
          </span>
        </div>
      )}

      <Tabs
        label="Filter interviews"
        active={tab}
        onChange={setTab}
        tabs={[
          { key: 'upcoming', label: 'Upcoming', count: upcoming.length },
          { key: 'past', label: 'Past', count: past.length },
          { key: 'all', label: 'All', count: rows.length },
        ]}
      />

      {interviews.loading && rows.length === 0 ? (
        <Loading label="Loading interviews" rows={3} />
      ) : interviews.error ? (
        <ErrorState message={interviews.error} onRetry={interviews.reload} />
      ) : shown.length === 0 ? (
        <EmptyState
          icon={<IconCalendar />}
          title={tab === 'upcoming' ? 'No interviews coming up' : 'Nothing here'}
          text={
            can('interview.manage')
              ? 'Schedule an interview from any application in the pipeline.'
              : 'Interviews assigned to you will appear here.'
          }
          action={
            can('applicant.view') ? (
              <Link className="btn-secondary btn-sm" to="/company/applicants">
                Open applicants
              </Link>
            ) : undefined
          }
        />
      ) : (
        <div className="stack-sm">
          {shown.map((r) => {
            const isPast = new Date(r.scheduled_at).getTime() < now;
            return (
              <article key={r.interview_id} className="listing">
                <div className="row justify-between gap-3">
                  <div className="row min-w-0 items-start">
                    <Avatar name={r.candidate_name} size={42} />
                    <div className="min-w-0">
                      <h2 className="listing-title truncate-1">
                        {r.candidate_name ?? 'Candidate'}
                      </h2>
                      <p className="listing-meta">
                        <span>{r.round_name}</span>
                        <span>{r.job_title}</span>
                        <span>{INTERVIEW_MODE_LABEL[r.mode]}</span>
                        <span>{r.duration_minutes} min</span>
                      </p>
                      <p className="listing-meta">
                        <span className="font-semibold">{formatDateTime(r.scheduled_at)}</span>
                        <span>{relativeTime(r.scheduled_at)}</span>
                      </p>
                      {r.interviewers.length > 0 && (
                        <p className="listing-meta">
                          <span>
                            {r.interviewers.map((i) => i.name ?? 'Interviewer').join(', ')}
                            {r.evaluation_count > 0 && ` · ${r.evaluation_count} evaluation(s) in`}
                          </span>
                        </p>
                      )}
                    </div>
                  </div>
                  <div className="row shrink-0 items-start">
                    <InterviewStatusChip status={r.status} />
                    {r.candidate_response && r.status !== 'cancelled' && r.status !== 'completed' && (
                      <Chip
                        tone={
                          r.candidate_response === 'accepted'
                            ? 'good'
                            : r.candidate_response === 'declined'
                              ? 'neutral'
                              : r.candidate_response === 'reschedule_requested'
                                ? 'warn'
                                : 'neutral'
                        }
                      >
                        {INTERVIEW_RESPONSE_LABEL[r.candidate_response]}
                      </Chip>
                    )}
                    {r.average_score != null && <Chip tone="violet">Avg {r.average_score}</Chip>}
                    {r.my_evaluation_submitted && <Chip tone="good">Your evaluation in</Chip>}
                  </div>
                </div>
                {r.candidate_response_note && r.status !== 'cancelled' && (
                  <p className="muted-sm mt-2">Candidate: “{r.candidate_response_note}”</p>
                )}
                {r.candidate_response === 'reschedule_requested' && (r.candidate_suggested_slots ?? []).length > 0
                  && !['cancelled', 'completed'].includes(r.status) && (
                  <div className="mt-2">
                    <p className="muted-sm">Times the candidate suggested:</p>
                    <div className="row mt-1">
                      {(r.candidate_suggested_slots ?? []).map((slot) => (
                        <span key={slot} className="row gap-1">
                          <Chip tone="info">{formatSlot(slot)}</Chip>
                          {can('interview.manage') && (
                            <button className="btn-secondary btn-sm" disabled={busy}
                              onClick={() => void applySuggestedTime(r, slot)}>
                              Use this time
                            </button>
                          )}
                        </span>
                      ))}
                    </div>
                  </div>
                )}

                <div className="row mt-3 justify-end border-t border-line pt-3">
                  {r.meeting_url && r.status !== 'cancelled' && (
                    <a
                      className="btn-secondary btn-sm"
                      href={r.meeting_url}
                      target="_blank"
                      rel="noopener noreferrer"
                    >
                      Join <IconExternal />
                    </a>
                  )}
                  {can('applicant.view') && (
                    <Link className="btn-quiet btn-sm" to={`/company/applicants/${r.application_id}`}>
                      Application
                    </Link>
                  )}
                  {can('evaluation.read.all') && r.evaluation_count > 0 && (
                    <button className="btn-secondary btn-sm" onClick={() => setViewing(r)}>
                      {r.evaluation_count} evaluation{r.evaluation_count === 1 ? '' : 's'}
                    </button>
                  )}
                  {r.status !== 'cancelled' && (
                    <button className="btn-secondary btn-sm" onClick={() => setEvaluating(r)}>
                      {r.my_evaluation_submitted ? 'Update evaluation' : 'Write evaluation'}
                    </button>
                  )}
                  {can('interview.manage') && !['cancelled', 'completed'].includes(r.status) && (
                    <>
                      <button
                        className="btn-quiet btn-sm"
                        onClick={() => {
                          setRescheduling(r);
                          setNewTime('');
                        }}
                      >
                        Reschedule
                      </button>
                      {isPast && (
                        <>
                          <button
                            className="btn-primary btn btn-sm"
                            disabled={busy}
                            onClick={() => void setStatus(r, 'completed')}
                          >
                            Mark completed
                          </button>
                          <button
                            className="btn-quiet btn-sm"
                            disabled={busy}
                            onClick={() => void setStatus(r, 'no_show')}
                          >
                            No show
                          </button>
                        </>
                      )}
                      <button className="btn-quiet btn-sm" onClick={() => setCancelling(r)}>
                        Cancel
                      </button>
                    </>
                  )}
                </div>
              </article>
            );
          })}
        </div>
      )}

      {evaluating && (
        <EvaluationForInterview
          interview={evaluating}
          onClose={() => setEvaluating(null)}
          onSaved={(submitted) => {
            setEvaluating(null);
            setFlash({
              tone: 'success',
              text: submitted ? 'Evaluation submitted.' : 'Draft saved.',
            });
            interviews.reload();
          }}
        />
      )}

      {viewing && <EvaluationsDialog interview={viewing} onClose={() => setViewing(null)} />}

      {/* Reschedule */}
      <Dialog
        open={rescheduling !== null}
        title="Move this interview"
        description="The candidate and every assigned interviewer are notified of the new time."
        onClose={() => setRescheduling(null)}
        footer={
          <>
            <button className="btn-secondary btn-sm" onClick={() => setRescheduling(null)} disabled={busy}>
              Cancel
            </button>
            <button
              className="btn-primary btn btn-sm"
              disabled={busy || !newTime}
              onClick={() => void reschedule()}
            >
              {busy ? 'Moving…' : 'Move interview'}
            </button>
          </>
        }
      >
        <Form onSubmit={() => void reschedule()}>
          <p className="muted-sm">
            Currently {rescheduling ? formatDateTime(rescheduling.scheduled_at) : ''}.
          </p>
          <FormRow label="New date and time" htmlFor="r-when" required>
            <input
              id="r-when"
              type="datetime-local"
              className="input"
              value={newTime}
              onChange={(e) => setNewTime(e.target.value)}
            />
          </FormRow>
          <FormRow label="Internal note (optional)" htmlFor="r-note">
            <input id="r-note" className="input" value={reason} onChange={(e) => setReason(e.target.value)} />
          </FormRow>
        </Form>
      </Dialog>

      {/* Cancel */}
      <Dialog
        open={cancelling !== null}
        title="Cancel this interview"
        description="The candidate is told it is cancelled, and given the reason you write here."
        onClose={() => setCancelling(null)}
        footer={
          <>
            <button className="btn-secondary btn-sm" onClick={() => setCancelling(null)} disabled={busy}>
              Keep it
            </button>
            <button
              className="btn-danger btn btn-sm"
              disabled={busy || reason.trim().length < 3}
              onClick={() => cancelling && void setStatus(cancelling, 'cancelled', reason)}
            >
              {busy ? 'Cancelling…' : 'Cancel interview'}
            </button>
          </>
        }
      >
        <Form onSubmit={() => cancelling && void setStatus(cancelling, 'cancelled', reason)}>
          <FormRow
            label="Reason"
            htmlFor="c-reason"
            required
            hint="Shown to the candidate. A sentence is enough, and it is kinder than silence."
          >
            <textarea
              id="c-reason"
              className="input"
              rows={3}
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
          </FormRow>
        </Form>
      </Dialog>
    </div>
  );
}

/** Loads the viewer's own evaluation first, so the form opens pre-filled. */
function EvaluationForInterview({
  interview,
  onClose,
  onSaved,
}: {
  interview: CompanyInterviewRow;
  onClose: () => void;
  onSaved: (submitted: boolean) => void;
}) {
  const evals = useRpcQuery<InterviewEvaluation[]>('company_get_evaluations', {
    p_interview: interview.interview_id,
  });

  if (evals.loading) {
    return (
      <Dialog open title="Evaluation" onClose={onClose}>
        <Loading label="Loading your evaluation" rows={2} />
      </Dialog>
    );
  }

  const mine = (evals.data ?? []).find((e) => e.is_mine) ?? null;

  return (
    <EvaluationDialog
      open
      interviewId={interview.interview_id}
      candidateName={interview.candidate_name ?? 'the candidate'}
      existing={mine}
      onClose={onClose}
      onSaved={onSaved}
    />
  );
}

/** Every evaluation on a round. Only reachable with evaluation.read.all. */
function EvaluationsDialog({
  interview,
  onClose,
}: {
  interview: CompanyInterviewRow;
  onClose: () => void;
}) {
  const evals = useRpcQuery<InterviewEvaluation[]>('company_get_evaluations', {
    p_interview: interview.interview_id,
  });
  const rows = (evals.data ?? []).filter((e) => e.submitted_at);

  return (
    <Dialog
      open
      wide
      title={`Evaluations: ${interview.candidate_name ?? 'candidate'}`}
      description={`${interview.round_name} · ${interview.job_title}`}
      onClose={onClose}
    >
      {evals.loading ? (
        <Loading label="Loading evaluations" rows={2} />
      ) : evals.error ? (
        <ErrorState message={evals.error} onRetry={evals.reload} />
      ) : rows.length === 0 ? (
        <EmptyState
          title="No submitted evaluations yet"
          text="Drafts are private to their author until they are submitted."
        />
      ) : (
        <ul className="stack">
          {rows.map((e) => (
            <li key={e.evaluation_id} className="rounded-xl border border-line p-4">
              <div className="row justify-between">
                <span>
                  <strong className="text-sm">{e.evaluator_name ?? 'Interviewer'}</strong>
                  {e.is_mine && <span className="muted-sm"> (you)</span>}
                </span>
                <span className="row">
                  {e.overall_score != null && <Chip tone="info">{e.overall_score} / 10</Chip>}
                  {e.recommendation && (
                    <Chip
                      tone={
                        e.recommendation === 'strong_yes' || e.recommendation === 'yes'
                          ? 'good'
                          : e.recommendation === 'neutral'
                            ? 'neutral'
                            : 'warn'
                      }
                    >
                      {RECOMMENDATION_LABEL[e.recommendation]}
                    </Chip>
                  )}
                </span>
              </div>

              {Object.keys(e.dimension_scores ?? {}).length > 0 && (
                <dl className="mt-3 grid gap-2 sm:grid-cols-2">
                  {Object.entries(e.dimension_scores).map(([k, v]) => (
                    <div key={k} className="row justify-between gap-2">
                      <dt className="muted-sm capitalize">{k.replace(/_/g, ' ')}</dt>
                      <dd className="text-sm font-semibold">{v}</dd>
                    </div>
                  ))}
                </dl>
              )}

              {e.strengths && (
                <p className="mt-3 text-sm">
                  <strong>Strengths.</strong> <span className="text-muted">{e.strengths}</span>
                </p>
              )}
              {e.concerns && (
                <p className="mt-1.5 text-sm">
                  <strong>Concerns.</strong> <span className="text-muted">{e.concerns}</span>
                </p>
              )}
              {e.notes && <p className="mt-1.5 whitespace-pre-wrap text-sm text-muted">{e.notes}</p>}
              <p className="muted-sm mt-3">Submitted {relativeTime(e.submitted_at!)}</p>
            </li>
          ))}
        </ul>
      )}
    </Dialog>
  );
}
