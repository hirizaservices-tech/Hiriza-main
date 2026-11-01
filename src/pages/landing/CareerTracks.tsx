import { TRACKS } from '../../config/tracks';
import { Reveal } from '../../components/Reveal';

const TRACK_MARKS = ['✳', '⌘', '◈', '▦', '⌁'];

export function CareerTracks() {
  return (
    <section id="career-tracks" className="border-y border-line bg-[var(--surface-1)]">
      <div className="section-wrap">
        <Reveal>
          <div className="section-heading">
            <span className="section-kicker">Find your direction</span>
            <h2 className="section-title">Five tracks. Different strengths.<br />One standard of evidence.</h2>
            <p className="section-lede">Each track has its own interview questions and evaluation rubric. The skills listed are examples, not entry requirements.</p>
          </div>
        </Reveal>
        <div className="mt-12 grid gap-4 sm:grid-cols-2 xl:grid-cols-3">
          {TRACKS.map((track, index) => (
            <Reveal key={track.slug} delay={index * 55}>
              <article className="track-card flex h-full flex-col p-6">
                <div className="flex items-center justify-between">
                  <span className="grid h-12 w-12 place-items-center rounded-2xl bg-[linear-gradient(145deg,rgba(42,154,164,.16),rgba(85,135,205,.12))] font-display text-2xl text-brand">{TRACK_MARKS[index] ?? '◌'}</span>
                  <span className="track-index">TRACK / 0{index + 1}</span>
                </div>
                <h3 className="mt-6 text-xl font-bold leading-tight tracking-tight">{track.name}</h3>
                <p className="mt-3 flex-1 text-sm leading-7 text-muted">{track.description}</p>
                <div className="mt-5 flex flex-wrap gap-2">
                  {track.skills.slice(0, 4).map((skill) => <span className="skill-chip" key={skill}>{skill}</span>)}
                </div>
              </article>
            </Reveal>
          ))}
        </div>
      </div>
    </section>
  );
}
