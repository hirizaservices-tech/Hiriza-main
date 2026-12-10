import { StatusTag } from '../../components/ui';
import { Reveal } from '../../components/Reveal';

const STEPS: { title: string; body: string; status: 'available' | 'building'; number: string }[] = [
  { number: '01', title: 'Build your profile', body: 'Add your education, skills, projects, and resume. Your profile becomes the foundation for every next step.', status: 'available' },
  { number: '02', title: 'Choose a direction', body: 'Pick one of five career tracks. Your preparation path and assessment rubric follow that choice.', status: 'available' },
  { number: '03', title: 'Show what you know', body: 'Complete an online assessment, then an AI interview when you meet the required score. You will always know when AI is involved.', status: 'available' },
  { number: '04', title: 'Meet a human expert', body: 'When eligible, request a track-specific interview with a professional who evaluates you against a structured rubric.', status: 'building' },
  { number: '05', title: 'Choose what gets shared', body: 'Your profile is visible to employers only after the human interview and only when you explicitly agree. You can withdraw consent.', status: 'available' },
  { number: '06', title: 'Move toward opportunities', body: 'Verified employers can publish openings, review applicants, and discover candidates who have chosen to be visible.', status: 'available' },
];

export function HowItWorks() {
  return (
    <section id="how-it-works" className="section-alt">
      <div className="section-wrap">
        <Reveal>
          <div className="section-heading">
            <span className="section-kicker">How Hiriza works</span>
            <h2 className="section-title">Practise, see where you stand, and move forward.</h2>
            <p className="section-lede">A structured journey that helps candidates prepare with intent, and helps the people evaluating them understand the evidence.</p>
          </div>
        </Reveal>
        <div className="mt-10 grid gap-5 lg:grid-cols-[1.35fr_.65fr]">
          <div className="grid gap-3 sm:grid-cols-2">
            {STEPS.map((step, index) => (
              <Reveal key={step.number} delay={index * 50}>
                <article className="step-card h-full">
                  <div className="flex items-center justify-between gap-3">
                    <span className="step-number" aria-hidden="true">{Number(step.number)}</span>
                    <StatusTag kind={step.status} />
                  </div>
                  <h3 className="mt-4 text-base font-bold">{step.title}</h3>
                  <p className="mt-1.5 text-sm leading-6 text-muted">{step.body}</p>
                </article>
              </Reveal>
            ))}
          </div>
          <Reveal delay={150}>
            <aside className="h-full rounded-xl border border-line bg-white p-6 shadow-[var(--shadow-soft)] lg:sticky lg:top-28">
              <span className="section-kicker">The Hiriza standard</span>
              <h3 className="mt-4 text-xl font-bold leading-tight">Trust is built into the process.</h3>
              <p className="mt-2 text-sm leading-6 text-body">The platform is designed to make expectations clear at every stage. No hidden AI interviews. No automatic employer visibility.</p>
              <ul className="mt-6 space-y-3.5 text-sm text-body">
                {['AI and human assessments are clearly identified.', 'Scores are signals for preparation, not guarantees.', 'Employer visibility requires a completed human interview and explicit consent.', 'Candidates can withdraw visibility consent.'].map((item) => (
                  <li className="flex items-start gap-3" key={item}>
                    <span className="mt-0.5 grid h-5 w-5 shrink-0 place-items-center rounded-full bg-pass-100 text-[11px] font-bold text-pass-800" aria-hidden="true">✓</span>
                    <span>{item}</span>
                  </li>
                ))}
              </ul>
              <div className="mt-6 border-t border-line pt-5">
                <p className="text-xs font-bold uppercase tracking-wider text-muted">Dual outcome pathway</p>
                <div className="funnel-branch mt-3">
                  <div className="funnel-box funnel-box-pass">
                    <strong>Passed (70%+)</strong>
                    <span>Move to referrals &amp; next rounds</span>
                  </div>
                  <div className="funnel-box funnel-box-gap">
                    <strong>Needs growth</strong>
                    <span>Focused skill-gap feedback</span>
                  </div>
                </div>
              </div>
            </aside>
          </Reveal>
        </div>
      </div>
    </section>
  );
}
