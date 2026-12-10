/**
 * THE SHARED INTEGRATION CONTRACT
 *
 * Every type here mirrors a database type or an RPC return shape from
 * supabase/migrations. Both the Company Side and the Candidate Side import from
 * this one file, so the two halves of HIRIZA cannot drift apart: if a database
 * enum changes, the migration and this file change together and TypeScript
 * points at every call site that needs attention.
 *
 * Nothing in here is a source of truth for permissions. The server decides.
 * These types describe what the server returns so the UI can render it.
 */

// ---------------------------------------------------------------------------
// Platform identity (migrations 0001, 0008)
// ---------------------------------------------------------------------------

/** public.app_role — one platform role per account. */
export type AppRole = 'student' | 'interviewer' | 'company' | 'startup' | 'admin';

/** public.account_status — set by trusted server code only. */
export type AccountStatus = 'active' | 'pending' | 'suspended' | 'deactivated';

/** public.account_kind — chosen at registration. Recorded for reporting; confers no privilege. */
export type AccountKind = 'personal' | 'work';

// ---------------------------------------------------------------------------
// Organizations (migration 0008)
// ---------------------------------------------------------------------------

/** public.org_role — membership of one organization, most to least privileged. */
export type OrgRole =
  | 'owner'
  | 'company_admin'
  | 'recruiter'
  | 'hiring_manager'
  | 'interviewer'
  | 'analyst';

export type OrgVerificationStatus = 'unverified' | 'pending' | 'verified' | 'rejected';

export type OrgMemberStatus = 'invited' | 'active' | 'suspended' | 'removed';

export type OrgDocumentKind =
  | 'registration_certificate'
  | 'tax_document'
  | 'domain_proof'
  | 'other';

export const ORG_ROLE_LABEL: Record<OrgRole, string> = {
  owner: 'Owner',
  company_admin: 'Company admin',
  recruiter: 'Recruiter',
  hiring_manager: 'Hiring manager',
  interviewer: 'Interviewer',
  analyst: 'Analyst',
};

/** One line explaining each role, shown on the team page so the choice is informed. */
export const ORG_ROLE_DESCRIPTION: Record<OrgRole, string> = {
  owner: 'Full control, including billing, team and deleting the organization.',
  company_admin: 'Everything except deleting the organization or transferring ownership.',
  recruiter: 'Writes and publishes vacancies, reviews applicants, searches candidates.',
  hiring_manager: 'Reviews applicants and runs interviews. Cannot write vacancies or manage the team.',
  interviewer: 'Sees only the interviews assigned to them, and writes their own evaluation.',
  analyst: 'Reads reports and hiring numbers. Sees no candidate details at all.',
};

/** The order roles are listed in, matching the order the database sorts them. */
export const ORG_ROLE_ORDER: readonly OrgRole[] = [
  'owner',
  'company_admin',
  'recruiter',
  'hiring_manager',
  'interviewer',
  'analyst',
] as const;

/** Roles that can be invited. Ownership is transferred, never invited. */
export const INVITABLE_ORG_ROLES: readonly OrgRole[] = ORG_ROLE_ORDER.filter(
  (r) => r !== 'owner',
);

export interface MyOrganization {
  org_id: string;
  slug: string;
  name: string;
  logo_path: string | null;
  verification_status: OrgVerificationStatus;
  my_role: OrgRole;
  member_count: number;
}

export interface Organization {
  id: string;
  slug: string;
  name: string;
  legal_name: string | null;
  tagline: string | null;
  description: string | null;
  industry: string | null;
  company_size: CompanySize | null;
  founded_year: number | null;
  website_url: string | null;
  linkedin_url: string | null;
  careers_url: string | null;
  contact_email: string | null;
  contact_phone: string | null;
  logo_path: string | null;
  registration_number: string | null;
  tax_id: string | null;
  business_id_type: BusinessIdType | null;
  registered_address_line1: string | null;
  registered_address_line2: string | null;
  registered_city: string | null;
  registered_state: string | null;
  registered_postal_code: string | null;
  registered_country: string | null;
  verification_status: OrgVerificationStatus;
  verification_note: string | null;
  verification_submitted_at: string | null;
  verified_at: string | null;
  created_at: string;
  updated_at: string;
}

/** organizations.business_id_type (migration 0013). */
export type BusinessIdType =
  | 'cin' | 'llpin' | 'gstin' | 'udyam' | 'pan' | 'ein' | 'company_number' | 'vat' | 'other';

export const BUSINESS_ID_TYPE_LABEL: Record<BusinessIdType, string> = {
  cin: 'CIN (Corporate Identification Number)',
  llpin: 'LLPIN',
  gstin: 'GSTIN',
  udyam: 'Udyam registration',
  pan: 'PAN',
  ein: 'EIN (US)',
  company_number: 'Company number (UK and others)',
  vat: 'VAT number',
  other: 'Shop Act / other registration',
};

export type CompanySize =
  | '1-10'
  | '11-50'
  | '51-200'
  | '201-500'
  | '501-1000'
  | '1001-5000'
  | '5000+';

export const COMPANY_SIZES: readonly CompanySize[] = [
  '1-10',
  '11-50',
  '51-200',
  '201-500',
  '501-1000',
  '1001-5000',
  '5000+',
] as const;

export interface OrganizationLocation {
  id: string;
  org_id: string;
  label: string | null;
  city: string;
  region: string | null;
  country: string;
  is_headquarters: boolean;
}

export interface OrganizationDocument {
  id: string;
  org_id: string;
  kind: OrgDocumentKind;
  file_path: string;
  original_name: string | null;
  created_at: string;
}

export interface OrgMember {
  member_id: string;
  user_id: string;
  full_name: string | null;
  email: string | null;
  role: OrgRole;
  status: OrgMemberStatus;
  job_title: string | null;
  created_at: string;
}

export interface OrgInvitationForMe {
  invitation_id: string;
  org_id: string | null;
  org_name: string;
  org_logo_path: string | null;
  role: OrgRole;
  job_title: string | null;
  token: string;
  invited_by_name: string | null;
  expires_at: string;
  created_at: string;
}

/** my_company_onboarding() — the only company-side read a pending work account can make. */
export type OnboardingState =
  | 'no_organization'
  | 'needs_verification'
  | 'awaiting_review'
  | 'rejected'
  | 'verified';

export interface CompanyOnboarding {
  state: OnboardingState;
  org_id?: string;
  org_name?: string;
  my_role?: OrgRole;
  verification_status?: OrgVerificationStatus;
  verification_note?: string | null;
  submitted_at?: string | null;
  document_count?: number;
  has_registration_number?: boolean;
  has_website?: boolean;
  pending_invitations: number;
  account_status: AccountStatus;
}

/** company_session() (migration 0012). */
export interface CompanySession {
  signed_in: boolean;
  app_role?: AppRole;
  account_status?: AccountStatus;
  email_confirmed?: boolean;
  active_memberships?: number;
  suspended_memberships?: number;
  designation?: string | null;
  signup_org_name?: string | null;
}

// ---------------------------------------------------------------------------
// Jobs (migration 0009)
// ---------------------------------------------------------------------------

/** public.job_status. pending_review, rejected and expired were added in migration 0016. */
export type JobStatus = 'draft' | 'pending_review' | 'rejected' | 'published' | 'paused' | 'closed' | 'expired';

export type EmploymentType =
  | 'full_time'
  | 'part_time'
  | 'internship'
  | 'contract'
  | 'temporary'
  | 'apprenticeship';

export type WorkArrangement = 'on_site' | 'hybrid' | 'remote';

export type ExperienceLevel = 'intern' | 'entry' | 'mid' | 'senior' | 'lead';

export type ScreeningAnswerKind =
  | 'short_text'
  | 'long_text'
  | 'yes_no'
  | 'single_choice'
  | 'number';

/** jobs.category (migration 0015). */
export const JOB_CATEGORY_LABEL = {
  engineering: 'Engineering', product: 'Product', design: 'Design', data: 'Data and analytics',
  marketing: 'Marketing', sales: 'Sales', operations: 'Operations', finance: 'Finance',
  human_resources: 'Human resources', customer_support: 'Customer support', legal: 'Legal',
  healthcare: 'Healthcare', education: 'Education', manufacturing: 'Manufacturing',
  logistics: 'Logistics', hospitality: 'Hospitality', research: 'Research', other: 'Other',
} as const;
export type JobCategory = keyof typeof JOB_CATEGORY_LABEL;

export const EDUCATION_LEVEL_LABEL = {
  none: 'No formal requirement', secondary: 'Secondary (10th)', higher_secondary: 'Higher secondary (12th)',
  diploma: 'Diploma', bachelors: "Bachelor's degree", masters: "Master's degree", doctorate: 'Doctorate',
} as const;
export type EducationLevel = keyof typeof EDUCATION_LEVEL_LABEL;

export const SHIFT_TYPE_LABEL = {
  day: 'Day shift', night: 'Night shift', rotational: 'Rotational shifts', flexible: 'Flexible hours',
} as const;
export type ShiftType = keyof typeof SHIFT_TYPE_LABEL;

export const EMPLOYMENT_TYPE_LABEL: Record<EmploymentType, string> = {
  full_time: 'Full time',
  part_time: 'Part time',
  internship: 'Internship',
  contract: 'Contract',
  temporary: 'Temporary',
  apprenticeship: 'Apprenticeship',
};

export const WORK_ARRANGEMENT_LABEL: Record<WorkArrangement, string> = {
  on_site: 'On site',
  hybrid: 'Hybrid',
  remote: 'Remote',
};

export const EXPERIENCE_LEVEL_LABEL: Record<ExperienceLevel, string> = {
  intern: 'Internship',
  entry: 'Entry level',
  mid: 'Mid level',
  senior: 'Senior',
  lead: 'Lead',
};

export const JOB_STATUS_LABEL: Record<JobStatus, string> = {
  draft: 'Draft',
  pending_review: 'Waiting for review',
  rejected: 'Needs changes',
  published: 'Live',
  paused: 'Paused',
  closed: 'Closed',
  expired: 'Expired',
};

export const SCREENING_KIND_LABEL: Record<ScreeningAnswerKind, string> = {
  short_text: 'Short answer',
  long_text: 'Long answer',
  yes_no: 'Yes or no',
  single_choice: 'Multiple choice',
  number: 'Number',
};

/** company_list_jobs() */
export interface CompanyJobRow {
  job_id: string;
  title: string;
  status: JobStatus;
  employment_type: EmploymentType;
  work_arrangement: WorkArrangement;
  experience_level: ExperienceLevel;
  location_city: string | null;
  location_country: string | null;
  track_name: string | null;
  openings: number;
  published_at: string | null;
  application_deadline: string | null;
  created_at: string;
  hiring_manager_name: string | null;
  view_count: number;
  application_count: number;
  shortlisted_count: number;
  interview_count: number;
  hired_count: number;
  new_count: number;
  category: string | null;
  submitted_for_review_at: string | null;
  /** The moderator's feedback, shown to the company only. */
  review_note: string | null;
  approved_at: string | null;
  expires_at: string | null;
  days_left: number | null;
  renewal_count: number;
  risk_flag_count: number;
  can_renew: boolean;
  changed_since_approval: boolean;
}

/** search_jobs() — the Candidate Side's discovery feed. */
export interface JobSearchRow {
  job_id: string;
  title: string;
  org_id: string | null;
  org_name: string;
  org_logo_path: string | null;
  org_industry: string | null;
  track_name: string | null;
  employment_type: EmploymentType;
  work_arrangement: WorkArrangement;
  experience_level: ExperienceLevel;
  location_city: string | null;
  location_country: string | null;
  salary_min: number | null;
  salary_max: number | null;
  salary_currency: string | null;
  salary_period: SalaryPeriod | null;
  skills: string[];
  published_at: string | null;
  application_deadline: string | null;
  applicant_count: number;
  total_count: number;
}

export type SalaryPeriod = 'hour' | 'month' | 'year';

export interface ScreeningQuestion {
  id: string;
  position: number;
  prompt: string;
  kind: ScreeningAnswerKind;
  options: string[];
  is_required: boolean;
  /** Returned to the owning team only (get_job, 0022). */
  knockout_expected?: boolean | null;
}

/**
 * A screening question while it is being edited. This one is camelCase because
 * it is UI state, not a row: the editor converts it to the snake_case shape
 * company_set_screening_questions() expects at the moment it sends it.
 */
export interface ScreeningQuestionDraft {
  prompt: string;
  kind: ScreeningAnswerKind;
  options: string[];
  isRequired: boolean;
  knockoutExpected?: boolean | null;
}

/** get_job() */
export interface JobDetail {
  job: {
    id: string;
    title: string;
    description: string;
    responsibilities: string | null;
    requirements: string | null;
    benefits: string | null;
    employment_type: EmploymentType;
    work_arrangement: WorkArrangement;
    experience_level: ExperienceLevel;
    location_city: string | null;
    location_state?: string | null;
    location_area?: string | null;
    additional_locations?: { city: string; state: string | null; area: string | null; country: string }[];
    location_country: string | null;
    min_experience_years: number | null;
    max_experience_years?: number | null;
    hiring_rounds?: number | null;
    working_days?: string | null;
    joining_urgency?: string | null;
    salary_min: number | null;
    salary_max: number | null;
    salary_currency: string | null;
    salary_period: SalaryPeriod | null;
    skills: string[];
    openings: number;
    status: JobStatus;
    published_at: string | null;
    application_deadline: string | null;
    career_track: string | null;
    category?: string | null;
    education_level?: string | null;
    education_details?: string | null;
    working_hours?: string | null;
    shift_type?: string | null;
    travel_required?: boolean | null;
    working_conditions?: string | null;
    expires_at?: string | null;
  };
  organization: {
    id: string;
    name: string;
    slug: string;
    tagline: string | null;
    description: string | null;
    industry: string | null;
    company_size: CompanySize | null;
    website_url: string | null;
    logo_path: string | null;
    verification_status: OrgVerificationStatus;
    locations: { city: string; region: string | null; country: string }[];
  };
  screening_questions: ScreeningQuestion[];
  my_application: { id: string; status: ApplicationStatus; applied_at: string } | null;
  is_team_member: boolean;
  /** Team-only fields; null for everyone else (get_job, 0022). */
  team?: {
    hiring_manager_id: string | null;
    risk_flags: string[] | null;
    review_note: string | null;
    submitted_for_review_at: string | null;
    approved_at: string | null;
    renewal_count: number;
    auto_reject_ineligible?: boolean;
  } | null;
}

/** What the job editor sends to company_upsert_job(). */
export interface JobDraft {
  title: string;
  description: string;
  responsibilities?: string | null;
  requirements?: string | null;
  benefits?: string | null;
  career_track_id?: string | null;
  employment_type: EmploymentType;
  work_arrangement: WorkArrangement;
  experience_level: ExperienceLevel;
  location_city?: string | null;
  location_state?: string | null;
  location_area?: string | null;
  additional_locations?: { city: string; state: string | null; area: string | null; country: string }[];
  location_country?: string | null;
  min_experience_years?: number | null;
  max_experience_years?: number | null;
  hiring_rounds?: number | null;
  working_days?: string | null;
  joining_urgency?: string | null;
  salary_min?: number | null;
  salary_max?: number | null;
  salary_currency?: string | null;
  salary_period?: SalaryPeriod | null;
  salary_is_public: boolean;
  openings: number;
  skills: string[];
  application_deadline?: string | null;
  hiring_manager_id?: string | null;
}

// ---------------------------------------------------------------------------
// Applications (migration 0009) — the shared pipeline
// ---------------------------------------------------------------------------

/**
 * public.application_status. ONE enum for both sides. The Company Side moves an
 * application through it; the Candidate Side reads the same value.
 */
export type ApplicationStatus =
  | 'submitted'
  | 'in_review'
  | 'shortlisted'
  | 'interview'
  | 'offer'
  | 'hired'
  | 'rejected'
  | 'withdrawn';

/** The stages shown as a pipeline, in order. Excludes the three terminal outcomes. */
export const PIPELINE_STAGES: readonly ApplicationStatus[] = [
  'submitted',
  'in_review',
  'shortlisted',
  'interview',
  'offer',
  'hired',
] as const;

export const APPLICATION_STATUS_LABEL: Record<ApplicationStatus, string> = {
  submitted: 'New',
  in_review: 'In review',
  shortlisted: 'Shortlisted',
  interview: 'Interview',
  offer: 'Offer',
  hired: 'Hired',
  rejected: 'Not selected',
  withdrawn: 'Withdrawn',
};

/** What the CANDIDATE is shown. Deliberately gentler than the internal label. */
export const CANDIDATE_STATUS_LABEL: Record<ApplicationStatus, string> = {
  submitted: 'Application sent',
  in_review: 'Under review',
  shortlisted: 'Shortlisted',
  interview: 'Interview stage',
  offer: 'Offer received',
  hired: 'Hired',
  rejected: 'Not selected',
  withdrawn: 'Withdrawn by you',
};

export const APPLICATION_STATUS_TONE: Record<
  ApplicationStatus,
  'neutral' | 'info' | 'good' | 'warn' | 'bad'
> = {
  submitted: 'info',
  in_review: 'info',
  shortlisted: 'good',
  interview: 'good',
  offer: 'good',
  hired: 'good',
  rejected: 'neutral', // a decision, not an error: red is for real errors only
  withdrawn: 'neutral',
};

/**
 * Mirrors public.application_transition_allowed(). Used ONLY to decide which
 * buttons to show. The database enforces the same table on every write, so a
 * stale or tampered client cannot produce an impossible pipeline.
 */
export function applicationTransitionAllowed(
  from: ApplicationStatus,
  to: ApplicationStatus,
  side: 'company' | 'candidate',
): boolean {
  if (side === 'candidate') {
    return (
      to === 'withdrawn' &&
      (['submitted', 'in_review', 'shortlisted', 'interview', 'offer'] as ApplicationStatus[]).includes(from)
    );
  }
  if (side !== 'company') return false;
  if (from === 'hired' || from === 'withdrawn') return false;
  if (from === 'rejected') return to === 'in_review' || to === 'shortlisted';
  if (to === 'rejected') return true;
  switch (from) {
    case 'submitted':
      return to === 'in_review' || to === 'shortlisted';
    case 'in_review':
      return to === 'shortlisted' || to === 'interview';
    case 'shortlisted':
      return to === 'in_review' || to === 'interview' || to === 'offer';
    case 'interview':
      return to === 'shortlisted' || to === 'offer';
    case 'offer':
      return to === 'interview' || to === 'hired';
    default:
      return false;
  }
}

/** company_list_applications() */
export interface ApplicantRow {
  application_id: string;
  job_id: string;
  job_title: string;
  candidate_id: string;
  candidate_name: string | null;
  candidate_email: string | null;
  candidate_location: string | null;
  college: string | null;
  degree: string | null;
  graduation_year: number | null;
  track_name: string | null;
  skills: string[];
  status: ApplicationStatus;
  internal_rating: number | null;
  applied_at: string;
  status_changed_at: string;
  has_resume: boolean;
  best_ai_score: number | null;
  interview_count: number;
  total_count: number;
}

export interface ApplicationHistoryEntry {
  from_status: ApplicationStatus | null;
  to_status: ApplicationStatus;
  actor_side: 'company' | 'candidate' | 'system';
  note: string | null;
  created_at: string;
  actor_name: string | null;
}

export interface ApplicationNote {
  id: string;
  body: string;
  created_at: string;
  author_name: string | null;
}

export interface ScreeningAnswerView {
  prompt: string;
  kind: ScreeningAnswerKind;
  answer_text: string | null;
  answer_bool: boolean | null;
  answer_number: number | null;
}

export interface AssessmentResultView {
  kind: 'oa' | 'ai_interview';
  track: string | null;
  score: number | null;
  dimension_scores: Record<string, number> | null;
  is_demo?: boolean;
  created_at: string;
}

export interface CandidateProjectView {
  title: string;
  description: string | null;
  url: string | null;
}

export interface CandidateExperienceView {
  organization: string;
  role_title: string;
  start_date: string | null;
  end_date: string | null;
  description: string | null;
}

/** company_get_application() */
export interface ApplicationDetail {
  application: {
    id: string;
    status: ApplicationStatus;
    applied_at: string;
    status_changed_at: string;
    cover_note: string | null;
    internal_rating: number | null;
    rejection_reason: string | null;
    candidate_message: string | null;
    source: 'direct' | 'invited' | 'sourced';
    has_resume: boolean;
  };
  job: { id: string; title: string; status: JobStatus };
  candidate: {
    id: string;
    full_name: string | null;
    /** Null until the application reaches the shortlist at a verified organization (0018). */
    email: string | null;
    phone: string | null;
    contact_released?: boolean;
    college: string | null;
    degree: string | null;
    branch: string | null;
    graduation_year: number | null;
    location: string | null;
    bio: string | null;
    github_url: string | null;
    linkedin_url: string | null;
    portfolio_url: string | null;
    career_track: string | null;
    skills: string[];
    projects: CandidateProjectView[];
    experiences: CandidateExperienceView[];
  };
  assessments: AssessmentResultView[];
  screening_answers: ScreeningAnswerView[];
  history: ApplicationHistoryEntry[];
  notes: ApplicationNote[];
  eligibility?: ApplicationEligibility | null;
  interviews?: ApplicationInterviewSummary[];
}

/** application_eligibility() — advisory only; it never blocks an application. */
export type EligibilityStatus = 'met' | 'partial' | 'not_met' | 'unknown' | 'not_required';
export interface ApplicationEligibility {
  overall: 'meets_all' | 'review' | 'gaps';
  met: number;
  considered: number;
  checks: { key: string; label: string; status: EligibilityStatus; detail: string }[];
}

export type InterviewResponse = 'pending' | 'accepted' | 'declined' | 'reschedule_requested';
export const INTERVIEW_RESPONSE_LABEL: Record<InterviewResponse, string> = {
  pending: 'Awaiting reply',
  accepted: 'Accepted',
  declined: 'Declined',
  reschedule_requested: 'Asked for another time',
};
export interface ApplicationInterviewSummary {
  id: string;
  round_name: string;
  status: InterviewStatus;
  scheduled_at: string;
  candidate_response: InterviewResponse;
  candidate_response_note: string | null;
  candidate_responded_at: string | null;
  candidate_suggested_slots?: string[];
}

/** my_applications() — the Candidate Side's view of the very same rows. */
export interface MyApplicationRow {
  application_id: string;
  job_id: string;
  job_title: string;
  org_name: string;
  org_logo_path: string | null;
  location_city: string | null;
  location_country: string | null;
  employment_type: EmploymentType;
  work_arrangement: WorkArrangement;
  status: ApplicationStatus;
  applied_at: string;
  status_changed_at: string;
  candidate_message: string | null;
  interview_count: number;
  next_interview_at: string | null;
}

/** One answer as the apply form sends it to apply_to_job(). */
export interface ScreeningAnswerInput {
  question_id: string;
  answer_text?: string | null;
  answer_bool?: boolean | null;
  answer_number?: number | null;
}

// ---------------------------------------------------------------------------
// Interviews (migration 0010)
// ---------------------------------------------------------------------------

export type InterviewStatus =
  | 'scheduled'
  | 'rescheduled'
  | 'completed'
  | 'cancelled'
  | 'no_show';

export type InterviewMode = 'video' | 'phone' | 'on_site';

export type InterviewRecommendation =
  | 'strong_yes'
  | 'yes'
  | 'neutral'
  | 'no'
  | 'strong_no';

export const INTERVIEW_MODE_LABEL: Record<InterviewMode, string> = {
  video: 'Video call',
  phone: 'Phone call',
  on_site: 'On site',
};

export const INTERVIEW_STATUS_LABEL: Record<InterviewStatus, string> = {
  scheduled: 'Scheduled',
  rescheduled: 'Rescheduled',
  completed: 'Completed',
  cancelled: 'Cancelled',
  no_show: 'No show',
};

export const RECOMMENDATION_LABEL: Record<InterviewRecommendation, string> = {
  strong_yes: 'Strong yes',
  yes: 'Yes',
  neutral: 'Neutral',
  no: 'No',
  strong_no: 'Strong no',
};

export interface InterviewAssignee {
  user_id: string;
  is_lead: boolean;
  name: string | null;
  submitted: boolean;
}

/** company_list_interviews() */
export interface CompanyInterviewRow {
  interview_id: string;
  application_id: string;
  job_id: string;
  job_title: string;
  candidate_id: string;
  candidate_name: string | null;
  round_name: string;
  round_number: number;
  mode: InterviewMode;
  status: InterviewStatus;
  scheduled_at: string;
  duration_minutes: number;
  meeting_url: string | null;
  location: string | null;
  interviewers: InterviewAssignee[];
  my_evaluation_submitted: boolean;
  evaluation_count: number;
  average_score: number | null;
  candidate_response?: InterviewResponse;
  candidate_response_note?: string | null;
  candidate_responded_at?: string | null;
  candidate_suggested_slots?: string[];
}

/** company_get_evaluations() */
export interface InterviewEvaluation {
  evaluation_id: string;
  evaluator_id: string;
  evaluator_name: string | null;
  overall_score: number | null;
  recommendation: InterviewRecommendation | null;
  dimension_scores: Record<string, number>;
  strengths: string | null;
  concerns: string | null;
  notes: string | null;
  submitted_at: string | null;
  is_mine: boolean;
}

/** my_interviews() — what the candidate is shown. No internal note, no evaluation. */
export interface MyInterviewRow {
  interview_id: string;
  job_title: string;
  org_name: string;
  round_name: string;
  mode: InterviewMode;
  status: InterviewStatus;
  scheduled_at: string;
  duration_minutes: number;
  timezone: string | null;
  meeting_url: string | null;
  location: string | null;
  instructions: string | null;
  cancel_reason: string | null;
  candidate_response?: InterviewResponse;
  candidate_response_note?: string | null;
  candidate_responded_at?: string | null;
  can_respond?: boolean;
  /** Up to three times the candidate offered when asking for another slot (0025). */
  candidate_suggested_slots?: string[];
}

// ---------------------------------------------------------------------------
// Candidate discovery and talent pool (migrations 0010, 0011)
// ---------------------------------------------------------------------------

/** company_search_candidates() — thin on purpose. No email, no phone, no resume. */
export interface CandidateSearchRow {
  candidate_id: string;
  full_name: string | null;
  headline: string | null;
  location: string | null;
  college: string | null;
  degree: string | null;
  branch: string | null;
  graduation_year: number | null;
  track_name: string | null;
  skills: string[];
  best_ai_score: number | null;
  project_count: number;
  experience_count: number;
  has_resume: boolean;
  already_applied: boolean;
  in_talent_pool: boolean;
  total_count: number;
}

/** company_get_candidate() — contact details appear only when they applied. */
export interface CandidateProfile {
  candidate_id: string;
  full_name: string | null;
  email: string | null;
  phone: string | null;
  /** False when the company's only grounds are discovery, not an application. */
  contact_released: boolean;
  college: string | null;
  degree: string | null;
  branch: string | null;
  graduation_year: number | null;
  location: string | null;
  bio: string | null;
  github_url: string | null;
  linkedin_url: string | null;
  portfolio_url: string | null;
  career_track: string | null;
  has_resume: boolean;
  skills: string[];
  projects: CandidateProjectView[];
  experiences: CandidateExperienceView[];
  assessments: AssessmentResultView[];
  applications: {
    application_id: string;
    job_title: string;
    status: ApplicationStatus;
    applied_at: string;
  }[];
}

export interface TalentPool {
  pool_id: string;
  name: string;
  description: string | null;
  colour: string | null;
  member_count: number;
  created_at: string;
}

export interface TalentPoolCandidate {
  candidate_id: string;
  full_name: string | null;
  location: string | null;
  college: string | null;
  track_name: string | null;
  skills: string[];
  best_ai_score: number | null;
  note: string | null;
  added_at: string;
  added_by_name: string | null;
  /** False when the candidate has since withdrawn consent. The UI flags this. */
  still_discoverable: boolean;
  already_applied: boolean;
}

/** my_discovery_status() — the candidate's own transparency record. */
export interface MyDiscoveryStatus {
  discoverable: boolean;
  consent_granted: boolean;
  has_track: boolean;
  has_real_result: boolean;
  has_resume: boolean;
  minimum_score: number;
  resume_opened_count: number;
  recent_resume_views: {
    org_name: string | null;
    reason: 'application' | 'talent_pool' | 'discovery';
    created_at: string;
  }[];
}

// ---------------------------------------------------------------------------
// Messaging and notifications (migration 0010)
// ---------------------------------------------------------------------------

export interface ConversationRow {
  conversation_id: string;
  org_id: string | null;
  org_name: string;
  candidate_id: string;
  candidate_name: string | null;
  application_id: string | null;
  job_title: string | null;
  subject: string | null;
  last_message_at: string;
  last_message: string | null;
  unread_count: number;
}

export interface MessageRow {
  id: string;
  conversation_id: string;
  sender_id: string;
  sender_side: 'company' | 'candidate';
  body: string;
  read_at: string | null;
  created_at: string;
}

export type NotificationKind =
  | 'application_received'
  | 'application_status_changed'
  | 'interview_scheduled'
  | 'interview_rescheduled'
  | 'interview_cancelled'
  | 'message_received'
  | 'organization_verified'
  | 'organization_rejected'
  | 'team_invitation'
  | 'evaluation_submitted';

export interface NotificationRow {
  notification_id: number;
  kind: NotificationKind;
  title: string;
  body: string | null;
  link: string | null;
  org_name: string | null;
  read_at: string | null;
  created_at: string;
}

// ---------------------------------------------------------------------------
// Analytics (migration 0011)
// ---------------------------------------------------------------------------

/**
 * company_dashboard() (migration 0015). Sections a role may not see are ABSENT,
 * not zero: an analyst gets figures but no names, an interviewer gets only their
 * own interviews. Every optional section must be checked before use.
 */
export interface CompanyDashboard {
  organization: {
    id: string;
    name: string;
    logo_path: string | null;
    verification_status: OrgVerificationStatus;
    verification_note: string | null;
    industry: string | null;
    slug: string;
  };
  my_role: OrgRole;
  can_see_candidates: boolean;
  can_see_figures: boolean;
  /** Count per job status, plus `total`. Every status is present, zero when unused. */
  jobs: Record<JobStatus, number> & { total: number };
  interviews: { upcoming: number; today: number };
  applications?: {
    total: number;
    new: number;
    in_review: number;
    shortlisted: number;
    interview: number;
    offer: number;
    hired: number;
    rejected: number;
    withdrawn: number;
    last_7_days: number;
    last_30_days: number;
  };
  /** Distinct people, not applications. */
  candidates?: {
    interested: number;
    shortlisted: number;
    interview_takers: number;
    interviewed: number;
    saved: number;
  };
  views?: { total: number; last_30_days: number };
  team?: { members: number; pending_invitations: number };
  talent_pool?: { pools: number; candidates: number };
  unread_messages: number;
  upcoming_interviews: {
    interview_id: string;
    scheduled_at: string;
    round_name: string;
    mode: InterviewMode;
    job_title: string;
    candidate_name: string | null;
  }[];
  recent_applications: {
    application_id: string;
    candidate_name: string | null;
    job_title: string;
    status: ApplicationStatus;
    applied_at: string;
  }[];
  recent_activity: {
    action: string;
    entity_type: string | null;
    created_at: string;
    actor_name: string | null;
  }[];
}

export interface FunnelStage {
  key: string;
  label: string;
  count: number;
}

export interface CompanyFunnel {
  window_days: number;
  stages: FunnelStage[];
  rates: {
    view_to_application: number | null;
    application_to_shortlist: number | null;
    shortlist_to_interview: number | null;
    interview_to_offer: number | null;
    offer_to_hire: number | null;
    application_to_hire: number | null;
  };
  median_days_to_hire: number | null;
}

export interface TimeseriesPoint {
  day: string;
  applications: number;
  views: number;
  hires: number;
}

export interface JobPerformanceRow {
  job_id: string;
  title: string;
  status: JobStatus;
  published_at: string | null;
  views: number;
  applications: number;
  shortlisted: number;
  interviewed: number;
  hired: number;
  conversion_rate: number | null;
  avg_days_to_shortlist: number | null;
}

export interface AuditLogRow {
  log_id: number;
  action: string;
  entity_type: string | null;
  entity_id: string | null;
  actor_name: string | null;
  actor_email: string | null;
  details: Record<string, unknown>;
  created_at: string;
}

// ---------------------------------------------------------------------------
// Administrator views of the Company Side (migrations 0008, 0011)
// ---------------------------------------------------------------------------

export interface AdminOrganizationRow {
  org_id: string;
  name: string;
  slug: string;
  website_url: string | null;
  industry: string | null;
  registration_number: string | null;
  tax_id: string | null;
  verification_status: OrgVerificationStatus;
  verification_note: string | null;
  submitted_at: string | null;
  created_at: string;
  owner_email: string | null;
  owner_name: string | null;
  member_count: number;
  document_count: number;
  job_count: number;
}

export interface AdminCompanyOverview {
  organizations: {
    total: number;
    verified: number;
    pending: number;
    rejected: number;
    unverified: number;
  };
  jobs: { total: number; published: number };
  applications: { total: number; hired: number };
  interviews: number;
  discoverable_candidates: number;
}
