import { Link } from 'react-router-dom';
import { StatusTag } from '../../components/ui';
import { Reveal } from '../../components/Reveal';

const COLUMNS = [
  {
    id: 'for-companies', mark: '▤', label: '01 / HIRING TEAMS', title: 'For companies', lead: 'Meet early-career candidates who have already been assessed.',
    points: ['Post jobs and internships for the tracks you hire in.', 'Discover candidates who completed a human expert interview and agreed to be visible.', 'Filter by track, skills, and graduation year.', 'Read structured evaluations instead of relying on a resume alone.'],
  },
  {
    id: 'for-startups', mark: '✳', label: '02 / BUILDERS', title: 'For startups', lead: 'Find early-career talent without running every first-round interview yourself.',
    points: ['Use a dedicated startup account and dashboard.', 'Publish roles and internships for a fast-moving team.', 'Discover candidates verified by a human interviewer.', 'Track shortlists and conversations in one place.'],
  },
  {
    id: 'for-interviewers', mark: '◎', label: '03 / EXPERT NETWORK', title: 'For interviewers', lead: 'Evaluate candidates with a clear rubric and a flexible schedule.',
    points: ['Receive an account from the Hiriza team.', 'Set availability and supported career tracks.', 'Run interviews on your preferred meeting platform.', 'Submit a structured evaluation for every interview.'],
  },
];

export function Audiences() {
  return (
    <section className="section-alt"><div className="section-wrap">
      <Reveal>
        <div className="section-heading">
          <span className="section-kicker">One ecosystem</span>
          <h2 className="section-title">Better signals for the people who hire and evaluate.</h2>
          <div className="mt-5 flex flex-wrap items-center gap-3 text-sm text-muted">
            <StatusTag kind="available" />
            <span>Employers can register and verify their organization now. Interviewer and startup logins are provisioned by the Hiriza team.</span>
          </div>
          <div className="mt-4 flex flex-wrap items-center gap-4">
            <Link to="/get-started?kind=work" className="btn-primary btn-sm">Create a work account</Link>
            <Link to="/professional-access" className="link inline-flex items-center text-sm">Learn about professional access <span className="ml-1.5" aria-hidden="true">↗</span></Link>
          </div>
        </div>
      </Reveal>
      <div className="mt-12 grid gap-4 lg:grid-cols-3">
        {COLUMNS.map((column, index) => (
          <Reveal key={column.id} delay={index * 80}>
            <article id={column.id} className="audience-card h-full p-6 sm:p-7">
              <div className="flex items-center justify-between"><span className="icon-tile font-display text-xl" aria-hidden="true">{column.mark}</span><span className="track-index">{column.label}</span></div>
              <h3 className="mt-6 text-xl font-bold">{column.title}</h3>
              <p className="mt-2 text-sm font-semibold leading-6 text-ink">{column.lead}</p>
              <ul className="mt-5 space-y-3 text-sm leading-6 text-muted">
                {column.points.map((point) => <li className="flex gap-3" key={point}><span className="mt-2 h-1.5 w-1.5 shrink-0 rounded-full bg-brand" aria-hidden="true" /><span>{point}</span></li>)}
              </ul>
            </article>
          </Reveal>
        ))}
      </div>
      </div>
    </section>
  );
}
