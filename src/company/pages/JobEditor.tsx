import { useEffect, useMemo, useState } from 'react';
import { Link, useNavigate, useParams } from 'react-router-dom';
import { useCompany } from '../CompanyProvider';
import { MarkdownEditor } from '../components/MarkdownEditor';
import { SafeMarkdown } from '../components/SafeMarkdown';
import { useRpcAction, useRpcQuery } from '../useRpc';
import { getActiveCareerTracks } from '../../lib/referenceData';
import {
  Card,
  Chip,
  ConfirmDialog,
  ErrorState,
  Flash,
  Form,
  FormGrid,
  FormRow,
  IconPlus,
  JobStatusChip,
  Loading,
  PageHeader,
  Tabs,
  formatSalary,
  formatPlace,
} from '../components/kit';
import { fieldErrors } from '../../lib/validation';
import { deadlineIsPublishable, jobDraftSchema, parseAdditionalLocations, parseSkills } from '../../lib/companyValidation';
import {
  EDUCATION_LEVEL_LABEL,
  JOB_CATEGORY_LABEL,
  SHIFT_TYPE_LABEL,
  type EducationLevel,
  type JobCategory,
  type ShiftType,
  EMPLOYMENT_TYPE_LABEL,
  EXPERIENCE_LEVEL_LABEL,
  SCREENING_KIND_LABEL,
  WORK_ARRANGEMENT_LABEL,
  type EmploymentType,
  type ExperienceLevel,
  type JobDetail,
  type OrgMember,
  type SalaryPeriod,
  type ScreeningAnswerKind,
  type ScreeningQuestionDraft,
  type WorkArrangement,
} from '../../types/domain';

interface Track {
  id: string;
  name: string;
}

type Tab = 'details' | 'screening' | 'preview';

const EMPTY = {
  title: '',
  description: '',
  responsibilities: '',
  requirements: '',
  benefits: '',
  careerTrackId: '',
  employmentType: 'full_time' as EmploymentType,
  workArrangement: 'on_site' as WorkArrangement,
  experienceLevel: 'entry' as ExperienceLevel,
  locationCity: '',
  locationState: '',
  locationArea: '',
  additionalLocationsText: '',
  locationCountry: '',
  minExperienceYears: '',
  maxExperienceYears: '',
  hiringRounds: '',
  workingDays: '',
  joiningUrgency: '',
  salaryMin: '',
  salaryMax: '',
  salaryCurrency: 'INR',
  salaryPeriod: 'year' as SalaryPeriod,
  salaryIsPublic: true,
  openings: '1',
  skillsText: '',
  applicationDeadline: '',
  hiringManagerId: '',
  category: '' as '' | JobCategory,
  educationLevel: '' as '' | EducationLevel,
  educationDetails: '',
  workingHours: '',
  shiftType: '' as '' | ShiftType,
  travelRequired: false,
  workingConditions: '',
  autoRejectIneligible: false,
};

/**
 * Write or edit a vacancy, with the candidate's view of it in a preview tab.
 *
 * Publishing is the privileged step and it lives behind company_set_job_status(),
 * which refuses unless the organization is verified. The button is disabled here
 * too, with the reason stated, so nobody fills in a form only to be told no.
 */
export default function JobEditor() {
  const { jobId } = useParams<{ jobId: string }>();
  const isNew = !jobId || jobId === 'new';
  const navigate = useNavigate();
  const { org, basePath, can, isVerified } = useCompany();
  const { run, busy } = useRpcAction();

  const [tab, setTab] = useState<Tab>('details');
  const [form, setForm] = useState(EMPTY);
  const [questions, setQuestions] = useState<ScreeningQuestionDraft[]>([]);
  const [questionsDirty, setQuestionsDirty] = useState(false);
  const [errors, setErrors] = useState<Record<string, string>>({});
  const [flash, setFlash] = useState<{ tone: 'success' | 'error'; text: string } | null>(null);
  const [savedId, setSavedId] = useState<string | null>(isNew ? null : (jobId ?? null));
  const [confirmPublish, setConfirmPublish] = useState(false);
  const [tracks, setTracks] = useState<Track[]>([]);
  const [questionsLocked, setQuestionsLocked] = useState(false);
  const [riskFlags, setRiskFlags] = useState<string[]>([]);
  const [reviewNote, setReviewNote] = useState<string | null>(null);

  const existing = useRpcQuery<JobDetail>('get_job', { p_job: savedId }, { skip: isNew || !savedId });
  const members = useRpcQuery<OrgMember[]>('org_list_members', { p_org: org?.org_id }, { skip: !org });
  // Organization defaults (company_get_settings, 0020) seed a brand-new vacancy only.
  const orgDefaults = useRpcQuery<{ default_salary_currency: string; default_salary_public: boolean }>(
    'company_get_settings',
    { p_org: org?.org_id },
    { skip: !org || !isNew, cacheTtlMs: 60_000 },
  );
  useEffect(() => {
    const d = orgDefaults.data;
    if (!isNew || !d) return;
    setForm((f) =>
      f === EMPTY || (f.salaryCurrency === EMPTY.salaryCurrency && f.salaryIsPublic === EMPTY.salaryIsPublic)
        ? { ...f, salaryCurrency: d.default_salary_currency, salaryIsPublic: d.default_salary_public }
        : f,
    );
  }, [orgDefaults.data, isNew]);

  // Career tracks drive the candidate matching, so the editor offers the same
  // list the Candidate Side uses.
  useEffect(() => {
    let cancelled = false;
    void getActiveCareerTracks()
      .then((data) => {
        if (!cancelled) setTracks(data);
      })
      .catch(() => {
        if (!cancelled) setFlash({ tone: 'error', text: 'We could not load career tracks. Retry after checking the backend connection.' });
      });
    return () => {
      cancelled = true;
    };
  }, []);

  // Fill the form once the vacancy arrives.
  useEffect(() => {
    const d = existing.data;
    if (!d) return;
    const j = d.job;
    setForm({
      title: j.title,
      description: j.description,
      responsibilities: j.responsibilities ?? '',
      requirements: j.requirements ?? '',
      benefits: j.benefits ?? '',
      careerTrackId: tracks.find((t) => t.name === j.career_track)?.id ?? '',
      employmentType: j.employment_type,
      workArrangement: j.work_arrangement,
      experienceLevel: j.experience_level,
      locationCity: j.location_city ?? '',
      locationState: j.location_state ?? '',
      locationArea: j.location_area ?? '',
      additionalLocationsText: (j.additional_locations ?? []).map((loc) => [loc.city, loc.state ?? '', loc.area ?? '', loc.country].join(', ')).join('\n'),
      locationCountry: j.location_country ?? '',
      minExperienceYears: j.min_experience_years?.toString() ?? '',
      maxExperienceYears: j.max_experience_years?.toString() ?? '',
      hiringRounds: j.hiring_rounds?.toString() ?? '',
      workingDays: j.working_days ?? '',
      joiningUrgency: j.joining_urgency ?? '',
      salaryMin: j.salary_min?.toString() ?? '',
      salaryMax: j.salary_max?.toString() ?? '',
      salaryCurrency: j.salary_currency ?? 'INR',
      salaryPeriod: j.salary_period ?? 'year',
      salaryIsPublic: j.salary_min != null || j.salary_max != null,
      openings: j.openings.toString(),
      skillsText: j.skills.join(', '),
      applicationDeadline: j.application_deadline ?? '',
      hiringManagerId: '',
      category: '',
      educationLevel: '',
      educationDetails: '',
      workingHours: '',
      shiftType: '',
      travelRequired: false,
      workingConditions: '',
      autoRejectIneligible: false,
    });
    // The Phase 5 fields come with the advert; the hiring manager, moderation flags
    // and moderator note come in get_job()'s team-only block (column privileges keep
    // them off the table API since 0022).
    const team = d.team ?? null;
    setRiskFlags(team?.risk_flags ?? []);
    setReviewNote(team?.review_note ?? null);
    setForm((f) => ({
      ...f,
      category: (d.job.category ?? '') as '' | JobCategory,
      educationLevel: (d.job.education_level ?? '') as '' | EducationLevel,
      educationDetails: d.job.education_details ?? '',
      workingHours: d.job.working_hours ?? '',
      shiftType: (d.job.shift_type ?? '') as '' | ShiftType,
      travelRequired: Boolean(d.job.travel_required),
      workingConditions: d.job.working_conditions ?? '',
      hiringManagerId: team?.hiring_manager_id ?? '',
      autoRejectIneligible: Boolean(team?.auto_reject_ineligible),
    }));
    setQuestionsDirty(false);
    setQuestions(
      d.screening_questions.map((q) => ({
        prompt: q.prompt,
        kind: q.kind,
        options: q.options,
        isRequired: q.is_required,
        // Kept on load, so saving an edit no longer clears the knockout answers.
        knockoutExpected: q.knockout_expected ?? null,
      })),
    );
  }, [existing.data, tracks]);

  const skills = useMemo(() => parseSkills(form.skillsText), [form.skillsText]);
  const status = existing.data?.job.status ?? 'draft';
  const isLive = status === 'published' || status === 'paused' || status === 'expired';
  const canSubmit = isNew || status === 'draft' || status === 'rejected';

  function set<K extends keyof typeof form>(key: K, value: (typeof form)[K]) {
    setForm((f) => ({ ...f, [key]: value }));
  }

  function toPayload() {
    return {
      title: form.title,
      description: form.description,
      responsibilities: form.responsibilities,
      requirements: form.requirements,
      benefits: form.benefits,
      careerTrackId: form.careerTrackId || null,
      employmentType: form.employmentType,
      workArrangement: form.workArrangement,
      experienceLevel: form.experienceLevel,
      locationCity: form.locationCity,
      locationState: form.locationState,
      locationArea: form.locationArea,
      additionalLocations: parseAdditionalLocations(form.additionalLocationsText),
      locationCountry: form.locationCountry,
      minExperienceYears: form.minExperienceYears === '' ? null : Number(form.minExperienceYears),
      maxExperienceYears: form.maxExperienceYears === '' ? null : Number(form.maxExperienceYears),
      hiringRounds: form.hiringRounds === '' ? null : Number(form.hiringRounds),
      workingDays: form.workingDays,
      joiningUrgency: form.joiningUrgency,
      salaryMin: form.salaryIsPublic && form.salaryMin !== '' ? Number(form.salaryMin) : null,
      salaryMax: form.salaryIsPublic && form.salaryMax !== '' ? Number(form.salaryMax) : null,
      salaryCurrency: form.salaryCurrency,
      salaryPeriod: form.salaryPeriod,
      salaryIsPublic: form.salaryIsPublic,
      openings: Number(form.openings || 1),
      skills,
      applicationDeadline: form.applicationDeadline,
      hiringManagerId: form.hiringManagerId || null,
    };
  }

  async function save(): Promise<string | null> {
    setFlash(null);
    let payload: ReturnType<typeof toPayload>;
    try {
      payload = toPayload();
    } catch (error) {
      setErrors({ additionalLocationsText: error instanceof Error ? error.message : 'Check the additional location format.' });
      setTab('details');
      setFlash({ tone: 'error', text: 'Check the highlighted fields.' });
      return null;
    }
    const parsed = jobDraftSchema.safeParse(payload);
    if (!parsed.success) {
      setErrors(fieldErrors(parsed.error));
      setTab('details');
      setFlash({ tone: 'error', text: 'Check the highlighted fields.' });
      return null;
    }
    setErrors({});
    const v = parsed.data;

    const res = await run<string>(
      'company_upsert_job',
      {
        p_org: org?.org_id,
        p_job: savedId,
        p_payload: {
          title: v.title,
          description: v.description,
          responsibilities: v.responsibilities || null,
          requirements: v.requirements || null,
          benefits: v.benefits || null,
          career_track_id: v.careerTrackId,
          employment_type: v.employmentType,
          work_arrangement: v.workArrangement,
          experience_level: v.experienceLevel,
          location_city: v.locationCity || null,
          location_state: v.locationState || null,
          location_area: v.locationArea || null,
          additional_locations: v.additionalLocations,
          location_country: v.locationCountry || null,
          min_experience_years: v.minExperienceYears,
          max_experience_years: v.maxExperienceYears,
          hiring_rounds: v.hiringRounds,
          working_days: v.workingDays || null,
          joining_urgency: v.joiningUrgency || null,
          salary_min: v.salaryMin,
          salary_max: v.salaryMax,
          salary_currency: v.salaryCurrency || null,
          salary_period: v.salaryPeriod,
          salary_is_public: v.salaryIsPublic,
          openings: v.openings,
          skills: v.skills,
          application_deadline: v.applicationDeadline || null,
          hiring_manager_id: v.hiringManagerId,
          category: form.category,
          education_level: form.educationLevel,
          education_details: form.educationDetails,
          working_hours: form.workingHours,
          shift_type: form.shiftType,
          travel_required: form.travelRequired,
          auto_reject_ineligible: form.autoRejectIneligible,
          working_conditions: form.workingConditions,
        },
      },
      'We could not save this vacancy.',
    );
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return null;
    }
    const id = res.data;
    setSavedId(id);

    // Screening questions are a separate call because the database refuses to
    // change them once candidates have answered them.
    if (questionsDirty && !questionsLocked) {
      const qr = await run(
        'company_set_screening_questions',
        {
          p_job: id,
          p_questions: questions.map((q) => ({
            prompt: q.prompt,
            kind: q.kind,
            options: q.options,
            is_required: q.isRequired,
            knockout_expected: q.kind === 'yes_no' ? q.knockoutExpected : null,
          })),
        },
        'The vacancy was saved, but the screening questions were not.',
      );
      if (!qr.ok) {
        setQuestionsLocked(true);
        setFlash({ tone: 'error', text: qr.message });
        return id;
      }
      setQuestionsDirty(false);
    }

    setFlash({
      tone: 'success',
      text: isLive
        ? 'Saved. If you changed the content of the advert, it has gone back to the moderator and is offline until approved.'
        : 'Saved.',
    });
    if (isNew) navigate(`${basePath}/jobs/${id}`, { replace: true });
    else existing.reload();
    return id;
  }

  async function continueToScreening() {
    const id = await save();
    if (id) setTab('screening');
  }

  async function continueToPreview() {
    const id = await save();
    if (id) setTab('preview');
  }

  // Saves first, then hands the vacancy to the Hiriza moderator. Nothing is public
  // until an administrator approves it (migration 0017).
  async function submitForReview() {
    const id = await save();
    setConfirmPublish(false);
    if (!id) return;
    const res = await run('company_submit_job', { p_job: id }, 'We could not submit this vacancy.');
    if (!res.ok) {
      setFlash({ tone: 'error', text: res.message });
      return;
    }
    navigate(`${basePath}/jobs`);
  }

  if (!can('job.write')) {
    return (
      <ErrorState message="Your role does not allow writing vacancies. Ask a recruiter, owner or company admin." />
    );
  }
  if (!isNew && existing.loading && !existing.data) {
    return <Loading label="Loading this vacancy" rows={4} />;
  }
  if (!isNew && existing.error) {
    return <ErrorState message={existing.error} onRetry={existing.reload} />;
  }

  const deadlineOk = deadlineIsPublishable(form.applicationDeadline || null);

  return (
    <div className="stack-lg">
      <PageHeader
        title={isNew ? 'Post a job' : form.title || 'Edit vacancy'}
        subtitle={
          isNew
            ? 'Saved as a draft first. A Hiriza moderator approves every vacancy before candidates see it.'
            : isLive
              ? 'Small edits (openings, deadline, hiring manager) stay live. Changing the content sends it back to review.'
              : status === 'pending_review'
                ? 'Waiting for the Hiriza moderator. Edits made now are reviewed together.'
                : undefined
        }
        actions={
          <>
            <Link className="btn-quiet btn-sm" to={`${basePath}/jobs`}>
              Back to jobs
            </Link>
            <button className="btn-secondary btn-sm" disabled={busy} onClick={() => void save()}>
              {busy ? 'Saving…' : 'Save draft'}
            </button>
            {canSubmit && can('job.publish') && (
              <button
                className="btn-primary btn btn-sm"
                disabled={busy || !isVerified || !deadlineOk}
                title={
                  !isVerified
                    ? 'Your business has to be verified before you can submit'
                    : !deadlineOk
                      ? 'The application deadline is in the past'
                      : undefined
                }
                onClick={() => setConfirmPublish(true)}
              >
                {status === 'rejected' ? 'Resubmit for review' : 'Submit for review'}
              </button>
            )}
          </>
        }
      />

      {!isNew && (
        <div className="row">
          <JobStatusChip status={status} />
          {existing.data?.my_application == null && <span className="muted-sm">Vacancy {savedId?.slice(0, 8)}</span>}
        </div>
      )}

      {flash && (
        <Flash tone={flash.tone} onDismiss={() => setFlash(null)}>
          {flash.text}
        </Flash>
      )}

      {riskFlags.length > 0 && (
        <div className="banner banner-warn">
          <span className="banner-grow">
            <strong className="block">The moderator will see these warnings</strong>
            <ul className="mt-1 list-disc pl-5">
              {riskFlags.map((f) => <li key={f}>{f}</li>)}
            </ul>
          </span>
        </div>
      )}

      {reviewNote && (
        <div className="banner banner-bad">
          <span className="banner-grow">
            <strong className="block">Feedback from the Hiriza moderator</strong>
            {reviewNote}
          </span>
        </div>
      )}

      {!isVerified && (
        <div className="banner banner-warn">
          <span className="banner-grow">
            Drafts are fine without verification. Publishing is not: Hiriza approves every employer
            before their adverts can reach candidates.
          </span>
          <Link className="btn-secondary btn-sm" to={`${basePath}/profile`}>
            Verification
          </Link>
        </div>
      )}

      <div className="rounded-xl border border-line bg-paper p-3">
        <p className="text-sm font-semibold">Job posting steps</p>
        <p className="muted-sm mt-1">Step {tab === 'details' ? '1 of 3' : tab === 'screening' ? '2 of 3' : '3 of 3'} · Complete each section, then review the candidate preview before submitting.</p>
      </div>

      <Tabs
        label="Vacancy sections"
        active={tab}
        onChange={setTab}
        tabs={[
          { key: 'details', label: 'Details' },
          { key: 'screening', label: 'Screening questions', count: questions.length },
          { key: 'preview', label: 'Candidate preview' },
        ]}
      />

      {tab === 'details' && (
        <Form onSubmit={() => void save()} className="stack">
          <Card title="The role">
            <div className="stack">
              <FormRow label="Job title" htmlFor="j-title" required error={errors.title}>
                <input
                  id="j-title"
                  className="input"
                  value={form.title}
                  onChange={(e) => set('title', e.target.value)}
                  placeholder="Graduate Software Engineer"
                />
              </FormRow>
              <FormRow
                label="About the role"
                htmlFor="j-desc"
                required
                error={errors.description}
                hint="What the person will work on, and why it matters. At least 30 characters."
              >
                <MarkdownEditor id="j-desc" ariaLabel="About the role" rows={7} value={form.description}
                  onChange={(value) => set('description', value)} placeholder="Describe the role, responsibilities and purpose. Use the toolbar for formatting." />
              </FormRow>
              <FormGrid>
                <FormRow label="Responsibilities" htmlFor="j-resp" error={errors.responsibilities}>
                  <MarkdownEditor id="j-resp" ariaLabel="Responsibilities" rows={5} value={form.responsibilities}
                    onChange={(value) => set('responsibilities', value)} placeholder="List the main responsibilities." />
                </FormRow>
                <FormRow label="Requirements" htmlFor="j-req" error={errors.requirements}>
                  <MarkdownEditor id="j-req" ariaLabel="Requirements" rows={5} value={form.requirements}
                    onChange={(value) => set('requirements', value)} placeholder="List required qualifications and skills." />
                </FormRow>
              </FormGrid>
              <FormRow label="Benefits" htmlFor="j-ben" error={errors.benefits}>
                <MarkdownEditor id="j-ben" ariaLabel="Benefits" rows={3} value={form.benefits}
                  onChange={(value) => set('benefits', value)} placeholder="Describe benefits and perks." />
              </FormRow>
            </div>
          </Card>

          <Card title="Where and how">
            <FormGrid>
              <FormRow label="Employment type" htmlFor="j-type">
                <select
                  id="j-type"
                  className="input"
                  value={form.employmentType}
                  onChange={(e) => set('employmentType', e.target.value as EmploymentType)}
                >
                  {(Object.keys(EMPLOYMENT_TYPE_LABEL) as EmploymentType[]).map((t) => (
                    <option key={t} value={t}>
                      {EMPLOYMENT_TYPE_LABEL[t]}
                    </option>
                  ))}
                </select>
              </FormRow>
              <FormRow label="Working arrangement" htmlFor="j-arr">
                <select
                  id="j-arr"
                  className="input"
                  value={form.workArrangement}
                  onChange={(e) => set('workArrangement', e.target.value as WorkArrangement)}
                >
                  {(Object.keys(WORK_ARRANGEMENT_LABEL) as WorkArrangement[]).map((t) => (
                    <option key={t} value={t}>
                      {WORK_ARRANGEMENT_LABEL[t]}
                    </option>
                  ))}
                </select>
              </FormRow>
              <FormRow
                label="City"
                htmlFor="j-city"
                error={errors.locationCity}
                required={form.workArrangement !== 'remote'}
              >
                <input
                  id="j-city"
                  className="input"
                  value={form.locationCity}
                  onChange={(e) => set('locationCity', e.target.value)}
                />
              </FormRow>
              <FormRow label="Country" htmlFor="j-country" error={errors.locationCountry}>
                <input
                  id="j-country"
                  className="input"
                  value={form.locationCountry}
                  onChange={(e) => set('locationCountry', e.target.value)}
                />
              </FormRow>
              <FormRow label="State / region" htmlFor="j-state" error={errors.locationState}>
                <input id="j-state" className="input" value={form.locationState}
                  onChange={(e) => set('locationState', e.target.value)} />
              </FormRow>
              <FormRow label="Area / locality" htmlFor="j-area" error={errors.locationArea}>
                <input id="j-area" className="input" value={form.locationArea}
                  onChange={(e) => set('locationArea', e.target.value)} />
              </FormRow>
              <FormRow label="Experience level" htmlFor="j-level">
                <select
                  id="j-level"
                  className="input"
                  value={form.experienceLevel}
                  onChange={(e) => set('experienceLevel', e.target.value as ExperienceLevel)}
                >
                  {(Object.keys(EXPERIENCE_LEVEL_LABEL) as ExperienceLevel[]).map((t) => (
                    <option key={t} value={t}>
                      {EXPERIENCE_LEVEL_LABEL[t]}
                    </option>
                  ))}
                </select>
              </FormRow>
              <FormRow label="Additional locations" htmlFor="j-additional-locations" error={errors.additionalLocationsText}
                hint='Optional. One per line: City, State/Region, Area, Country. Maximum 10.'>
                <textarea id="j-additional-locations" className="input" rows={3}
                  value={form.additionalLocationsText}
                  onChange={(e) => set('additionalLocationsText', e.target.value)} />
              </FormRow>
              <FormRow
                label="Minimum years of experience"
                htmlFor="j-minexp"
                error={errors.minExperienceYears}
              >
                <input
                  id="j-minexp"
                  type="number"
                  min={0}
                  max={50}
                  className="input"
                  value={form.minExperienceYears}
                  onChange={(e) => set('minExperienceYears', e.target.value)}
                />
              </FormRow>
              <FormRow label="Maximum years of experience" htmlFor="j-maxexp" error={errors.maxExperienceYears}>
                <input id="j-maxexp" type="number" min={0} max={50} className="input"
                  value={form.maxExperienceYears} onChange={(e) => set('maxExperienceYears', e.target.value)} />
              </FormRow>
              <FormRow label="Number of hiring rounds" htmlFor="j-rounds" error={errors.hiringRounds} hint="Optional, 1–20.">
                <input id="j-rounds" type="number" min={1} max={20} className="input"
                  value={form.hiringRounds} onChange={(e) => set('hiringRounds', e.target.value)} />
              </FormRow>
              <FormRow
                label="Career track"
                htmlFor="j-track"
                hint="Matches this vacancy to candidates assessed on the same track."
              >
                <select
                  id="j-track"
                  className="input"
                  value={form.careerTrackId}
                  onChange={(e) => set('careerTrackId', e.target.value)}
                >
                  <option value="">Not track specific</option>
                  {tracks.map((t) => (
                    <option key={t.id} value={t.id}>
                      {t.name}
                    </option>
                  ))}
                </select>
              </FormRow>
              <FormRow label="Number of openings" htmlFor="j-openings" error={errors.openings}>
                <input
                  id="j-openings"
                  type="number"
                  min={1}
                  max={999}
                  className="input"
                  value={form.openings}
                  onChange={(e) => set('openings', e.target.value)}
                />
              </FormRow>
              <FormRow
                label="Application deadline"
                htmlFor="j-deadline"
                error={errors.applicationDeadline}
                hint={
                  form.applicationDeadline && !deadlineOk
                    ? 'This date has passed, so the vacancy cannot be published.'
                    : 'Optional. Applications close at the end of this day.'
                }
              >
                <input
                  id="j-deadline"
                  type="date"
                  className="input"
                  value={form.applicationDeadline}
                  onChange={(e) => set('applicationDeadline', e.target.value)}
                />
              </FormRow>
              <FormRow
                label="Hiring manager"
                htmlFor="j-hm"
                hint="Shown to your team only, never to candidates."
              >
                <select
                  id="j-hm"
                  className="input"
                  value={form.hiringManagerId}
                  onChange={(e) => set('hiringManagerId', e.target.value)}
                >
                  <option value="">Not assigned</option>
                  {(members.data ?? [])
                    .filter((m) => m.status === 'active')
                    .map((m) => (
                      <option key={m.user_id} value={m.user_id}>
                        {m.full_name || m.email}
                      </option>
                    ))}
                </select>
              </FormRow>
            </FormGrid>

            <FormRow
              label="Skills"
              htmlFor="j-skills"
              error={errors.skills}
              hint="Separate with commas. Up to 30. These drive candidate matching."
            >
              <textarea
                id="j-skills"
                className="input"
                rows={2}
                value={form.skillsText}
                onChange={(e) => set('skillsText', e.target.value)}
                placeholder="Python, React, SQL"
              />
            </FormRow>
            {skills.length > 0 && (
              <div className="row mt-2">
                {skills.map((s) => (
                  <Chip key={s} tone="info">
                    {s}
                  </Chip>
                ))}
              </div>
            )}
          </Card>

          <Card title="Requirements and working conditions">
            <FormGrid>
              <FormRow label="Category" htmlFor="j-cat">
                <select id="j-cat" className="input" value={form.category}
                  onChange={(e) => set('category', e.target.value as '' | JobCategory)}>
                  <option value="">Choose…</option>
                  {(Object.keys(JOB_CATEGORY_LABEL) as JobCategory[]).map((c) => (
                    <option key={c} value={c}>{JOB_CATEGORY_LABEL[c]}</option>
                  ))}
                </select>
              </FormRow>
              <FormRow label="Minimum education" htmlFor="j-edu">
                <select id="j-edu" className="input" value={form.educationLevel}
                  onChange={(e) => set('educationLevel', e.target.value as '' | EducationLevel)}>
                  <option value="">Not specified</option>
                  {(Object.keys(EDUCATION_LEVEL_LABEL) as EducationLevel[]).map((c) => (
                    <option key={c} value={c}>{EDUCATION_LEVEL_LABEL[c]}</option>
                  ))}
                </select>
              </FormRow>
              <FormRow label="Working hours" htmlFor="j-hours" hint="For example 9:00 to 18:00, Monday to Friday.">
                <input id="j-hours" className="input" value={form.workingHours}
                  onChange={(e) => set('workingHours', e.target.value)} />
              </FormRow>
              <FormRow label="Working days" htmlFor="j-working-days" hint="For example Monday to Friday.">
                <input id="j-working-days" className="input" value={form.workingDays}
                  onChange={(e) => set('workingDays', e.target.value)} />
              </FormRow>
              <FormRow label="Joining urgency" htmlFor="j-joining-urgency" hint="For example Immediate / 30 days / 60 days.">
                <input id="j-joining-urgency" className="input" value={form.joiningUrgency}
                  onChange={(e) => set('joiningUrgency', e.target.value)} />
              </FormRow>
              <FormRow label="Shift" htmlFor="j-shift">
                <select id="j-shift" className="input" value={form.shiftType}
                  onChange={(e) => set('shiftType', e.target.value as '' | ShiftType)}>
                  <option value="">Not specified</option>
                  {(Object.keys(SHIFT_TYPE_LABEL) as ShiftType[]).map((c) => (
                    <option key={c} value={c}>{SHIFT_TYPE_LABEL[c]}</option>
                  ))}
                </select>
              </FormRow>
            </FormGrid>
            <FormRow label="Education details" htmlFor="j-edudet" hint="Subjects, certifications or equivalents you accept.">
              <textarea id="j-edudet" className="input" rows={2} value={form.educationDetails}
                onChange={(e) => set('educationDetails', e.target.value)} />
            </FormRow>
            <FormRow label="Working conditions" htmlFor="j-cond" hint="Physical demands, environment, equipment provided.">
              <textarea id="j-cond" className="input" rows={3} value={form.workingConditions}
                onChange={(e) => set('workingConditions', e.target.value)} />
            </FormRow>
            <label className="row cursor-pointer text-sm">
              <input type="checkbox" checked={form.travelRequired}
                onChange={(e) => set('travelRequired', e.target.checked)} />
              The role involves travel
            </label>
            <label className="row cursor-pointer items-start gap-2 text-sm">
              <input type="checkbox" checked={form.autoRejectIneligible}
                disabled={!form.minExperienceYears && (!form.educationLevel || form.educationLevel === 'none')}
                onChange={(e) => set('autoRejectIneligible', e.target.checked)} />
              <span>
                <strong className="block">Automatically decline applicants who clearly miss the minimum</strong>
                <span className="muted-sm">
                  Applies to the minimum experience and education above. Only a profile that definitely falls short is
                  declined, with a polite explanation; a profile that does not say is never declined. Skills and
                  location stay advisory. Knockout screening answers always decline on their own.
                </span>
              </span>
            </label>
          </Card>

          <Card title="Pay">
            <label className="row cursor-pointer text-sm">
              <input
                type="checkbox"
                checked={form.salaryIsPublic}
                onChange={(e) => set('salaryIsPublic', e.target.checked)}
              />
              Show the pay range on the advert
            </label>
            <p className="muted-sm mt-1">
              Adverts that state pay get noticeably more applications. If you leave this off, the
              range is still stored for your team and hidden from candidates.
            </p>
            <FormGrid>
              <FormRow label="Minimum" htmlFor="j-smin" error={errors.salaryMin}>
                <input
                  id="j-smin"
                  type="number"
                  min={0}
                  className="input"
                  value={form.salaryMin}
                  onChange={(e) => set('salaryMin', e.target.value)}
                />
              </FormRow>
              <FormRow label="Maximum" htmlFor="j-smax" error={errors.salaryMax}>
                <input
                  id="j-smax"
                  type="number"
                  min={0}
                  className="input"
                  value={form.salaryMax}
                  onChange={(e) => set('salaryMax', e.target.value)}
                />
              </FormRow>
              <FormRow label="Currency" htmlFor="j-scur" error={errors.salaryCurrency}>
                <input
                  id="j-scur"
                  className="input"
                  maxLength={3}
                  value={form.salaryCurrency}
                  onChange={(e) => set('salaryCurrency', e.target.value.toUpperCase())}
                />
              </FormRow>
              <FormRow label="Per" htmlFor="j-sper">
                <select
                  id="j-sper"
                  className="input"
                  value={form.salaryPeriod}
                  onChange={(e) => set('salaryPeriod', e.target.value as SalaryPeriod)}
                >
                  <option value="year">Year</option>
                  <option value="month">Month</option>
                  <option value="hour">Hour</option>
                </select>
              </FormRow>
            </FormGrid>
          </Card>

          <div className="row justify-between">
            <button type="button" className="btn-secondary" disabled={busy} onClick={() => void save()}>
              {busy ? 'Saving…' : 'Save draft'}
            </button>
            <button type="button" className="btn-primary" disabled={busy} onClick={() => void continueToScreening()}>
              Save and continue to screening
            </button>
          </div>
        </Form>
      )}

      {tab === 'screening' && (
        <ScreeningEditor
          questions={questions}
          locked={questionsLocked}
          onChange={(next) => { setQuestions(next); setQuestionsDirty(true); }}
          onSave={() => void save()}
          onBack={() => setTab('details')}
          onContinue={() => void continueToPreview()}
          busy={busy}
        />
      )}

      {tab === 'preview' && (
        <CandidatePreview
          form={form}
          skills={skills}
          orgName={org?.name ?? 'Your organization'}
          questions={questions}
        />
      )}
      {tab === 'preview' && (
        <div className="row justify-between">
          <button type="button" className="btn-secondary" disabled={busy} onClick={() => setTab('screening')}>
            Back to screening
          </button>
          <button type="button" className="btn-primary" disabled={busy} onClick={() => void save()}>
            {busy ? 'Saving…' : 'Save draft'}
          </button>
        </div>
      )}

      <ConfirmDialog
        open={confirmPublish}
        title="Submit this vacancy for review?"
        body={
          <>
            <p>
              <strong>{form.title || 'This vacancy'}</strong> goes to the Hiriza moderator. Once
              approved it is live for 45 days, and you receive a renewal reminder on day 35.
            </p>
            <p className="text-muted">Unsaved changes on this page are saved first.</p>
            {riskFlags.length > 0 && (
              <p className="text-muted">
                The moderator will see {riskFlags.length} warning(s) from the automatic check.
              </p>
            )}
            {questions.length > 0 && (
              <p className="text-muted">
                Your {questions.length} screening question(s) cannot be changed once someone has
                answered them.
              </p>
            )}
          </>
        }
        confirmLabel="Submit for review"
        busy={busy}
        onConfirm={() => void submitForReview()}
        onClose={() => setConfirmPublish(false)}
      />
    </div>
  );
}

// ---------------------------------------------------------------------------
// Screening question editor
// ---------------------------------------------------------------------------

function ScreeningEditor({
  questions,
  locked,
  onChange,
  onSave,
  onBack,
  onContinue,
  busy,
}: {
  questions: ScreeningQuestionDraft[];
  locked: boolean;
  onChange: (next: ScreeningQuestionDraft[]) => void;
  onSave: () => void;
  onBack: () => void;
  onContinue: () => void;
  busy: boolean;
}) {
  function update(index: number, patch: Partial<ScreeningQuestionDraft>) {
    onChange(questions.map((q, i) => (i === index ? { ...q, ...patch } : q)));
  }

  return (
    <Card title="Screening questions">
      <p className="text-sm text-muted">
        Optional. Up to 5 questions, answered when someone applies. A yes/no question can be set as
        a knockout: an answer that does not match closes the application automatically, and the
        candidate is told why.
      </p>

      {locked && (
        <div className="mt-4">
          <Flash tone="error">
            Candidates have already answered these questions, so they can no longer be changed. This
            protects the answers people have already given. Duplicate the vacancy if you need a
            different set.
          </Flash>
        </div>
      )}

      <div className="stack mt-5">
        {questions.length === 0 && (
          <p className="muted-sm">No screening questions. Candidates will just send their profile and resume.</p>
        )}

        {questions.map((q, i) => (
          <fieldset key={i} className="rounded-xl border border-line p-4" disabled={locked}>
            <legend className="muted-sm px-1">Question {i + 1}</legend>
            <div className="stack-sm">
              <FormRow label="Question" htmlFor={`q-prompt-${i}`} required>
                <input
                  id={`q-prompt-${i}`}
                  className="input"
                  value={q.prompt}
                  onChange={(e) => update(i, { prompt: e.target.value })}
                />
              </FormRow>
              <FormGrid>
                <FormRow label="Answer type" htmlFor={`q-kind-${i}`}>
                  <select
                    id={`q-kind-${i}`}
                    className="input"
                    value={q.kind}
                    onChange={(e) =>
                      update(i, {
                        kind: e.target.value as ScreeningAnswerKind,
                        knockoutExpected: e.target.value === 'yes_no' ? q.knockoutExpected : null,
                      })
                    }
                  >
                    {(Object.keys(SCREENING_KIND_LABEL) as ScreeningAnswerKind[]).map((k) => (
                      <option key={k} value={k}>
                        {SCREENING_KIND_LABEL[k]}
                      </option>
                    ))}
                  </select>
                </FormRow>
                <div className="flex items-end">
                  <label className="row cursor-pointer text-sm">
                    <input
                      type="checkbox"
                      checked={q.isRequired}
                      onChange={(e) => update(i, { isRequired: e.target.checked })}
                    />
                    Required
                  </label>
                </div>
              </FormGrid>

              {q.kind === 'single_choice' && (
                <FormRow
                  label="Options"
                  htmlFor={`q-opts-${i}`}
                  hint="One per line. At least two."
                  required
                >
                  <textarea
                    id={`q-opts-${i}`}
                    className="input"
                    rows={3}
                    value={q.options.join('\n')}
                    onChange={(e) =>
                      update(i, {
                        options: e.target.value
                          .split('\n')
                          .map((o) => o.trim())
                          .filter(Boolean),
                      })
                    }
                  />
                </FormRow>
              )}

              {q.kind === 'yes_no' && (
                <FormRow
                  label="Knockout"
                  htmlFor={`q-ko-${i}`}
                  hint="Rejects the application automatically when the answer does not match."
                >
                  <select
                    id={`q-ko-${i}`}
                    className="input"
                    value={q.knockoutExpected === null || q.knockoutExpected === undefined ? '' : String(q.knockoutExpected)}
                    onChange={(e) =>
                      update(i, {
                        knockoutExpected: e.target.value === '' ? null : e.target.value === 'true',
                      })
                    }
                  >
                    <option value="">Not a knockout question</option>
                    <option value="true">Require "Yes"</option>
                    <option value="false">Require "No"</option>
                  </select>
                </FormRow>
              )}

              <div className="row justify-end">
                <button
                  type="button"
                  className="btn-quiet btn-sm"
                  onClick={() => onChange(questions.filter((_, idx) => idx !== i))}
                >
                  Remove
                </button>
              </div>
            </div>
          </fieldset>
        ))}
      </div>

      <div className="row mt-5 justify-between">
        <button type="button" className="btn-quiet btn-sm" onClick={onBack}>Back to details</button>
        <button
          type="button"
          className="btn-secondary btn-sm"
          disabled={locked || questions.length >= 5}
          onClick={() =>
            onChange([
              ...questions,
              { prompt: '', kind: 'short_text', options: [], isRequired: true, knockoutExpected: null },
            ])
          }
        >
          <IconPlus /> Add a question
        </button>
        <div className="row">
          <button type="button" className="btn-secondary btn-sm" disabled={busy || locked} onClick={onSave}>
            {busy ? 'Saving…' : 'Save questions'}
          </button>
          <button type="button" className="btn-primary btn btn-sm" disabled={busy} onClick={onContinue}>
            Save and continue to preview
          </button>
        </div>
      </div>
    </Card>
  );
}

// ---------------------------------------------------------------------------
// Candidate preview
// ---------------------------------------------------------------------------

function CandidatePreview({
  form,
  skills,
  orgName,
  questions,
}: {
  form: typeof EMPTY;
  skills: string[];
  orgName: string;
  questions: ScreeningQuestionDraft[];
}) {
  const pay = form.salaryIsPublic
    ? formatSalary(
        form.salaryMin === '' ? null : Number(form.salaryMin),
        form.salaryMax === '' ? null : Number(form.salaryMax),
        form.salaryCurrency,
        form.salaryPeriod,
      )
    : null;

  return (
    <div className="stack">
      <div className="banner banner-info">
        <span className="banner-grow">
          This is what a candidate sees. Anything you marked as internal, including the pay range
          when it is hidden and the hiring manager, is left out.
        </span>
      </div>

      <Card>
        <h2 className="font-display text-xl font-bold">{form.title || 'Untitled vacancy'}</h2>
        <p className="mt-1 text-sm font-semibold text-brand">{orgName}</p>
        <p className="listing-meta mt-2">
          <span>{EMPLOYMENT_TYPE_LABEL[form.employmentType]}</span>
          <span>{WORK_ARRANGEMENT_LABEL[form.workArrangement]}</span>
          <span>{[form.locationArea, form.locationCity, form.locationState, form.locationCountry].filter(Boolean).join(', ') || formatPlace(null, null)}</span>
          <span>{EXPERIENCE_LEVEL_LABEL[form.experienceLevel]}</span>
          {pay && <span className="font-semibold text-ink">{pay}</span>}
        </p>

        {form.additionalLocationsText.trim() && (
          <div className="mt-3 text-sm text-muted">
            <strong>Other locations:</strong> {form.additionalLocationsText.split(/\r?\n/).map((v) => v.trim()).filter(Boolean).join(' · ')}
          </div>
        )}

        {skills.length > 0 && (
          <div className="row mt-4">
            {skills.map((s) => (
              <Chip key={s} tone="info">
                {s}
              </Chip>
            ))}
          </div>
        )}

        <div className="stack mt-6 text-sm">
          <Section title="About the role" body={form.description} />
          <Section title="Responsibilities" body={form.responsibilities} />
          <Section title="Requirements" body={form.requirements} />
          <Section title="Benefits" body={form.benefits} />
        </div>

        {questions.length > 0 && (
          <div className="mt-6 rounded-xl border border-line bg-mist p-4">
            <p className="text-sm font-semibold">You will be asked {questions.length} question(s)</p>
            <ol className="stack-sm mt-2 text-sm">
              {questions.map((q, i) => (
                <li key={i} className="row items-start gap-2">
                  <span className="muted-sm">{i + 1}.</span>
                  <span>
                    {q.prompt || <span className="text-muted">(empty question)</span>}
                    {q.isRequired && <span className="text-brand"> *</span>}
                  </span>
                </li>
              ))}
            </ol>
          </div>
        )}

        <div className="row mt-6">
          <button className="btn-primary" disabled>
            Apply (preview only)
          </button>
        </div>
      </Card>
    </div>
  );
}

function Section({ title, body }: { title: string; body: string }) {
  if (!body.trim()) return null;
  return (
    <section>
      <h3 className="font-display text-base font-bold">{title}</h3>
      <div className="mt-1 text-muted"><SafeMarkdown text={body} /></div>
    </section>
  );
}
