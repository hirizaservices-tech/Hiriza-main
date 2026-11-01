import { StatusTag } from '../../components/ui';
import { Reveal } from '../../components/Reveal';

const STEPS: { title: string; body: string; status: 'available' | 'building'; number: string }[] = [
  { number: '01', title: 'Build your profile', body: 'Add your education, skills, projects, and resume. Your profile becomes the foundation for every next step.', status: 'available' },
  { number: '02', title: 'Choose a direction', body: 'Pick one of five career tracks. Your preparation path and assessment rubric follow that choice.', status: 'available' },
  { number: '03', title: 'Show what you know', body: 'Complete an online assessment, then an AI interview when you meet the required score. You will always know when AI is involved.', status: 'building' },
  { number: '04', title: 'Meet a human expert', body: 'When eligible, request a track-specific interview with a professional who evaluates you against a structured rubric.', status: 'building' },
  { number: '05', title: 'Choose what gets shared', body: 'Your profile is visible to employers only after the human interview and only when you explicitly agree. You can withdraw consent.', status: 'available' },
  { number: '06', title: 'Move toward opportunities', body: 'Companies and startups can discover verified candidates who have chosen to be visible.', status: 'building' },
];

export function HowItWorks() {
  return (
    <section id="how-it-works" className="section-wrap">
      <Reveal>
        <div className="section-heading">
          <span className="section-kicker">A clear path forward</span>
          <h2 className="section-title">Progress should be visible.<br />The process should be fair.</h2>
          <p className="section-lede">A structured journey that helps candidates prepare with intent—and helps people evaluating them understand the evidence.</p>
        </div>
      </Reveal>
      <div className="mt-12 grid gap-5 lg:grid-cols-[1.35fr_.65fr]">
        <div className="grid gap-3 sm:grid-cols-2">
          {STEPS.map((step, index) => (
            <Reveal key={step.number} delay={index * 65}>
              <article className="step-card h-full">
                <div className="flex items-center justify-between gap-3">
                  <span className="step-number">{step.number}</span>
                  <StatusTag kind={step.status} />
                </div>
                <h3 className="mt-5 text-lg font-bold tracking-tight">{step.title}</h3>
                <p className="mt-2 text-sm leading-7 text-muted">{step.body}</p>
              </article>
            </Reveal>
          ))}
        </div>
        <Reveal delay={180}>
          <aside className="h-full rounded-[1.3rem] border border-[rgba(133,210,213,.18)] bg-[#0b263a] p-7 text-white shadow-[0_28px_70px_-45px_rgba(4,24,41,.7)] lg:sticky lg:top-28">
            <span className="section-kicker !text-[#8ce0d6]">The Hiriza standard</span>
            <h3 className="mt-4 font-display text-2xl font-bold leading-tight text-white">Trust is built into the process.</h3>
            <p className="mt-3 text-sm leading-7 text-[#b3c9d5]">The platform is designed to make expectations clear at every stage. No hidden AI interviews. No automatic employer visibility.</p>
            <ul className="mt-7 space-y-4 text-sm text-[#d7e8ed]">
              {['AI and human assessments are clearly identified.', 'Scores are signals for preparation, not guarantees.', 'Employer visibility requires a completed human interview and explicit consent.', 'Candidates can withdraw visibility consent.'].map((item) => (
                <li className="flex items-start gap-3" key={item}><span className="mt-0.5 grid h-5 w-5 shrink-0 place-items-center rounded-full bg-[#1b5e68] text-[#a7eee0]">✓</span><span>{item}</span></li>
              ))}
            </ul>
          </aside>
        </Reveal>
      </div>
    </section>
  );
}
