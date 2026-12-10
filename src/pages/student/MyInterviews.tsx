import { useState } from 'react';
import { Link } from 'react-router-dom';
import { useRpcAction, useRpcQuery } from '../../company/useRpc';
import { formatSlot, parseSuggestedSlots } from '../../lib/interviewSlots';
import {
  Card,
  Chip,
  EmptyState,
  ErrorState,
  Flash,
  IconCalendar,
  IconExternal,
  InterviewStatusChip,
  Loading,
  PageHeader,
  formatDateTime,
  relativeTime,
} from '../../company/components/kit';
import {
  INTERVIEW_MODE_LABEL,
  INTERVIEW_RESPONSE_LABEL,
  type InterviewResponse,
  type MyInterviewRow,
} from '../../types/domain';

/**
 * The candidate's interview schedule, from my_interviews().
 *
 * This shows exactly what the employer chose to share: the time, the format, the
 * meeting link and their instructions. Internal notes and every evaluation
 * written about the candidate are excluded by the function itself, not merely
 * left out of this page.
 */
export default function MyInterviews() {
  const interviews = useRpcQuery<MyInterviewRow[]>('my_interviews', {});
  const rows = interviews.data ?? [];
  const now = Date.now();
  const upcoming = rows.filter(
    (r) => new Date(r.scheduled_at).getTime() >= now && !['cancelled', 'completed'].includes(r.status),
  );
  const past = rows.filter(
    (r) => new Date(r.scheduled_at).getTime() < now || ['cancelled', 'completed'].includes(r.status),
  );

  return (
    <div className="stack-lg">
      <PageHeader
        title="My interviews"
        subtitle="Interviews employers have scheduled with you, with the joining details."
      />

      {interviews.loading && rows.length === 0 ? (
        <Loading label="Loading your interviews" rows={3} />
      ) : interviews.error ? (
        <ErrorState message={interviews.error} onRetry={interviews.reload} />
      ) : rows.length === 0 ? (
        <EmptyState
          icon={<IconCalendar />}
          title="No interviews scheduled"
          text="When an employer schedules an interview with you it appears here, and you are notified."
          action={
            <Link className="btn-primary btn-sm" to="/student/applications">
              My applications
            </Link>
          }
        />
      ) : (
        <>
          {upcoming.length > 0 && (
            <section className="stack-sm">
              <h2 className="font-display text-lg font-bold">Coming up</h2>
              {upcoming.map((r) => (
                <InterviewCard key={r.interview_id} row={r} highlight onChanged={interviews.reload} />
              ))}
            </section>
          )}

          {past.length > 0 && (
            <section className="stack-sm">
              <h2 className="font-display text-lg font-bold">Past interviews</h2>
              {past.map((r) => (
                <InterviewCard key={r.interview_id} row={r} onChanged={interviews.reload} />
              ))}
            </section>
          )}
        </>
      )}

      <Card title="Before an interview">
        <ul className="stack-sm text-sm text-muted">
          {[
            'Check the format: a video call needs a working camera and microphone, an on-site interview needs the address.',
            'Read the instructions the employer left. They often say what to prepare or bring.',
            'If you cannot make the time, use "Ask for another time" on the interview so the employer can offer a new slot.',
          ].map((line) => (
            <li key={line} className="row items-start gap-2">
              <span aria-hidden="true">•</span>
              <span>{line}</span>
            </li>
          ))}
        </ul>
      </Card>
    </div>
  );
}

function InterviewCard({
  row,
  highlight,
  onChanged,
}: {
  row: MyInterviewRow;
  highlight?: boolean;
  onChanged: () => void;
}) {
  const cancelled = row.status === 'cancelled';
  return (
    <article className="listing" data-selected={highlight && !cancelled ? 'true' : undefined}>
      <div className="row justify-between gap-3">
        <div className="min-w-0">
          <h3 className="listing-title truncate-1">{row.job_title}</h3>
          <p className="mt-0.5 text-sm font-semibold text-brand">{row.org_name}</p>
          <p className="listing-meta">
            <span>{row.round_name}</span>
            <span>{INTERVIEW_MODE_LABEL[row.mode]}</span>
            <span>{row.duration_minutes} minutes</span>
          </p>
          <p className="listing-meta">
            <span className="font-semibold">{formatDateTime(row.scheduled_at)}</span>
            <span>{relativeTime(row.scheduled_at)}</span>
            {row.timezone && <span>Scheduled in {row.timezone}</span>}
          </p>
        </div>
        <div className="shrink-0">
          <InterviewStatusChip status={row.status} />
        </div>
      </div>

      {cancelled && row.cancel_reason && (
        <div className="banner banner-warn mt-3" style={{ padding: '.7rem .85rem', fontSize: '.84rem' }}>
          <span className="banner-grow">
            <strong className="block">This interview was cancelled</strong>
            {row.cancel_reason}
          </span>
        </div>
      )}

      {!cancelled && row.instructions && (
        <div className="mt-3 rounded-xl border border-line bg-mist p-3">
          <p className="tile-label">Instructions from {row.org_name}</p>
          <p className="mt-1 whitespace-pre-wrap text-sm">{row.instructions}</p>
        </div>
      )}

      {!cancelled && row.location && (
        <p className="muted-sm mt-3">
          <Chip tone="info">Address</Chip> {row.location}
        </p>
      )}

      {row.candidate_response && row.candidate_response !== 'pending' && (
        <p className="muted-sm mt-3">
          <Chip tone={row.candidate_response === 'accepted' ? 'good' : row.candidate_response === 'declined' ? 'neutral' : 'warn'}>
            {INTERVIEW_RESPONSE_LABEL[row.candidate_response]}
          </Chip>{' '}
          {row.candidate_response_note}
          {row.candidate_response === 'reschedule_requested' && (row.candidate_suggested_slots ?? []).length > 0 && (
            <span className="block">
              You suggested: {(row.candidate_suggested_slots ?? []).map((t) => formatSlot(t)).join(' · ')}
            </span>
          )}
        </p>
      )}

      {row.can_respond && <RespondControls row={row} onChanged={onChanged} />}

      {!cancelled && row.meeting_url && (
        <div className="row mt-3 justify-end border-t border-line pt-3">
          <a className="btn-primary btn-sm" href={row.meeting_url} target="_blank" rel="noopener noreferrer">
            Join the call <IconExternal />
          </a>
        </div>
      )}
    </article>
  );
}

/** Accept, decline or ask for another time. Everything goes through Hiriza; no contact details are exchanged. */
function RespondControls({ row, onChanged }: { row: MyInterviewRow; onChanged: () => void }) {
  const { run, busy } = useRpcAction();
  const [mode, setMode] = useState<InterviewResponse | null>(null);
  const [note, setNote] = useState('');
  const [slotInputs, setSlotInputs] = useState<string[]>(['', '', '']);
  const [error, setError] = useState<string | null>(null);

  async function send(response: InterviewResponse) {
    setError(null);
    let slots: string[] | null = null;
    if (response === 'reschedule_requested') {
      const parsed = parseSuggestedSlots(slotInputs, new Date());
      if (parsed.error) {
        setError(parsed.error);
        return;
      }
      slots = parsed.slots.length > 0 ? parsed.slots : null;
      if (!slots && note.trim().length < 3) {
        setError('Suggest at least one time, or add a note saying which times suit you.');
        return;
      }
    }
    const res = await run(
      'candidate_respond_interview',
      { p_interview: row.interview_id, p_response: response, p_note: note.trim() || null, p_slots: slots },
      'We could not send your reply.',
    );
    if (!res.ok) {
      setError(res.message);
      return;
    }
    setMode(null);
    setNote('');
    setSlotInputs(['', '', '']);
    onChanged();
  }

  const needsNote = mode === 'declined' || mode === 'reschedule_requested';
  return (
    <div className="mt-3 border-t border-line pt-3">
      {error && <Flash tone="error" onDismiss={() => setError(null)}>{error}</Flash>}
      {needsNote ? (
        <div className="stack-sm">
          {mode === 'reschedule_requested' && (
            <fieldset className="stack-sm">
              <legend className="text-sm font-semibold">Suggest up to three times that suit you</legend>
              <span className="muted-sm">In your own time zone. At least an hour from now, within 60 days.</span>
              {slotInputs.map((v, i) => (
                <input
                  key={i}
                  type="datetime-local"
                  className="input"
                  aria-label={`Suggested time ${i + 1}`}
                  value={v}
                  onChange={(e) => setSlotInputs(slotInputs.map((x, j) => (j === i ? e.target.value : x)))}
                />
              ))}
            </fieldset>
          )}
          <label className="text-sm font-semibold" htmlFor={`note-${row.interview_id}`}>
            {mode === 'declined' ? 'Let the employer know why' : 'Anything else? (optional if you suggested a time)'}
          </label>
          <textarea
            id={`note-${row.interview_id}`}
            className="input"
            rows={2}
            maxLength={1000}
            value={note}
            onChange={(e) => setNote(e.target.value)}
          />
          <div className="row justify-end">
            <button className="btn-quiet btn-sm" disabled={busy} onClick={() => setMode(null)}>Back</button>
            <button
              className="btn-primary btn btn-sm"
              disabled={busy || (mode === 'declined' && note.trim().length < 3)}
              onClick={() => void send(mode)}
            >
              {busy ? 'Sending…' : 'Send'}
            </button>
          </div>
        </div>
      ) : (
        <div className="row justify-end">
          {row.candidate_response !== 'accepted' && (
            <button className="btn-primary btn btn-sm" disabled={busy} onClick={() => void send('accepted')}>
              Accept
            </button>
          )}
          <button className="btn-secondary btn-sm" disabled={busy} onClick={() => setMode('reschedule_requested')}>
            Ask for another time
          </button>
          <button className="btn-quiet btn-sm" disabled={busy} onClick={() => setMode('declined')}>
            Decline
          </button>
        </div>
      )}
    </div>
  );
}
