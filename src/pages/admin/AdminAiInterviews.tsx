import { AttemptsTable } from './AttemptsTable';

export default function AdminAiInterviews() {
  return (
    <div>
      <h1 className="text-3xl font-bold">AI interviews</h1>
      <p className="mt-2 max-w-2xl text-muted">Every AI interview attempt, newest first. Candidates appear under anonymous codes. Simulated results are marked and never count toward eligibility. The Flags column counts advisory notes from the student’s own browser (leaving the tab, pasting, camera problems). They can be wrong, they never change a score, and they are only a hint about which interviews deserve a human look.</p>
      <div className="mt-6"><AttemptsTable kind="ai_interview" emptyText="No AI interviews yet." /></div>
    </div>
  );
}
