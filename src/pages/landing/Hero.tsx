import { useState, type FormEvent } from 'react';
import { useNavigate } from 'react-router-dom';
import { useAuth } from '../../auth/AuthProvider';
import { LogoMark } from '../../components/Logo';

/** Where a search from the landing page should go, given who is signed in. */
export function jobSearchTarget(query: string, role: string | null, signedIn: boolean): string {
  const q = query.trim().slice(0, 120);
  const jobs = q ? `/student/jobs?q=${encodeURIComponent(q)}` : '/student/jobs';
  if (signedIn && role === 'student') return jobs;
  // Job search lives in the candidate workspace; log in first and come straight back.
  return `/login?next=${encodeURIComponent(jobs)}`;
}

/**
 * Landing hero (PDF p.1, p.7): lavender background, ink headline with one violet
 * accent phrase, gradient search button, and a clearly labelled sample score card.
 */
export function Hero() {
  const navigate = useNavigate();
  const { session, role } = useAuth();
  const [query, setQuery] = useState('');

  function onSearch(e: FormEvent) {
    e.preventDefault();
    navigate(jobSearchTarget(query, role, Boolean(session)));
  }

  return (
    <section className="hero" aria-labelledby="hero-title">
      <div className="hero-inner">
        <div>
          <span className="hero-eyebrow">AI mock interviews + jobs</span>
          <h1 id="hero-title" className="hero-title">
            Learn. Grow.<br />
            <span className="hero-title-accent">Get Hired.</span>
          </h1>
          <p className="hero-lede">
            Take an AI mock interview in your career track, see where you are strong and where to grow, and apply to openings from verified employers.
          </p>
          <form className="hero-search" role="search" onSubmit={onSearch}>
            <label htmlFor="hero-q" className="sr-only">Search jobs by role, skill or city</label>
            <input
              id="hero-q"
              type="search"
              placeholder="Job role, skill or city…"
              value={query}
              maxLength={120}
              onChange={(e) => setQuery(e.target.value)}
              autoComplete="off"
            />
            <button type="submit" className="btn-primary">Search jobs</button>
          </form>
          <p className="hero-note">Hiriza does not guarantee placement. Assessments help you prepare and show what you can do; they do not promise a job.</p>
        </div>

        <div aria-label="Illustration of a mock interview result">
          <div className="score-card">
            <span className="score-card-badge" aria-hidden="true"><LogoMark size={56} /></span>
            <span className="sample-tag">Sample, not real data</span>
            <p className="mt-3 text-xs font-semibold text-muted">Mock interview score</p>
            <p className="mt-2 text-5xl font-extrabold tracking-tight text-ink">82%</p>
            <span className="progress mt-4" data-tone="pass" aria-hidden="true"><span style={{ width: '82%' }} /></span>
            <div className="mt-4 flex flex-wrap gap-2">
              <span className="chip chip-pass">Passed</span>
              <span className="chip chip-gap">2 skill gaps found</span>
            </div>
            <ul className="mt-5 space-y-3 text-xs" aria-label="Sample skill breakdown">
              {[
                { label: 'Communication', value: 90 },
                { label: 'Problem-solving', value: 78 },
                { label: 'Technical depth', value: 52 },
              ].map((s) => (
                <li key={s.label}>
                  <div className="flex justify-between"><span className="text-body">{s.label}</span><strong className="text-ink">{s.value}%</strong></div>
                  <span className="progress mt-1.5" data-tone={s.value >= 70 ? 'pass' : 'gap'} aria-hidden="true"><span style={{ width: `${s.value}%` }} /></span>
                </li>
              ))}
            </ul>
          </div>
        </div>
      </div>
    </section>
  );
}
