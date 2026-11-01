// Edge Function: score-ai-interview
// Scores a finished AI interview from its transcript and records the official result and analysis report.
//
// Security and integrity model:
//  1. The caller's session token is verified (getUser) and must own the interview.
//  2. Scoring is claimed atomically (begin_scoring), so retries and double-clicks cannot create two results.
//  3. The score is computed here from validated dimension scores. The model's own overall number is never used.
//  4. The result is written only through record_ai_result, which only the service role may call.
//  5. The transcript is sent to the model as delimited data with an instruction to ignore embedded commands.
//  6. If no AI key exists, a clearly-labelled simulated report is stored. It never counts toward eligibility.
//  7. An interview with fewer than MIN_ANSWERS_TO_SCORE answers is not scored: there is too little evidence.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { MIN_ANSWERS_TO_SCORE, TOTAL_QUESTIONS, buildDemoReport, buildReportPrompt, countAnswers, parseReport, type InterviewReport, type Turn } from '../_shared/interview.ts';
import { callLlm, resolveProvider, type LlmConfig } from '../_shared/llm.ts';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });

const cfg: LlmConfig = {
  anthropicModel: Deno.env.get('AI_MODEL') ?? 'claude-sonnet-5-5',
  geminiModel: Deno.env.get('GEMINI_MODEL') ?? 'gemini-2.5-flash',
  timeoutMs: 60_000,
};

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json(405, { error: 'Use POST.' });

  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !anonKey || !serviceKey) return json(500, { error: 'The function is not configured.' });

  // 1. Who is calling?
  const asCaller = createClient(url, anonKey, { global: { headers: { Authorization: req.headers.get('Authorization') ?? '' } } });
  const { data: userData, error: userError } = await asCaller.auth.getUser();
  if (userError || !userData.user) return json(401, { error: 'Log in again and retry.' });
  const caller = userData.user;

  let sessionId = '';
  try { sessionId = String((await req.json()).sessionId ?? ''); } catch { /* handled below */ }
  if (!/^[0-9a-f-]{36}$/i.test(sessionId)) return json(400, { error: 'Send a valid sessionId.' });

  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });

  const { data: session } = await admin.from('assessment_sessions').select('id, student_id, status, template_id, expires_at').eq('id', sessionId).maybeSingle();
  if (!session || session.student_id !== caller.id) return json(404, { error: 'Interview not found.' });
  const { data: template } = await admin.from('assessment_templates').select('kind, rubric_version, career_track_id').eq('id', session.template_id).maybeSingle();
  if (!template || template.kind !== 'ai_interview') return json(400, { error: 'This is not an AI interview.' });
  if (session.status === 'scored') return json(200, { status: 'scored' });

  // An interview whose time ran out can be closed here too.
  if (session.status === 'in_progress') {
    if (session.expires_at && Date.now() > Date.parse(session.expires_at)) await admin.rpc('finish_interview', { p_session: sessionId });
    else return json(409, { error: 'This interview is still in progress.' });
  }

  // 2. Claim scoring exactly once.
  const { data: claimed } = await admin.rpc('begin_scoring', { p_session_id: sessionId });
  if (claimed !== true) return json(409, { error: 'This interview is already being scored. Check again in a moment.' });

  try {
    const [{ data: track }, { data: turnRows }] = await Promise.all([
      admin.from('career_tracks').select('name, example_skills').eq('id', template.career_track_id).maybeSingle(),
      admin.from('ai_interview_turns').select('turn_no, role, stage, skill, content').eq('session_id', sessionId).order('turn_no'),
    ]);
    const turns = (turnRows ?? []) as Turn[];
    const answered = countAnswers(turns);

    if (answered < MIN_ANSWERS_TO_SCORE) {
      await admin.rpc('mark_scoring_failed', { p_session_id: sessionId });
      return json(422, { error: 'There weren’t enough answers to evaluate this interview. You can start a new one.' });
    }

    const choice = await resolveProvider((n, a) => admin.rpc(n, a), (n) => Deno.env.get(n));
    let report: InterviewReport;
    if (choice.provider === 'demo') {
      report = buildDemoReport(turns, (track?.example_skills as string[]) ?? []);
    } else {
      const prompt = buildReportPrompt((track?.name as string) ?? 'the selected', template.rubric_version, turns);
      const call = () => callLlm(choice.provider as 'anthropic' | 'gemini', choice.key as string, prompt.system, prompt.user, cfg, 1800);
      let parsed = parseReport(await call());
      if (!parsed.ok) parsed = parseReport(await call()); // one retry on a malformed reply
      if (!parsed.ok) throw new Error('invalid model reply');
      report = parsed.value;
    }

    const { error } = await admin.rpc('record_ai_result', {
      p_session_id: sessionId, p_score: report.score, p_dims: report.dimensions, p_feedback: report.summary,
      p_rubric: template.rubric_version, p_provider: choice.provider, p_is_demo: choice.provider === 'demo',
      p_analysis: {
        skills: report.skills, strengths: report.strengths, improvements: report.improvements, summary: report.summary,
        questions_answered: answered, questions_planned: TOTAL_QUESTIONS, completed: answered >= TOTAL_QUESTIONS,
      },
    });
    if (error) throw error;
    return json(200, { status: 'scored', simulated: choice.provider === 'demo' });
  } catch (_err) {
    await admin.rpc('mark_scoring_failed', { p_session_id: sessionId });
    return json(502, { error: 'We couldn’t score this interview right now. Your answers are saved. Try again in a few minutes.' });
  }
});
