import { useEffect, useState } from 'react';
import { useCompany } from '../CompanyProvider';
import { useRpcAction, useRpcQuery } from '../useRpc';
import { Dialog, Flash, Form, FormGrid, FormRow } from '../components/kit';
import { fieldErrors } from '../../lib/validation';
import { evaluationSchema, interviewSchema } from '../../lib/companyValidation';
import {
  INTERVIEW_MODE_LABEL,
  ORG_ROLE_LABEL,
  RECOMMENDATION_LABEL,
  type InterviewEvaluation,
  type InterviewMode,
  type InterviewRecommendation,
  type OrgMember,
} from '../../types/domain';

/** A sensible default: tomorrow at 10:00 local, as a datetime-local value. */
function defaultWhen(): string {
  const d = new Date();
  d.setDate(d.getDate() + 1);
  d.setHours(10, 0, 0, 0);
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

/**
 * Schedule an interview for one application.
 *
 * company_schedule_interview() also moves the application to the interview
 * stage when that transition is legal, so scheduling and the pipeline cannot
 * disagree. The candidate is notified by a database trigger.
 */
export function ScheduleInterviewDialog({
  open,
  applicationId,
  orgId,
  candidateName,
  onClose,
  onScheduled,
}: {
  open: boolean;
  applicationId: string;
  orgId: string;
  candidateName: string;
  onClose: () => void;
  onScheduled: () => void;
}) {
  const { run, busy } = useRpcAction();
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<string | null>(null);
  const [form, setForm] = useState({
    scheduledAt: defaultWhen(),
    roundName: 'Technical round 1',
    mode: 'video' as InterviewMode,
    durationMinutes: '60',
    meetingUrl: '',
    location: '',
    instructions: '',
    interviewerIds: [] as string[],
  });

  const members = useRpcQuery<OrgMember[]>('org_list_members', { p_org: orgId });
  // The organization's default interview length (company_get_settings, 0020).
  const settings = useRpcQuery<{ default_interview_minutes: number }>('company_get_settings', { p_org: orgId });
  useEffect(() => {
    const d = settings.data;
    if (d) setForm((f) => (f.durationMinutes === '60' ? { ...f, durationMinutes: String(d.default_interview_minutes) } : f));
  }, [settings.data]);

  function set<K extends keyof typeof form>(key: K, value: (typeof form)[K]) {
    setForm((f) => ({ ...f, [key]: value }));
  }

  async function submit() {
    setMessage(null);
    const parsed = interviewSchema.safeParse({
      scheduledAt: form.scheduledAt,
      roundName: form.roundName,
      mode: form.mode,
      durationMinutes: Number(form.durationMinutes || 45),
      meetingUrl: form.meetingUrl,
      location: form.location,
      instructions: form.instructions,
      interviewerIds: form.interviewerIds,
    });
    if (!parsed.success) {
      setErrors(fieldErrors(parsed.error));
      return;
    }
    setErrors({});
    const v = parsed.data;

    const res = await run(
      'company_schedule_interview',
      {
        p_app: applicationId,
        // datetime-local has no zone, so send it as the browser's own instant.
        p_scheduled_at: new Date(v.scheduledAt).toISOString(),
        p_round_name: v.roundName,
        p_mode: v.mode,
        p_duration: v.durationMinutes,
        p_meeting_url: v.meetingUrl || null,
        p_location: v.location || null,
        p_instructions: v.instructions || null,
        p_interviewers: v.interviewerIds.length > 0 ? v.interviewerIds : null,
        // The time is entered in this browser's zone, so that is the zone recorded with it.
        p_timezone: Intl.DateTimeFormat().resolvedOptions().timeZone,
      },
      'We could not schedule that interview.',
    );
    if (!res.ok) {
      setMessage(res.message);
      return;
    }
    onScheduled();
  }

  const assignable = (members.data ?? []).filter((m) => m.status === 'active');

  return (
    <Dialog
      open={open}
      title={`Schedule an interview with ${candidateName}`}
      description="The candidate gets the time, the link and your instructions. Internal notes stay internal."
      onClose={onClose}
      wide
      footer={
        <>
          <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button className="btn-primary btn btn-sm" disabled={busy} onClick={() => void submit()}>
            {busy ? 'Scheduling…' : 'Schedule'}
          </button>
        </>
      }
    >
      {message && (
        <div className="mb-4">
          <Flash tone="error" onDismiss={() => setMessage(null)}>
            {message}
          </Flash>
        </div>
      )}
      <Form onSubmit={submit}>
        <FormGrid>
          <FormRow label="Round name" htmlFor="i-round" required error={errors.roundName}>
            <input
              id="i-round"
              className="input"
              value={form.roundName}
              onChange={(e) => set('roundName', e.target.value)}
            />
          </FormRow>
          <FormRow label="Format" htmlFor="i-mode">
            <select
              id="i-mode"
              className="input"
              value={form.mode}
              onChange={(e) => set('mode', e.target.value as InterviewMode)}
            >
              {(Object.keys(INTERVIEW_MODE_LABEL) as InterviewMode[]).map((m) => (
                <option key={m} value={m}>
                  {INTERVIEW_MODE_LABEL[m]}
                </option>
              ))}
            </select>
          </FormRow>
          <FormRow
            label="Date and time"
            htmlFor="i-when"
            required
            error={errors.scheduledAt}
            hint={`Your timezone: ${Intl.DateTimeFormat().resolvedOptions().timeZone}`}
          >
            <input
              id="i-when"
              type="datetime-local"
              className="input"
              value={form.scheduledAt}
              onChange={(e) => set('scheduledAt', e.target.value)}
            />
          </FormRow>
          <FormRow label="Length (minutes)" htmlFor="i-dur" error={errors.durationMinutes}>
            <input
              id="i-dur"
              type="number"
              min={10}
              max={480}
              step={5}
              className="input"
              value={form.durationMinutes}
              onChange={(e) => set('durationMinutes', e.target.value)}
            />
          </FormRow>
        </FormGrid>

        {form.mode === 'video' && (
          <FormRow label="Meeting link" htmlFor="i-url" required error={errors.meetingUrl}>
            <input
              id="i-url"
              className="input"
              placeholder="https://"
              value={form.meetingUrl}
              onChange={(e) => set('meetingUrl', e.target.value)}
            />
          </FormRow>
        )}
        {form.mode === 'on_site' && (
          <FormRow label="Address" htmlFor="i-loc" required error={errors.location}>
            <input
              id="i-loc"
              className="input"
              value={form.location}
              onChange={(e) => set('location', e.target.value)}
            />
          </FormRow>
        )}

        <FormRow
          label="Instructions for the candidate"
          htmlFor="i-inst"
          error={errors.instructions}
          hint="Shown to them with the invitation. What to bring, how to prepare."
        >
          <textarea
            id="i-inst"
            className="input"
            rows={3}
            value={form.instructions}
            onChange={(e) => set('instructions', e.target.value)}
          />
        </FormRow>

        <fieldset>
          <legend className="mb-1 block text-sm font-medium">Interviewers</legend>
          <p className="muted-sm mb-2">
            Assigned people can see this interview and write an evaluation. Someone with the
            interviewer role sees nothing else about your pipeline.
          </p>
          <div className="stack-sm max-h-48 overflow-y-auto rounded-xl border border-line p-2">
            {assignable.length === 0 && <p className="muted-sm">No other team members yet.</p>}
            {assignable.map((m) => (
              <label key={m.user_id} className="row cursor-pointer text-sm">
                <input
                  type="checkbox"
                  checked={form.interviewerIds.includes(m.user_id)}
                  onChange={(e) =>
                    set(
                      'interviewerIds',
                      e.target.checked
                        ? [...form.interviewerIds, m.user_id]
                        : form.interviewerIds.filter((id) => id !== m.user_id),
                    )
                  }
                />
                <span className="min-w-0">
                  <span className="block truncate">{m.full_name || m.email}</span>
                  <span className="muted-sm block">{ORG_ROLE_LABEL[m.role]}</span>
                </span>
              </label>
            ))}
          </div>
        </fieldset>
      </Form>
    </Dialog>
  );
}

/**
 * Write or update an interview evaluation.
 *
 * company_save_evaluation() refuses anyone who is not assigned to the interview
 * (unless their role manages interviews), and it insists on a recommendation
 * before a draft can be submitted. An interviewer can never read a colleague's
 * evaluation, so this dialog only ever shows their own.
 */
export function EvaluationDialog({
  open,
  interviewId,
  candidateName,
  existing,
  onClose,
  onSaved,
}: {
  open: boolean;
  interviewId: string;
  candidateName: string;
  existing: InterviewEvaluation | null;
  onClose: () => void;
  onSaved: (submitted: boolean) => void;
}) {
  const { can } = useCompany();
  const { run, busy } = useRpcAction();
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [message, setMessage] = useState<string | null>(null);
  const [form, setForm] = useState({
    overallScore: existing?.overall_score?.toString() ?? '',
    recommendation: (existing?.recommendation ?? '') as InterviewRecommendation | '',
    strengths: existing?.strengths ?? '',
    concerns: existing?.concerns ?? '',
    notes: existing?.notes ?? '',
    dimensions: Object.entries(existing?.dimension_scores ?? {}).map(([k, v]) => ({
      key: k,
      value: String(v),
    })),
  });

  const alreadySubmitted = Boolean(existing?.submitted_at);

  function set<K extends keyof typeof form>(key: K, value: (typeof form)[K]) {
    setForm((f) => ({ ...f, [key]: value }));
  }

  async function save(submit: boolean) {
    setMessage(null);
    const parsed = evaluationSchema.safeParse({
      overallScore: form.overallScore === '' ? null : Number(form.overallScore),
      recommendation: form.recommendation === '' ? null : form.recommendation,
      strengths: form.strengths,
      concerns: form.concerns,
      notes: form.notes,
      submit,
    });
    if (!parsed.success) {
      setErrors(fieldErrors(parsed.error));
      return;
    }
    setErrors({});
    const v = parsed.data;

    const dims: Record<string, number> = {};
    for (const d of form.dimensions) {
      const key = d.key.trim();
      const num = Number(d.value);
      if (key && Number.isFinite(num)) dims[key.toLowerCase().replace(/\s+/g, '_')] = num;
    }

    const res = await run(
      'company_save_evaluation',
      {
        p_interview: interviewId,
        p_overall: v.overallScore ?? null,
        p_recommendation: v.recommendation ?? null,
        p_dimensions: dims,
        p_strengths: v.strengths || null,
        p_concerns: v.concerns || null,
        p_notes: v.notes || null,
        p_submit: submit,
      },
      'We could not save your evaluation.',
    );
    if (!res.ok) {
      setMessage(res.message);
      return;
    }
    onSaved(submit);
  }

  return (
    <Dialog
      open={open}
      title={`Evaluation: ${candidateName}`}
      description={
        alreadySubmitted
          ? 'You have submitted this. Changes are still saved, and your team can see them.'
          : 'Save a draft as you go. Submitting makes it visible to the hiring team.'
      }
      onClose={onClose}
      wide
      footer={
        <>
          <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button className="btn-secondary btn-sm" disabled={busy} onClick={() => void save(false)}>
            Save draft
          </button>
          <button className="btn-primary btn btn-sm" disabled={busy} onClick={() => void save(true)}>
            {busy ? 'Saving…' : alreadySubmitted ? 'Update' : 'Submit evaluation'}
          </button>
        </>
      }
    >
      {message && (
        <div className="mb-4">
          <Flash tone="error" onDismiss={() => setMessage(null)}>
            {message}
          </Flash>
        </div>
      )}
      <Form onSubmit={() => void save(true)}>
        <FormGrid>
          <FormRow
            label="Recommendation"
            htmlFor="e-rec"
            required
            error={errors.recommendation}
            hint="Needed to submit."
          >
            <select
              id="e-rec"
              className="input"
              value={form.recommendation}
              onChange={(e) => set('recommendation', e.target.value as InterviewRecommendation | '')}
            >
              <option value="">Not decided yet</option>
              {(Object.keys(RECOMMENDATION_LABEL) as InterviewRecommendation[]).map((r) => (
                <option key={r} value={r}>
                  {RECOMMENDATION_LABEL[r]}
                </option>
              ))}
            </select>
          </FormRow>
          <FormRow label="Overall score (1–10)" htmlFor="e-score" error={errors.overallScore}>
            <input
              id="e-score"
              type="number"
              min={1}
              max={10}
              className="input"
              value={form.overallScore}
              onChange={(e) => set('overallScore', e.target.value)}
            />
          </FormRow>
        </FormGrid>

        <fieldset>
          <legend className="mb-1 block text-sm font-medium">Per-skill scores</legend>
          <p className="muted-sm mb-2">Optional. For example problem solving, communication, system design.</p>
          <div className="stack-sm">
            {form.dimensions.map((d, i) => (
              <div key={i} className="row">
                <input
                  className="input flex-1"
                  placeholder="Skill"
                  aria-label={`Skill ${i + 1}`}
                  value={d.key}
                  onChange={(e) =>
                    set(
                      'dimensions',
                      form.dimensions.map((x, idx) => (idx === i ? { ...x, key: e.target.value } : x)),
                    )
                  }
                />
                <input
                  className="input"
                  style={{ width: '5.5rem' }}
                  type="number"
                  min={1}
                  max={10}
                  placeholder="1–10"
                  aria-label={`Score for skill ${i + 1}`}
                  value={d.value}
                  onChange={(e) =>
                    set(
                      'dimensions',
                      form.dimensions.map((x, idx) => (idx === i ? { ...x, value: e.target.value } : x)),
                    )
                  }
                />
                <button
                  type="button"
                  className="btn-quiet btn-sm"
                  onClick={() => set('dimensions', form.dimensions.filter((_, idx) => idx !== i))}
                >
                  Remove
                </button>
              </div>
            ))}
            <button
              type="button"
              className="btn-secondary btn-sm self-start"
              onClick={() => set('dimensions', [...form.dimensions, { key: '', value: '' }])}
            >
              Add a skill
            </button>
          </div>
        </fieldset>

        <FormRow label="Strengths" htmlFor="e-str" error={errors.strengths}>
          <textarea
            id="e-str"
            className="input"
            rows={3}
            value={form.strengths}
            onChange={(e) => set('strengths', e.target.value)}
          />
        </FormRow>
        <FormRow label="Concerns" htmlFor="e-con" error={errors.concerns}>
          <textarea
            id="e-con"
            className="input"
            rows={3}
            value={form.concerns}
            onChange={(e) => set('concerns', e.target.value)}
          />
        </FormRow>
        <FormRow
          label="Notes"
          htmlFor="e-notes"
          error={errors.notes}
          hint={
            can('evaluation.read.all')
              ? 'Visible to the hiring team once submitted.'
              : 'Visible to the hiring team once submitted. Other interviewers cannot read it.'
          }
        >
          <textarea
            id="e-notes"
            className="input"
            rows={4}
            value={form.notes}
            onChange={(e) => set('notes', e.target.value)}
          />
        </FormRow>
      </Form>
    </Dialog>
  );
}
