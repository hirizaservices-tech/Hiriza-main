import { Link } from 'react-router-dom';
import { SharedTransition } from '../../components/transitions';

const RUBRIC = [
  { label: 'Technical depth', value: 86 },
  { label: 'Problem solving', value: 74 },
  { label: 'Communication', value: 91 },
  { label: 'Reasoning', value: 79 },
];

function CheckIcon() {
  return <svg width="15" height="15" viewBox="0 0 20 20" fill="none" aria-hidden="true"><path d="m4 10.2 3.7 3.7L16.4 5" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" /></svg>;
}

export function Hero() {
  return (
    <section className="hero-shell" aria-labelledby="hero-title">
      <svg className="hero-contours" viewBox="0 0 1000 760" preserveAspectRatio="xMidYMid slice" aria-hidden="true">
        <path d="M-80 460C90 330 180 330 300 420s220 140 350 28 190-160 430-64" />
        <path d="M-80 488C90 358 180 358 300 448s220 140 350 28 190-160 430-64" />
        <path d="M-80 516C90 386 180 386 300 476s220 140 350 28 190-160 430-64" />
        <path d="M-80 544C90 414 180 414 300 504s220 140 350 28 190-160 430-64" />
        <path d="M-80 572C90 442 180 442 300 532s220 140 350 28 190-160 430-64" />
        <path d="M-80 600C90 470 180 470 300 560s220 140 350 28 190-160 430-64" />
        <path d="M-40 120C120 60 270 80 360 170s205 115 320 30 205-80 390-10" />
        <path d="M-40 150C120 90 270 110 360 200s205 115 320 30 205-80 390-10" />
        <path d="M-40 180C120 120 270 140 360 230s205 115 320 30 205-80 390-10" />
        <path d="M-40 210C120 150 270 170 360 260s205 115 320 30 205-80 390-10" />
        <path d="M-40 240C120 180 270 200 360 290s205 115 320 30 205-80 390-10" />
      </svg>
      <div className="hero-inner">
        <div className="hero-copy">
          <div className="hero-eyebrow"><span className="hero-eyebrow-dot" /> Build Careers. Power Ventures.</div>
          <h1 id="hero-title" className="hero-title">
            Potential is a start.<br />
            <span className="hero-title-accent">Proof moves you forward.</span>
          </h1>
          <p className="hero-lede">
            Hiriza turns preparation into visible progress. Practise with structured assessments, sharpen your interview skills, and build a profile grounded in evidence—not guesswork.
          </p>
          <div className="hero-actions">
            <SharedTransition name="primary-cta">
              <Link to="/get-started" className="btn-primary">
                Create your profile
                <svg width="17" height="17" viewBox="0 0 20 20" fill="none" aria-hidden="true"><path d="M4 10h11m-4-4 4 4-4 4" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" /></svg>
              </Link>
            </SharedTransition>
            <a href="#how-it-works" className="btn-secondary">Explore the journey <span aria-hidden="true">↘</span></a>
          </div>
          <p className="hero-footnote">Hiriza does not guarantee placement. Assessments help you prepare and show what you can do; they do not promise a job.</p>
          <div className="hero-proof" aria-label="Platform principles">
            <span><CheckIcon /> Structured evaluation</span>
            <span><CheckIcon /> Human-led decisions</span>
            <span><CheckIcon /> Consent-first visibility</span>
          </div>
        </div>

        <div className="hero-art" aria-label="Illustrative candidate readiness dashboard">
          <div className="hero-orbit" aria-hidden="true"><span className="hero-orbit-node" /></div>
          <span className="hero-spark hero-spark-one" aria-hidden="true" />
          <span className="hero-spark hero-spark-two" aria-hidden="true" />
          <div className="hero-float-tag hero-float-left"><CheckIcon /> Expert-reviewed journey</div>
          <div className="hero-float-tag hero-float-right">
            <svg width="16" height="16" viewBox="0 0 20 20" fill="none" aria-hidden="true"><path d="M3 14.5 7.2 10l3 2.8L17 5.5M12.5 5.5H17v4.5" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" /></svg>
            Progress you can explain
          </div>
          <div className="hero-board">
            <div className="hero-board-top"><span>Hiriza / Candidate signal</span><span className="hero-board-chip">Sample, not real data</span></div>
            <div className="hero-profile">
              <div className="hero-avatar">AR</div>
              <div><p className="hero-profile-name">Alex Rivera</p><p className="hero-profile-sub">Software engineering track · Candidate preview</p></div>
            </div>
            <div className="hero-score-panel">
              <div>
                <p className="hero-label">Readiness snapshot</p>
                <p className="hero-score">82<small> / 100</small></p>
                <p className="hero-score-note">↗ Progress across practice areas</p>
              </div>
              <div className="hero-ring" aria-label="Illustrative readiness score 82 out of 100"><div className="hero-ring-inner">82<small>signal</small></div></div>
            </div>
            <div className="hero-skill-list">
              {RUBRIC.map((item) => (
                <div className="hero-skill-row" key={item.label}>
                  <span>{item.label}</span>
                  <span className="hero-skill-track"><span className="hero-skill-fill" style={{ width: `${item.value}%` }} /></span>
                  <strong>{item.value}</strong>
                </div>
              ))}
            </div>
            <div className="hero-board-foot"><span><strong>Next milestone</strong> · Human expert review</span><span aria-hidden="true">↗</span></div>
          </div>
        </div>
      </div>
    </section>
  );
}
