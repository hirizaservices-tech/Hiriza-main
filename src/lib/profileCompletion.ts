export interface CompletionInput {
  fullName: string;
  college: string;
  degree: string;
  branch: string;
  graduationYear: number | null;
  careerTrackId: string | null;
  skillCount: number;
  projectCount: number;
  hasResume: boolean;
  hasLink: boolean;
}

export interface CompletionItem {
  key: string;
  label: string;
  done: boolean;
}

/** Display-only guidance. It never gates verification or visibility; those are decided on the backend. */
export function profileChecklist(p: CompletionInput): CompletionItem[] {
  return [
    { key: 'name', label: 'Full name', done: p.fullName.trim().length > 0 },
    { key: 'college', label: 'College or institution', done: p.college.trim().length > 0 },
    { key: 'degree', label: 'Degree and branch', done: p.degree.trim().length > 0 && p.branch.trim().length > 0 },
    { key: 'year', label: 'Graduation year', done: p.graduationYear !== null },
    { key: 'track', label: 'Career track', done: p.careerTrackId !== null },
    { key: 'skills', label: 'At least 3 skills', done: p.skillCount >= 3 },
    { key: 'projects', label: 'At least 1 project', done: p.projectCount >= 1 },
    { key: 'resume', label: 'Resume uploaded', done: p.hasResume },
    { key: 'links', label: 'A GitHub, LinkedIn, or portfolio link', done: p.hasLink },
  ];
}

export function completionPercent(items: CompletionItem[]): number {
  if (items.length === 0) return 0;
  return Math.round((items.filter((i) => i.done).length / items.length) * 100);
}
