import { useEffect, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { supabase } from '../../lib/supabase';
import { SafeMarkdown } from '../../company/components/SafeMarkdown';
import { useRpcAction, useRpcQuery } from '../../company/useRpc';
import {
  ApplicationStatusChip,
  Card,
  Chip,
  Dialog,
  ErrorState,
  Flash,
  Form,
  FormRow,
  IconCheck,
  IconExternal,
  Loading,
  PageHeader,
  businessDateKey,
  formatBusinessDate,
  formatPlace,
  formatSalary,
  relativeTime,
} from '../../company/components/kit';
import {
  CANDIDATE_STATUS_LABEL,
  EMPLOYMENT_TYPE_LABEL,
  EXPERIENCE_LEVEL_LABEL,
  WORK_ARRANGEMENT_LABEL,
  type JobDetail as JobDetailShape,
  type ScreeningAnswerInput,
} from '../../types/domain';

/**
 * A single job advert, and the form to apply.
 *
 * Applying goes through apply_to_job(), which checks everything that matters on
 * the server: that the vacancy is still open, that the employer is verified,
 * that the deadline has not passed, that this person has not already applied,
 * that a resume exists, and that every required screening question is answered.
 * The form mirrors those rules so the common cases are caught before submitting.
 */
export default function JobDetail() {
  const { jobId } = useParams<{ jobId: string }>();
  const navigate = useNavigate();
  const { run, busy } = useRpcAction();
  const [applying, setApplying] = useState(false);
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [hasResume, setHasResume] = useState<boolean | null>(null);

  const detail = useRpcQuery<JobDetailShape>('get_job', { p_job: jobId }, { skip: !jobId });

  // A view is recorded once per hour per person, by the database.
  useEffect(() => {
    if (!jobId || !supabase) return;
    void supabase.rpc('record_job_view', { p_job: jobId });
  }, [jobId]);

  // Checked up front so the apply button can point at the profile instead of
  // letting someone fill in a form that apply_to_job() would then refuse.
  useEffect(() => {
    const client = supabase;
    if (!client) return;
    let cancelled = false;
    void (async () => {
      const { data } = await client.auth.getUser();
      const uid = data.user?.id;
      if (!uid) {
        if (!cancelled) setHasResume(false);
        return;
      }
      const { data: sp } = await client
        .from('student_profiles')
        .select('resume_path')
        .eq('user_id', uid)
        .maybeSingle();
      if (!cancelled) setHasResume(Boolean(sp?.resume_path));
    })();
    return () => {
      cancelled = true;
    };
  }, []);

  if (detail.loading && !detail.data) return <Loading label="Loading this job" rows={5} />;
  if (detail.error) {
    return (
      <div className="stack">
        <ErrorState message={detail.error} onRetry={detail.reload} />
        <Link className="btn-secondary btn-sm self-start" to="/student/jobs">
          Back to jobs
        </Link>
      </div>
    );
  }
  if (!detail.data) return <ErrorState message="That job could not be found." />;

  const { job, organization: orgInfo, screening_questions, my_application } = detail.data;
  const pay = formatSalary(job.salary_min, job.salary_max, job.salary_currency, job.salary_period);
  const closed = job.status !== 'published';
  const deadlinePassed =
    job.application_deadline != null &&
    job.application_deadline < businessDateKey();

  return (
    <div className="stack-lg">
      <PageHeader
        title={job.title}
        subtitle={orgInfo.name}
        actions={
          <Link className="btn-quiet btn-sm" to="/student/jobs">
            Back to jobs
          </Link>
        }
      />

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      {my_application && (
        <div className="banner banner-info">
          <span className="banner-grow">
            <strong className="block">You applied {relativeTime(my_application.applied_at)}.</strong>
            Your application is currently{' '}
            {CANDIDATE_STATUS_LABEL[my_application.status].toLowerCase()}.
          </span>
          <div className="row">
            <ApplicationStatusChip
              status={my_application.status}
              label={CANDIDATE_STATUS_LABEL[my_application.status]}
            />
            <Link className="btn-secondary btn-sm" to="/student/applications">
              My applications
            </Link>
          </div>
        </div>
      )}

      {!my_application && closed && (
        <div className="banner banner-warn">
          <span className="banner-grow">
            This vacancy is no longer accepting applications.
          </span>
        </div>
      )}

      {!my_application && !closed && deadlinePassed && (
        <div className="banner banner-warn">
          <span className="banner-grow">The deadline for this vacancy has passed.</span>
        </div>
      )}

      <div className="grid gap-5 lg:grid-cols-[minmax(0,2fr)_minmax(0,1fr)]">
        <div className="stack">
          <Card>
            <p className="listing-meta">
              <span>{EMPLOYMENT_TYPE_LABEL[job.employment_type]}</span>
              <span>{WORK_ARRANGEMENT_LABEL[job.work_arrangement]}</span>
              <span>{formatPlace(job.location_city, job.location_country)}</span>
              <span>{EXPERIENCE_LEVEL_LABEL[job.experience_level]}</span>
              {job.career_track && <span>{job.career_track}</span>}
              <span>
                {job.openings} opening{job.openings === 1 ? '' : 's'}
              </span>
            </p>
            {pay && <p className="mt-3 font-display text-lg font-bold text-success">{pay}</p>}
            {job.min_experience_years != null && (
              <p className="muted-sm mt-1">
                {job.min_experience_years} year{job.min_experience_years === 1 ? '' : 's'} of
                experience or more
              </p>
            )}
            {job.application_deadline && (
              <p className="muted-sm mt-1">Applications close {formatBusinessDate(job.application_deadline)}</p>
            )}

            {job.skills.length > 0 && (
              <div className="row mt-4">
                {job.skills.map((s) => (
                  <Chip key={s} tone="info">
                    {s}
                  </Chip>
                ))}
              </div>
            )}

            <div className="stack mt-6 text-sm">
              <Section title="About the role" body={job.description} />
              <Section title="Responsibilities" body={job.responsibilities} />
              <Section title="Requirements" body={job.requirements} />
              <Section title="Benefits" body={job.benefits} />
            </div>
          </Card>

          <Card title={`About ${orgInfo.name}`}>
            <p className="listing-meta">
              {orgInfo.industry && <span>{orgInfo.industry}</span>}
              {orgInfo.company_size && <span>{orgInfo.company_size} people</span>}
              {orgInfo.verification_status === 'verified' && (
                <span className="text-success">
                  <Chip tone="good" dot>
                    Verified employer
                  </Chip>
                </span>
              )}
            </p>
            {orgInfo.tagline && <p className="mt-2 text-sm font-semibold">{orgInfo.tagline}</p>}
            {orgInfo.description && (
              <p className="mt-2 whitespace-pre-wrap text-sm text-muted">{orgInfo.description}</p>
            )}
            {orgInfo.locations.length > 0 && (
              <p className="muted-sm mt-3">
                {orgInfo.locations.map((l) => [l.city, l.country].filter(Boolean).join(', ')).join(' · ')}
              </p>
            )}
            {orgInfo.website_url && (
              <a
                className="mt-3 inline-flex items-center gap-1 text-sm text-brand underline"
                href={orgInfo.website_url}
                target="_blank"
                rel="noopener noreferrer nofollow"
              >
                Visit website <IconExternal />
              </a>
            )}
          </Card>
        </div>

        {/* Apply column */}
        <div className="stack">
          <Card title="Apply">
            {my_application ? (
              <>
                <p className="row text-sm">
                  <span className="text-success" aria-hidden="true">
                    <IconCheck />
                  </span>
                  You have already applied.
                </p>
                <Link className="btn-secondary btn-sm mt-4 w-full" to="/student/applications">
                  Track your application
                </Link>
              </>
            ) : closed || deadlinePassed ? (
              <p className="text-sm text-muted">This vacancy is closed to new applications.</p>
            ) : hasResume === false ? (
              <>
                <p className="text-sm text-muted">
                  Upload your resume on your profile first. Employers need it to review your
                  application.
                </p>
                <Link className="btn-primary btn-sm mt-4 w-full" to="/student/profile">
                  Go to my profile
                </Link>
              </>
            ) : (
              <>
                <p className="text-sm text-muted">
                  Your profile, skills, projects and resume are sent with your application. You can
                  add a short note and answer any screening questions.
                </p>
                <button className="btn-primary mt-4 w-full" onClick={() => setApplying(true)}>
                  Apply now
                </button>
                {screening_questions.length > 0 && (
                  <p className="muted-sm mt-3">
                    {screening_questions.length} screening question
                    {screening_questions.length === 1 ? '' : 's'} to answer.
                  </p>
                )}
              </>
            )}
          </Card>

          <Card title="What the employer sees">
            <ul className="stack-sm text-sm text-muted">
              {[
                'Your name, contact details and profile',
                'Your skills, projects and experience',
                'Your resume as it is now',
                'Your real Hiriza assessment scores',
                'Your answers to the screening questions',
              ].map((line) => (
                <li key={line} className="row items-start gap-2">
                  <span aria-hidden="true">•</span>
                  <span>{line}</span>
                </li>
              ))}
            </ul>
            <p className="muted-sm mt-3">
              Applying shares these with this employer only, and every time they open your resume it
              is recorded where you can see it.
            </p>
          </Card>
        </div>
      </div>

      {applying && (
        <ApplyDialog
          jobTitle={job.title}
          orgName={orgInfo.name}
          questions={screening_questions}
          busy={busy}
          onClose={() => setApplying(false)}
          onSubmit={async (coverNote, answers) => {
            const res = await run(
              'apply_to_job',
              { p_job: jobId, p_cover_note: coverNote || null, p_answers: answers },
              'We could not send your application.',
            );
            if (!res.ok) {
              setFlash({ tone: 'error', text: res.message });
              setApplying(false);
              return;
            }
            setApplying(false);
            detail.reload();
            navigate('/student/applications', {
              state: { justApplied: job.title },
            });
          }}
        />
      )}
    </div>
  );
}

function Section({ title, body }: { title: string; body: string | null }) {
  if (!body || !body.trim()) return null;
  return (
    <section>
      <h3 className="font-display text-base font-bold">{title}</h3>
      <div className="mt-1 text-muted"><SafeMarkdown text={body} /></div>
    </section>
  );
}

// ---------------------------------------------------------------------------
// Apply form
// ---------------------------------------------------------------------------

function ApplyDialog({
  jobTitle,
  orgName,
  questions,
  busy,
  onClose,
  onSubmit,
}: {
  jobTitle: string;
  orgName: string;
  questions: JobDetailShape['screening_questions'];
  busy: boolean;
  onClose: () => void;
  onSubmit: (coverNote: string, answers: ScreeningAnswerInput[]) => void | Promise<void>;
}) {
  const [coverNote, setCoverNote] = useState('');
  const [answers, setAnswers] = useState<Record<string, string>>({});
  const [errors, setErrors] = useState<Record<string, string>>({});

  function build(): ScreeningAnswerInput[] | null {
    const next: Record<string, string> = {};
    const out: ScreeningAnswerInput[] = [];

    for (const q of questions) {
      const raw = (answers[q.id] ?? '').trim();
      if (q.is_required && raw === '') {
        next[q.id] = 'This question has to be answered.';
        continue;
      }
      if (raw === '') continue;

      if (q.kind === 'yes_no') {
        out.push({ question_id: q.id, answer_bool: raw === 'yes' });
      } else if (q.kind === 'number') {
        const num = Number(raw);
        if (!Number.isFinite(num)) {
          next[q.id] = 'Enter a number.';
          continue;
        }
        out.push({ question_id: q.id, answer_number: num });
      } else {
        if (q.kind === 'single_choice' && !q.options.includes(raw)) {
          next[q.id] = 'Choose one of the options.';
          continue;
        }
        out.push({ question_id: q.id, answer_text: raw });
      }
    }

    setErrors(next);
    return Object.keys(next).length > 0 ? null : out;
  }

  function submit() {
    const built = build();
    if (!built) return;
    void onSubmit(coverNote, built);
  }

  return (
    <Dialog
      open
      wide
      title={`Apply for ${jobTitle}`}
      description={`At ${orgName}. Your profile and resume are sent with this.`}
      onClose={onClose}
      footer={
        <>
          <button className="btn-secondary btn-sm" onClick={onClose} disabled={busy}>
            Cancel
          </button>
          <button className="btn-primary btn btn-sm" disabled={busy} onClick={submit}>
            {busy ? 'Sending…' : 'Send application'}
          </button>
        </>
      }
    >
      <Form onSubmit={submit}>
        <FormRow
          label="A short note (optional)"
          htmlFor="cover-note"
          hint="Why this role interests you. A few sentences is plenty."
        >
          <textarea
            id="cover-note"
            className="input"
            rows={4}
            value={coverNote}
            onChange={(e) => setCoverNote(e.target.value)}
            maxLength={4000}
          />
        </FormRow>

        {questions.length > 0 && (
          <fieldset className="stack">
            <legend className="font-display text-sm font-bold">Screening questions</legend>
            {questions.map((q) => {
              const id = `sq-${q.id}`;
              const value = answers[q.id] ?? '';
              const onChange = (v: string) => setAnswers((a) => ({ ...a, [q.id]: v }));
              return (
                <FormRow key={q.id} label={q.prompt} htmlFor={id} required={q.is_required} error={errors[q.id]}>
                  {q.kind === 'yes_no' ? (
                    <select id={id} className="input" value={value} onChange={(e) => onChange(e.target.value)}>
                      <option value="">Choose…</option>
                      <option value="yes">Yes</option>
                      <option value="no">No</option>
                    </select>
                  ) : q.kind === 'single_choice' ? (
                    <select id={id} className="input" value={value} onChange={(e) => onChange(e.target.value)}>
                      <option value="">Choose…</option>
                      {q.options.map((o) => (
                        <option key={o} value={o}>
                          {o}
                        </option>
                      ))}
                    </select>
                  ) : q.kind === 'long_text' ? (
                    <textarea
                      id={id}
                      className="input"
                      rows={4}
                      value={value}
                      onChange={(e) => onChange(e.target.value)}
                      maxLength={4000}
                    />
                  ) : q.kind === 'number' ? (
                    <input
                      id={id}
                      type="number"
                      className="input"
                      value={value}
                      onChange={(e) => onChange(e.target.value)}
                    />
                  ) : (
                    <input
                      id={id}
                      className="input"
                      value={value}
                      onChange={(e) => onChange(e.target.value)}
                      maxLength={4000}
                    />
                  )}
                </FormRow>
              );
            })}
            <p className="muted-sm">
              Some employers set a question as a requirement. If your answer does not meet it, you
              will be told straight away rather than left waiting.
            </p>
          </fieldset>
        )}
      </Form>
    </Dialog>
  );
}
