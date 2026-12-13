import type {
  ApplicantRow,
  ApplicationDetail,
  AuditLogRow,
  CompanyDashboard,
  CompanyJobRow,
  CompanyOnboarding,
  JobDetail,
  MyOrganization,
  NotificationRow,
  Organization,
  OrganizationDocument,
  OrganizationLocation,
  OrgMember,
  OrgRole,
} from '../../types/domain';

export interface PreviewInvitation {
  invitation_id: string;
  email: string;
  role: OrgRole;
  job_title: string | null;
  state: 'open' | 'expired' | 'accepted' | 'revoked';
  token: string | null;
  expires_at: string;
  created_at: string;
  last_sent_at: string;
  send_count: number;
  can_resend: boolean;
  invited_by_name: string | null;
}

export interface PreviewOrgSettings {
  org_id: string;
  timezone: string;
  default_salary_currency: string;
  default_salary_public: boolean;
  default_interview_minutes: number;
  show_company_size: boolean;
  show_office_locations: boolean;
  show_website: boolean;
  updated_at: string | null;
  can_edit: boolean;
}

/**
 * DEVELOPMENT SAMPLE DATA ONLY.
 * Matches the exact shapes documented in Backend_Response_Data.md and src/types/domain.ts.
 * Never imported or bundled in production builds (guarded behind import.meta.env.DEV).
 */

export const SAMPLE_ORG_ID = '00000000-0000-4000-8000-000000000101';
export const SAMPLE_ORG_PENDING_ID = '00000000-0000-4000-8000-000000000102';

export const SAMPLE_ORGANIZATIONS: MyOrganization[] = [
  {
    org_id: SAMPLE_ORG_ID,
    name: 'L. D. College of Engineering (Sample)',
    slug: 'ld-college-sample',
    logo_path: null,
    verification_status: 'verified',
    my_role: 'owner',
    member_count: 4,
  },
  {
    org_id: SAMPLE_ORG_PENDING_ID,
    name: 'Hiriza Demo Labs (Sample Pending)',
    slug: 'hiriza-demo-labs-sample',
    logo_path: null,
    verification_status: 'pending',
    my_role: 'company_admin',
    member_count: 2,
  },
];

export const SAMPLE_ONBOARDING: CompanyOnboarding = {
  state: 'verified',
  org_id: SAMPLE_ORG_ID,
  org_name: 'L. D. College of Engineering (Sample)',
  my_role: 'owner',
  verification_status: 'verified',
  verification_note: null,
  submitted_at: '2026-12-01T10:00:00Z',
  document_count: 1,
  has_registration_number: true,
  has_website: true,
  pending_invitations: 0,
  account_status: 'active',
};

export const SAMPLE_JOBS: CompanyJobRow[] = [
  {
    job_id: '00000000-0000-4000-8000-000000000201',
    title: 'Software Development Engineer (Frontend)',
    status: 'published',
    employment_type: 'full_time',
    work_arrangement: 'hybrid',
    experience_level: 'entry',
    location_city: 'Ahmedabad',
    location_country: 'India',
    track_name: 'Software Development Engineer',
    category: 'engineering',
    openings: 3,
    published_at: '2026-12-05T09:00:00Z',
    application_deadline: '2027-01-15',
    created_at: '2026-12-04T11:20:00Z',
    hiring_manager_name: 'Priyank Kanzariya (Sample)',
    view_count: 418,
    application_count: 4,
    shortlisted_count: 1,
    interview_count: 1,
    hired_count: 0,
    new_count: 1,
    submitted_for_review_at: '2026-12-04T12:00:00Z',
    review_note: null,
    approved_at: '2026-12-05T09:00:00Z',
    expires_at: '2027-01-19T09:00:00Z',
    days_left: 37,
    renewal_count: 0,
    risk_flag_count: 0,
    can_renew: false,
    changed_since_approval: false,
  },
  {
    job_id: '00000000-0000-4000-8000-000000000202',
    title: 'Data Science Intern',
    status: 'pending_review',
    employment_type: 'internship',
    work_arrangement: 'remote',
    experience_level: 'intern',
    location_city: null,
    location_country: 'India',
    track_name: 'Data Science',
    category: 'data',
    openings: 2,
    published_at: null,
    application_deadline: '2027-01-30',
    created_at: '2026-12-10T15:00:00Z',
    hiring_manager_name: 'Aarav Mehta (Sample)',
    view_count: 0,
    application_count: 0,
    shortlisted_count: 0,
    interview_count: 0,
    hired_count: 0,
    new_count: 0,
    submitted_for_review_at: '2026-12-10T15:30:00Z',
    review_note: null,
    approved_at: null,
    expires_at: null,
    days_left: null,
    renewal_count: 0,
    risk_flag_count: 0,
    can_renew: false,
    changed_since_approval: false,
  },
  {
    job_id: '00000000-0000-4000-8000-000000000203',
    title: 'VLSI Design Verification Engineer',
    status: 'draft',
    employment_type: 'full_time',
    work_arrangement: 'on_site',
    experience_level: 'mid',
    location_city: 'Bengaluru',
    location_country: 'India',
    track_name: 'VLSI Engineer',
    category: 'engineering',
    openings: 1,
    published_at: null,
    application_deadline: null,
    created_at: '2026-12-11T08:15:00Z',
    hiring_manager_name: null,
    view_count: 0,
    application_count: 0,
    shortlisted_count: 0,
    interview_count: 0,
    hired_count: 0,
    new_count: 0,
    submitted_for_review_at: null,
    review_note: null,
    approved_at: null,
    expires_at: null,
    days_left: null,
    renewal_count: 0,
    risk_flag_count: 0,
    can_renew: false,
    changed_since_approval: false,
  },
  {
    job_id: '00000000-0000-4000-8000-000000000204',
    title: 'Cybersecurity Analyst',
    status: 'paused',
    employment_type: 'full_time',
    work_arrangement: 'hybrid',
    experience_level: 'entry',
    location_city: 'Pune',
    location_country: 'India',
    track_name: 'Cybersecurity Engineer',
    category: 'engineering',
    openings: 2,
    published_at: '2026-11-20T10:00:00Z',
    application_deadline: '2026-12-30',
    created_at: '2026-11-18T10:00:00Z',
    hiring_manager_name: 'Diya Patel (Sample)',
    view_count: 265,
    application_count: 1,
    shortlisted_count: 0,
    interview_count: 0,
    hired_count: 1,
    new_count: 0,
    submitted_for_review_at: '2026-11-18T11:00:00Z',
    review_note: null,
    approved_at: '2026-11-20T10:00:00Z',
    expires_at: '2027-01-04T10:00:00Z',
    days_left: 22,
    renewal_count: 0,
    risk_flag_count: 0,
    can_renew: false,
    changed_since_approval: false,
  },
];

export const SAMPLE_APPLICANTS: ApplicantRow[] = [
  {
    application_id: '00000000-0000-4000-8000-000000000301',
    job_id: '00000000-0000-4000-8000-000000000201',
    job_title: 'Software Development Engineer (Frontend)',
    candidate_id: '00000000-0000-4000-8000-000000000401',
    candidate_name: 'Aarav Sharma (Sample)',
    candidate_email: 'aarav.sample@example.com',
    candidate_location: 'Ahmedabad, India',
    college: 'L. D. College of Engineering',
    degree: 'B.E.',
    graduation_year: 2026,
    track_name: 'Software Development Engineer',
    skills: ['React', 'TypeScript', 'CSS', 'REST APIs'],
    status: 'shortlisted',
    internal_rating: 4,
    applied_at: '2026-12-08T10:15:00Z',
    status_changed_at: '2026-12-10T11:00:00Z',
    has_resume: true,
    best_ai_score: 84,
    interview_count: 1,
    total_count: 5,
  },
  {
    application_id: '00000000-0000-4000-8000-000000000302',
    job_id: '00000000-0000-4000-8000-000000000201',
    job_title: 'Software Development Engineer (Frontend)',
    candidate_id: '00000000-0000-4000-8000-000000000402',
    candidate_name: 'Diya Patel (Sample)',
    candidate_email: null, // Privacy rule: hidden until shortlisted
    candidate_location: 'Surat, India',
    college: 'SVNIT Surat',
    degree: 'B.Tech',
    graduation_year: 2026,
    track_name: 'Software Development Engineer',
    skills: ['JavaScript', 'React', 'Node.js'],
    status: 'submitted',
    internal_rating: null,
    applied_at: '2026-12-12T09:30:00Z',
    status_changed_at: '2026-12-12T09:30:00Z',
    has_resume: true,
    best_ai_score: 76,
    interview_count: 0,
    total_count: 5,
  },
  {
    application_id: '00000000-0000-4000-8000-000000000303',
    job_id: '00000000-0000-4000-8000-000000000201',
    job_title: 'Software Development Engineer (Frontend)',
    candidate_id: '00000000-0000-4000-8000-000000000403',
    candidate_name: 'Kabir Mehta (Sample)',
    candidate_email: 'kabir.sample@example.com',
    candidate_location: 'Vadodara, India',
    college: 'MSU Baroda',
    degree: 'B.E.',
    graduation_year: 2025,
    track_name: 'Software Development Engineer',
    skills: ['TypeScript', 'Next.js', 'PostgreSQL'],
    status: 'interview',
    internal_rating: 5,
    applied_at: '2026-12-06T14:20:00Z',
    status_changed_at: '2026-12-11T16:00:00Z',
    has_resume: true,
    best_ai_score: 88,
    interview_count: 1,
    total_count: 5,
  },
  {
    application_id: '00000000-0000-4000-8000-000000000304',
    job_id: '00000000-0000-4000-8000-000000000201',
    job_title: 'Software Development Engineer (Frontend)',
    candidate_id: '00000000-0000-4000-8000-000000000404',
    candidate_name: 'Isha Rana (Sample)',
    candidate_email: null, // Privacy rule: hidden until shortlisted
    candidate_location: 'Ahmedabad, India',
    college: 'Nirma University',
    degree: 'B.Tech',
    graduation_year: 2026,
    track_name: 'Software Development Engineer',
    skills: ['HTML', 'CSS', 'React'],
    status: 'in_review',
    internal_rating: 3,
    applied_at: '2026-12-09T11:45:00Z',
    status_changed_at: '2026-12-10T10:00:00Z',
    has_resume: true,
    best_ai_score: 64,
    interview_count: 0,
    total_count: 5,
  },
  {
    application_id: '00000000-0000-4000-8000-000000000305',
    job_id: '00000000-0000-4000-8000-000000000204',
    job_title: 'Cybersecurity Analyst',
    candidate_id: '00000000-0000-4000-8000-000000000405',
    candidate_name: 'Rohan Desai (Sample)',
    candidate_email: 'rohan.sample@example.com',
    candidate_location: 'Pune, India',
    college: 'COEP Pune',
    degree: 'B.Tech',
    graduation_year: 2025,
    track_name: 'Cybersecurity Engineer',
    skills: ['Network Security', 'SIEM', 'Linux', 'Python'],
    status: 'hired',
    internal_rating: 5,
    applied_at: '2026-11-22T09:00:00Z',
    status_changed_at: '2026-12-05T17:00:00Z',
    has_resume: true,
    best_ai_score: 91,
    interview_count: 2,
    total_count: 5,
  },
];

export function buildSampleJobDetail(job: CompanyJobRow): JobDetail {
  return {
    job: {
      id: job.job_id,
      title: job.title,
      description: `**DEVELOPMENT SAMPLE DATA**\n\nWe are looking for a motivated ${job.title} to join our engineering team.`,
      responsibilities: '- Build and test production features\n- Collaborate with product and design',
      requirements: '- Strong fundamentals in computer science\n- Hands-on project experience',
      benefits: '- Mentorship and structured onboarding\n- Flexible hybrid schedule',
      employment_type: job.employment_type,
      work_arrangement: job.work_arrangement,
      experience_level: job.experience_level,
      location_city: job.location_city,
      location_country: job.location_country,
      salary_min: 600000,
      salary_max: 950000,
      salary_currency: 'INR',
      salary_period: 'year',
      skills: ['TypeScript', 'React', 'SQL'],
      openings: job.openings,
      status: job.status,
      published_at: job.published_at,
      application_deadline: job.application_deadline,
      career_track: job.track_name,
      category: (job.category as JobDetail['job']['category']) ?? 'engineering',
      education_level: 'bachelors',
      min_experience_years: 0,
      max_experience_years: 2,
      hiring_rounds: 3,
      working_days: 'mon_fri',
      joining_urgency: 'within_30_days',
      expires_at: job.expires_at,
    },
    organization: {
      id: SAMPLE_ORG_ID,
      name: 'L. D. College of Engineering (Sample)',
      slug: 'ld-college-sample',
      tagline: 'Engineering excellence & industry readiness',
      description: 'DEVELOPMENT SAMPLE DATA — Organization preview profile.',
      industry: 'Education & Technology',
      company_size: '201-500',
      website_url: 'https://ldce.ac.in',
      logo_path: null,
      verification_status: 'verified',
      locations: [{ city: 'Ahmedabad', region: 'Gujarat', country: 'India' }],
    },
    screening_questions: [
      {
        id: '00000000-0000-4000-8000-000000000501',
        position: 0,
        prompt: 'Are you available to join within 30 days?',
        kind: 'yes_no',
        options: [],
        is_required: true,
        knockout_expected: true,
      },
    ],
    my_application: null,
    is_team_member: true,
    team: {
      hiring_manager_id: '00000000-0000-4000-8000-000000000601',
      risk_flags: [],
      review_note: job.review_note,
      submitted_for_review_at: job.submitted_for_review_at,
      approved_at: job.approved_at,
      renewal_count: job.renewal_count,
      auto_reject_ineligible: false,
    },
  };
}

export function buildSampleApplicationDetail(row: ApplicantRow): ApplicationDetail {
  const contactReleased = ['shortlisted', 'interview', 'offer', 'hired'].includes(row.status);
  return {
    application: {
      id: row.application_id,
      status: row.status,
      applied_at: row.applied_at,
      status_changed_at: row.status_changed_at,
      cover_note: 'DEVELOPMENT SAMPLE DATA — Excited to contribute to your frontend engineering team.',
      internal_rating: row.internal_rating,
      rejection_reason: null,
      candidate_message: null,
      source: 'direct',
      has_resume: row.has_resume,
    },
    job: {
      id: row.job_id,
      title: row.job_title,
      status: 'published',
    },
    candidate: {
      id: row.candidate_id,
      full_name: row.candidate_name,
      email: contactReleased ? row.candidate_email : null,
      phone: contactReleased ? '+91 98765 00000' : null,
      contact_released: contactReleased,
      college: row.college,
      degree: row.degree,
      branch: 'Computer Engineering',
      graduation_year: row.graduation_year,
      location: row.candidate_location,
      bio: 'Final-year engineering student focused on accessible web applications and TypeScript.',
      github_url: 'https://github.com/example-sample',
      linkedin_url: 'https://linkedin.com/in/example-sample',
      portfolio_url: null,
      career_track: row.track_name,
      skills: row.skills,
      projects: [
        {
          title: 'Campus Placement Tracker (Sample)',
          description: 'Built a React + PostgreSQL dashboard for tracking student interviews.',
          url: 'https://github.com/example-sample/tracker',
        },
      ],
      experiences: [
        {
          organization: 'TechCorp India (Sample)',
          role_title: 'Frontend Intern',
          start_date: '2026-05-01',
          end_date: '2026-07-31',
          description: 'Implemented responsive form components and automated tests.',
        },
      ],
    },
    assessments: [
      {
        kind: 'ai_interview',
        track: row.track_name,
        score: row.best_ai_score ?? 75,
        dimension_scores: {
          Communication: 88,
          'Problem Solving': 80,
          'Technical Depth': row.best_ai_score && row.best_ai_score < 70 ? 58 : 78,
        },
        is_demo: false,
        created_at: '2026-12-07T14:00:00Z',
      },
    ],
    screening_answers: [
      {
        prompt: 'Are you available to join within 30 days?',
        kind: 'yes_no',
        answer_text: null,
        answer_bool: true,
        answer_number: null,
      },
    ],
    history: [
      {
        from_status: null,
        to_status: 'submitted',
        actor_side: 'candidate',
        note: null,
        created_at: row.applied_at,
        actor_name: row.candidate_name,
      },
      ...(row.status !== 'submitted'
        ? [
            {
              from_status: 'submitted' as const,
              to_status: row.status,
              actor_side: 'company' as const,
              note: 'Moved during sample pipeline review.',
              created_at: row.status_changed_at,
              actor_name: 'Priyank Kanzariya (Sample)',
            },
          ]
        : []),
    ],
    notes: [
      {
        id: '00000000-0000-4000-8000-000000000701',
        body: 'DEVELOPMENT SAMPLE DATA — Strong TypeScript fundamentals and clean code structure.',
        created_at: '2026-12-10T12:00:00Z',
        author_name: 'Priyank Kanzariya (Sample)',
      },
    ],
    eligibility: {
      overall: (row.best_ai_score ?? 75) >= 70 ? 'meets_all' : 'review',
      met: (row.best_ai_score ?? 75) >= 70 ? 2 : 1,
      considered: 2,
      checks: [
        { key: 'track', label: 'Career track', status: 'met', detail: row.track_name ?? 'Aligned' },
        {
          key: 'assessment',
          label: 'AI assessment',
          status: (row.best_ai_score ?? 75) >= 70 ? 'met' : 'partial',
          detail: `Score: ${row.best_ai_score ?? 75}%`,
        },
      ],
    },
    interviews:
      row.interview_count > 0
        ? [
            {
              id: '00000000-0000-4000-8000-000000000801',
              round_name: 'Technical Round 1',
              status: 'scheduled',
              scheduled_at: '2026-12-16T11:00:00Z',
              candidate_response: 'accepted',
              candidate_response_note: null,
              candidate_responded_at: '2026-12-12T10:00:00Z',
            },
          ]
        : [],
  };
}

export const SAMPLE_MEMBERS: OrgMember[] = [
  {
    member_id: '00000000-0000-4000-8000-000000000901',
    user_id: '00000000-0000-4000-8000-000000000601',
    full_name: 'Priyank Kanzariya (Sample)',
    email: 'pk.dev.2007@gmail.com',
    role: 'owner',
    status: 'active',
    job_title: 'Placement Coordinator',
    created_at: '2026-11-28T09:00:00Z',
  },
  {
    member_id: '00000000-0000-4000-8000-000000000902',
    user_id: '00000000-0000-4000-8000-000000000602',
    full_name: 'Neha Verma (Sample)',
    email: 'neha.sample@ldce.ac.in',
    role: 'recruiter',
    status: 'active',
    job_title: 'Talent Partner',
    created_at: '2026-12-01T10:00:00Z',
  },
  {
    member_id: '00000000-0000-4000-8000-000000000903',
    user_id: '00000000-0000-4000-8000-000000000603',
    full_name: 'Vikram Joshi (Sample)',
    email: 'vikram.sample@ldce.ac.in',
    role: 'hiring_manager',
    status: 'active',
    job_title: 'Engineering Lead',
    created_at: '2026-12-03T11:30:00Z',
  },
];

export const SAMPLE_INVITATIONS: PreviewInvitation[] = [
  {
    invitation_id: '00000000-0000-4000-8000-000000000951',
    email: 'panelist.sample@ldce.ac.in',
    role: 'interviewer',
    job_title: 'Senior Interviewer',
    state: 'open',
    token: 'sample-preview-token-only',
    expires_at: '2026-12-20T09:00:00Z',
    created_at: '2026-12-10T09:00:00Z',
    last_sent_at: '2026-12-10T09:00:00Z',
    send_count: 1,
    can_resend: true,
    invited_by_name: 'Priyank Kanzariya (Sample)',
  },
];

export const SAMPLE_ORGANIZATION: Organization = {
  id: SAMPLE_ORG_ID,
  slug: 'ld-college-sample',
  name: 'L. D. College of Engineering (Sample)',
  legal_name: 'L. D. College of Engineering',
  tagline: 'Preparing engineering talent for verified industry roles.',
  description: 'DEVELOPMENT SAMPLE DATA — Organization profile used in local frontend preview mode.',
  industry: 'Education & Technology',
  company_size: '201-500',
  founded_year: 1948,
  website_url: 'https://ldce.ac.in',
  linkedin_url: 'https://linkedin.com/school/ldce-sample',
  careers_url: 'https://ldce.ac.in/careers',
  contact_email: 'placements.sample@ldce.ac.in',
  contact_phone: '+919428217047',
  logo_path: null,
  registration_number: 'SAMPLE-REG-2026',
  tax_id: '24AAAAA0000A1Z5',
  business_id_type: 'other',
  registered_address_line1: '120 Circular Road, University Area',
  registered_address_line2: 'Navrangpura',
  registered_city: 'Ahmedabad',
  registered_state: 'Gujarat',
  registered_postal_code: '380015',
  registered_country: 'India',
  verification_status: 'verified',
  verification_note: null,
  verification_submitted_at: '2026-12-01T10:00:00Z',
  verified_at: '2026-12-02T14:30:00Z',
  created_at: '2026-11-28T09:00:00Z',
  updated_at: '2026-12-10T10:00:00Z',
};

export const SAMPLE_LOCATIONS: OrganizationLocation[] = [
  {
    id: '00000000-0000-4000-8000-000000000961',
    org_id: SAMPLE_ORG_ID,
    label: 'Main Campus',
    city: 'Ahmedabad',
    region: 'Gujarat',
    country: 'India',
    is_headquarters: true,
  },
];

export const SAMPLE_DOCUMENTS: OrganizationDocument[] = [
  {
    id: '00000000-0000-4000-8000-000000000971',
    org_id: SAMPLE_ORG_ID,
    kind: 'registration_certificate',
    file_path: 'sample/registration-sample.pdf',
    original_name: 'sample-registration-certificate.pdf',
    created_at: '2026-12-01T10:00:00Z',
  },
];

export const SAMPLE_SETTINGS: PreviewOrgSettings = {
  org_id: SAMPLE_ORG_ID,
  timezone: 'Asia/Kolkata',
  default_salary_currency: 'INR',
  default_salary_public: true,
  default_interview_minutes: 45,
  show_company_size: true,
  show_office_locations: true,
  show_website: true,
  updated_at: '2026-12-05T10:00:00Z',
  can_edit: true,
};

export const SAMPLE_WEBHOOKS: Record<string, unknown>[] = [];

export const SAMPLE_AUDIT: AuditLogRow[] = [
  {
    log_id: 1,
    action: 'application.status_changed',
    entity_type: 'applications',
    entity_id: '00000000-0000-4000-8000-000000000301',
    actor_name: 'Priyank Kanzariya (Sample)',
    actor_email: 'pk.dev.2007@gmail.com',
    details: { to: 'shortlisted' },
    created_at: '2026-12-10T11:00:00Z',
  },
  {
    log_id: 2,
    action: 'job.status_changed',
    entity_type: 'jobs',
    entity_id: '00000000-0000-4000-8000-000000000201',
    actor_name: 'Hiriza moderator',
    actor_email: null,
    details: { to: 'published' },
    created_at: '2026-12-05T09:00:00Z',
  },
];

export const SAMPLE_NOTIFICATIONS: NotificationRow[] = [
  {
    notification_id: 1,
    kind: 'application_received',
    title: 'New application received (Sample)',
    body: 'Diya Patel applied for Software Development Engineer (Frontend).',
    link: '/dev/company-preview/applicants/00000000-0000-4000-8000-000000000302',
    org_name: 'L. D. College of Engineering (Sample)',
    read_at: null,
    created_at: '2026-12-12T09:30:00Z',
  },
  {
    notification_id: 2,
    kind: 'organization_verified',
    title: 'Organization verified (Sample)',
    body: 'L. D. College of Engineering (Sample) is verified.',
    link: '/dev/company-preview/profile',
    org_name: 'L. D. College of Engineering (Sample)',
    read_at: '2026-12-05T10:00:00Z',
    created_at: '2026-12-05T09:05:00Z',
  },
];

export function buildSampleDashboard(
  jobs: CompanyJobRow[],
  applicants: ApplicantRow[],
  members: OrgMember[],
  invitations: PreviewInvitation[],
  audit: AuditLogRow[],
  role: MyOrganization['my_role'],
): CompanyDashboard {
  const countJob = (s: CompanyJobRow['status']) => jobs.filter((j) => j.status === s).length;
  const countApp = (s: ApplicantRow['status']) => applicants.filter((a) => a.status === s).length;

  return {
    organization: {
      id: SAMPLE_ORG_ID,
      name: 'L. D. College of Engineering (Sample)',
      logo_path: null,
      verification_status: 'verified',
      verification_note: null,
      industry: 'Education & Technology',
      slug: 'ld-college-sample',
    },
    my_role: role,
    can_see_candidates: ['owner', 'company_admin', 'recruiter', 'hiring_manager'].includes(role),
    can_see_figures: role !== 'interviewer',
    jobs: {
      draft: countJob('draft'),
      pending_review: countJob('pending_review'),
      rejected: countJob('rejected'),
      published: countJob('published'),
      paused: countJob('paused'),
      expired: countJob('expired'),
      closed: countJob('closed'),
      total: jobs.length,
    },
    interviews: { upcoming: 1, today: 0 },
    applications: {
      total: applicants.length,
      new: countApp('submitted'),
      in_review: countApp('in_review'),
      shortlisted: countApp('shortlisted'),
      interview: countApp('interview'),
      offer: countApp('offer'),
      hired: countApp('hired'),
      rejected: countApp('rejected'),
      withdrawn: countApp('withdrawn'),
      last_7_days: applicants.length,
      last_30_days: applicants.length,
    },
    candidates: {
      interested: applicants.length,
      shortlisted: countApp('shortlisted') + countApp('interview') + countApp('offer') + countApp('hired'),
      interview_takers: 2,
      interviewed: 1,
      saved: 0,
    },
    views: { total: 683, last_30_days: 418 },
    team: {
      members: members.length,
      pending_invitations: invitations.filter((i) => i.state === 'open').length,
    },
    unread_messages: 0,
    upcoming_interviews: [
      {
        interview_id: '00000000-0000-4000-8000-000000000801',
        scheduled_at: '2026-12-16T11:00:00Z',
        round_name: 'Technical Round 1',
        mode: 'video',
        job_title: 'Software Development Engineer (Frontend)',
        candidate_name: 'Aarav Sharma (Sample)',
      },
    ],
    recent_applications: applicants.slice(0, 5).map((a) => ({
      application_id: a.application_id,
      candidate_name: a.candidate_name,
      job_title: a.job_title,
      status: a.status,
      applied_at: a.applied_at,
    })),
    recent_activity: audit.slice(0, 10).map((a) => ({
      action: a.action,
      entity_type: a.entity_type,
      created_at: a.created_at,
      actor_name: a.actor_name,
    })),
  };
}
