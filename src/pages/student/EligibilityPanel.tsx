export interface Eligibility {
  state: 'pending' | 'eligible' | 'not_yet';
  best_ai_score: number | null;
  threshold: number;
  only_simulated_results: boolean;
  track_selected: boolean;
}

/**
 * Human-interview eligibility, exactly as get_my_eligibility() reports it.
 * Colour follows the result: teal when the database says "eligible", apricot when it
 * says "not yet" (a next step, never red), violet/neutral while nothing is decided.
 */
export function EligibilityPanel({ elig }: { elig: Eligibility }) {
  const tone = !elig.track_selected ? 'neutral' : elig.state === 'eligible' ? 'pass' : elig.state === 'not_yet' ? 'gap' : 'neutral';
  const stripe = tone === 'pass' ? 'border-l-pass' : tone === 'gap' ? 'border-l-gap' : 'border-l-line-strong';
  return (
    <section className={`rounded-2xl border border-line border-l-4 ${stripe} bg-white p-6`} aria-labelledby="elig">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h2 id="elig" className="text-xl font-bold">Human interview eligibility</h2>
        {tone === 'pass' && <span className="chip chip-pass">Passed</span>}
        {tone === 'gap' && <span className="chip chip-gap">Needs growth</span>}
      </div>
      {!elig.track_selected && <p className="mt-2 text-sm">Select a career track on your profile first. Eligibility is counted for your current track.</p>}
      {elig.track_selected && elig.state === 'eligible' && (
        <p className="mt-2 text-sm">You’ve reached the score needed for a human expert interview in your current track. Your best AI interview score is {elig.best_ai_score}, and the minimum is {elig.threshold}. Requesting a human interview isn’t open yet.</p>
      )}
      {elig.track_selected && elig.state === 'not_yet' && (
        <p className="mt-2 text-sm">Not yet eligible. Your best AI interview score in this track is {elig.best_ai_score}, and the minimum is {elig.threshold}. You can try again after the waiting period.</p>
      )}
      {elig.track_selected && elig.state === 'pending' && (
        <p className="mt-2 text-sm">
          Not decided yet. Complete the AI interview for your current track to see where you stand.
          {elig.only_simulated_results && ' Your results so far were simulated, so they don’t count.'}
        </p>
      )}
    </section>
  );
}
