/**
 * Display copy for the landing page, so it works before any backend is connected.
 * The source of truth for signed-in features is the `career_tracks` table
 * (seeded in supabase/migrations/0001_foundation.sql). Keep the two in sync.
 */
export interface TrackDisplay {
  slug: string;
  name: string;
  description: string;
  skills: string[];
}

export const TRACKS: TrackDisplay[] = [
  {
    slug: 'ai-ml-engineer',
    name: 'AI/ML Engineer',
    description: 'Builds and evaluates machine learning systems, from data preparation to model deployment.',
    skills: ['Python', 'Machine learning fundamentals', 'Model evaluation', 'Data preprocessing', 'Neural networks'],
  },
  {
    slug: 'software-development-engineer',
    name: 'Software Development Engineer',
    description: 'Designs, builds, and debugs software, from algorithms to APIs and full projects.',
    skills: ['Programming fundamentals', 'Data structures and algorithms', 'Software design', 'APIs', 'Debugging'],
  },
  {
    slug: 'data-science',
    name: 'Data Science',
    description: 'Turns data into decisions through statistics, analysis, experimentation, and predictive models.',
    skills: ['Python', 'Statistics', 'SQL', 'Data visualization', 'Predictive modelling'],
  },
  {
    slug: 'vlsi-engineer',
    name: 'VLSI Engineer',
    description: 'Designs and verifies digital chips, from CMOS fundamentals to RTL in Verilog or SystemVerilog.',
    skills: ['Digital electronics', 'CMOS fundamentals', 'Verilog/SystemVerilog', 'Digital design', 'Verification fundamentals'],
  },
  {
    slug: 'cybersecurity-engineer',
    name: 'Cybersecurity Engineer',
    description: 'Protects systems and networks by finding weaknesses, writing secure code, and responding to incidents.',
    skills: ['Networking', 'Operating-system fundamentals', 'Security concepts', 'Vulnerability assessment', 'Secure coding'],
  },
];
