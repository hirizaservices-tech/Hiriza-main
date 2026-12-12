export interface NavItem {
  to: string;
  label: string;
  /** Match this path exactly (used for the Overview link). */
  end?: boolean;
  /** Shown with a small "soon" tag because the feature isn't built yet. */
  soon?: boolean;
}

// Courses are intentionally absent: they are out of scope for the current version.
export const STUDENT_NAV: NavItem[] = [
  { to: '/student', label: 'Overview', end: true },
  { to: '/student/profile', label: 'Profile' },
  { to: '/student/jobs', label: 'Jobs' },
  { to: '/student/applications', label: 'My applications' },
  { to: '/student/interviews', label: 'My interviews' },
  { to: '/student/messages', label: 'Messages' },
  { to: '/student/online-assessment', label: 'Online assessment' },
  { to: '/student/ai-interview', label: 'AI interview' },
  { to: '/student/human-interview', label: 'Human interview', soon: true },
  { to: '/student/scores', label: 'Scores' },
];

export const ADMIN_NAV: NavItem[] = [
  { to: '/admin', label: 'Overview', end: true },
  { to: '/admin/accounts', label: 'Accounts' },
  { to: '/admin/companies', label: 'Companies' },
  { to: '/admin/jobs', label: 'Job moderation' },
  { to: '/admin/settings', label: 'Settings' },
  { to: '/admin/question-bank', label: 'Question bank' },
  { to: '/admin/api-keys', label: 'API keys' },
  { to: '/admin/ai-interviews', label: 'AI interviews' },
  { to: '/admin/human-interviews', label: 'Human interviews', soon: true },
  { to: '/admin/scores', label: 'Assessment scores' },
  { to: '/admin/audit', label: 'Audit log' },
];
