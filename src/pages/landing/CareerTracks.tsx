import { TRACKS } from '../../config/tracks';
import { Reveal } from '../../components/Reveal';

const TRACK_MARKS = ['✳', '⌘', '◈', '▦', '⌁'];

export function CareerTracks() {
  return (
    <section id="career-tracks">
      <div className="section-wrap">
        <Reveal>
          <div className="section-heading">
            <span className="section-kicker">Find your direction</span>
            <h2 className="section-title">Five tracks. Different strengths. One standard of evidence.</h2>
            <p className="section-lede">Each track has its own interview questions and evaluation rubric. The skills listed are examples, not entry requirements.</p>
          </div>
        </Reveal>
        <div className="mt-12 grid gap-4 sm:grid-cols-2 xl:grid-cols-3">
          {TRACKS.map((track, index) => (
            <Reveal key={track.slug} delay={index * 55}>
              <article className="track-card flex h-full flex-col p-6">
                <div className="flex items-center justify-between">
                  <span className="icon-tile font-display text-xl" aria-hidden="true">{TRACK_MARKS[index] ?? '◌'}</span>
                  <span className="track-index">TRACK / 0{index + 1}</span>
                </div>
                <h3 className="mt-5 text-lg font-bold leading-tight">{track.name}</h3>
                <p className="mt-2 flex-1 text-sm leading-6 text-muted">{track.description}</p>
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
