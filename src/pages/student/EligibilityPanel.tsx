export interface Eligibility {
  state: 'pending' | 'eligible' | 'not_yet';
  best_ai_score: number | null;
  threshold: number;
  only_simulated_results: boolean;
  track_selected: boolean;
}

export function EligibilityPanel({ elig }: { elig: Eligibility }) {
  return (
    <section className="rounded-2xl border border-line bg-white p-6" aria-labelledby="elig">
      <h2 id="elig" className="text-xl font-bold">Human interview eligibility</h2>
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
