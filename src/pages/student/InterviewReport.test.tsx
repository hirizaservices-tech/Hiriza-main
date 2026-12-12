import { describe, expect, it } from 'vitest';
import { renderToStaticMarkup } from 'react-dom/server';
import { MemoryRouter } from 'react-router-dom';
import { InterviewReportView, type InterviewResult, type ReportTurn } from './InterviewReport';
import type { Eligibility } from './EligibilityPanel';

const result: InterviewResult = {
  score: 78.4,
  provider: 'anthropic',
  is_demo: false,
  feedback: 'Fallback feedback text.',
  dimension_scores: { technical_knowledge: 80, problem_solving: 70, communication: 90, clarity_of_reasoning: 60, relevance: 92 },
  analysis: {
    summary: 'You explained ideas clearly and showed solid fundamentals.',
    skills: [{ skill: 'APIs', score: 82, evidence: 'Explained REST verbs and status codes correctly.' }, { skill: 'Debugging', score: 55, evidence: 'Described a method but skipped reproduction.' }],
    strengths: ['Clear structure in answers.'],
    improvements: ['Add concrete examples.'],
    questions_answered: 14, questions_planned: 14, completed: true,
  },
};
const turns: ReportTurn[] = [
  { turn_no: 1, role: 'interviewer', stage: 'intro', content: 'Please introduce yourself.' },
  { turn_no: 2, role: 'candidate', stage: null, content: 'I am a final-year student.' },
];
const elig: Eligibility = { state: 'eligible', best_ai_score: 78.4, threshold: 70, only_simulated_results: false, track_selected: true };

const render = (r: InterviewResult, e: Eligibility | null = elig, t: ReportTurn[] = turns, integrity?: Record<string, number>) =>
  renderToStaticMarkup(<MemoryRouter><InterviewReportView result={r} eligibility={e} turns={t} integrity={integrity} /></MemoryRouter>);

describe('InterviewReportView', () => {
  const html = render(result);
  it('shows the score, summary, rubric dimensions, skills with evidence, strengths and improvements', () => {
    expect(html).toContain('78.4');
    expect(html).toContain('You explained ideas clearly');
    for (const label of ['Technical knowledge', 'Problem-solving', 'Communication', 'Clarity of reasoning', 'Relevance']) expect(html).toContain(label);
    expect(html).toContain('APIs');
    expect(html).toContain('Explained REST verbs and status codes correctly.');
    expect(html).toContain('Where you’re strong');
    expect(html).toContain('What to work on');
  });
  it('labels a real result as AI-evaluated and shows no simulated warning', () => {
    expect(html).toContain('Evaluated by an AI model against a fixed rubric');
    expect(html).not.toContain('This report is simulated');
  });
  it('shows eligibility from the database and says the AI does not decide it', () => {
    expect(html).toContain('Human interview eligibility');
    expect(html).toContain('reached the score needed');
    expect(html).toMatch(/decided by Hiriza’s score rule, not by the AI/);
  });
  it('includes the full transcript and the honesty disclaimers', () => {
    expect(html).toContain('Read the full transcript');
    expect(html).toContain('Please introduce yourself.');
    expect(html).toMatch(/isn’t proof of everything you can do/);
    expect(html).toMatch(/doesn’t guarantee a job/);
  });
});

describe('InterviewReportView honesty cases', () => {
  it('marks a simulated report clearly and never presents it as a real evaluation', () => {
    const html = render({ ...result, is_demo: true, provider: 'demo' });
    expect(html).toContain('This report is simulated');
    expect(html).toContain('Simulated, not a real evaluation');
    expect(html).not.toContain('Evaluated by an AI model against a fixed rubric');
  });
  it('explains when the interview ended early', () => {
    const html = render({ ...result, analysis: { ...result.analysis!, questions_answered: 5, completed: false } });
    expect(html).toContain('ended early (5 of 14 questions answered)');
  });
  it('still renders an older result that has no analysis', () => {
    const html = render({ ...result, analysis: null, dimension_scores: null });
    expect(html).toContain('Fallback feedback text.');
    expect(html).not.toContain('Skill by skill');
  });
  it('does not render eligibility or a transcript section when there is nothing to show', () => {
    const html = render(result, null, []);
    expect(html).not.toContain('Human interview eligibility');
    expect(html).not.toContain('Read the full transcript');
  });
});

describe('InterviewReportView integrity notes', () => {
  it('lists the notes with counts and says they are advisory and never change the score', () => {
    const html = render(result, elig, turns, { tab_hidden: 3, paste: 1, camera_lost: 0 });
    expect(html).toContain('Interview notes');
    expect(html).toContain('Left the interview tab: 3 times');
    expect(html).toContain('Pasted text into an answer: 1 time');
    expect(html).not.toContain('Camera stopped or was blocked');
    expect(html).toMatch(/can be wrong/);
    expect(html).toMatch(/don’t change your score automatically/);
  });
  it('shows no notes section when there is nothing to report', () => {
    expect(render(result, elig, turns, {})).not.toContain('Interview notes');
    expect(render(result)).not.toContain('Interview notes');
  });
});

describe('InterviewReportView result states (Trust Violet Pro, palette PDF p.6)', () => {
  it('shows the passed state only when the database says eligible: teal Passed chip, filled teal action, apricot outline', () => {
    const html = render(result, elig);
    expect(html).toContain('data-result="pass"');
    expect(html).toContain('chip chip-pass');
    expect(html).toMatch(/class="btn-pass"[^>]*>Browse jobs/);
    expect(html).toMatch(/class="btn-outline-gap"[^>]*>Practise again/);
    expect(html).not.toContain('btn-gap"');
  });
  it('shows the needs-growth state when the database says not yet: apricot chip, Skill gaps found, filled apricot action', () => {
    const html = render(result, { ...elig, state: 'not_yet', best_ai_score: 52 });
    expect(html).toContain('data-result="gap"');
    expect(html).toContain('Needs growth');
    expect(html).toContain('Skill gaps found');
    expect(html).toContain('Add concrete examples.');
    expect(html).toMatch(/class="btn-gap"[^>]*>Practise again/);
    expect(html).not.toContain('btn-pass"');
    // Never red for a skill gap.
    expect(html).not.toMatch(/alert-error|chip-bad|btn-danger/);
  });
  it('never shows pass or gap for a simulated report, whatever the score', () => {
    const html = render({ ...result, is_demo: true, provider: 'demo', score: 95 }, elig);
    expect(html).toContain('data-result="neutral"');
    // The result card itself (the separate eligibility panel still reports the database's track decision).
    const card = html.slice(html.indexOf('data-result='), html.indexOf('id="dims"'));
    expect(card).not.toContain('chip chip-pass');
    expect(card).toContain('Simulated');
    expect(html).not.toContain('btn-pass');
  });
  it('stays neutral while eligibility is pending or unknown, and does not derive it from the score', () => {
    expect(render({ ...result, score: 99 }, { ...elig, state: 'pending' })).toContain('data-result="neutral"');
    expect(render({ ...result, score: 10 }, null)).toContain('data-result="neutral"');
  });
  it('colours skill bars by the palette rule: under 70 apricot, 70 and above teal', () => {
    const html = render(result);
    expect(html).toContain('data-tone="gap"'); // Debugging 55
    expect(html).toContain('data-tone="pass"'); // APIs 82
  });
});
