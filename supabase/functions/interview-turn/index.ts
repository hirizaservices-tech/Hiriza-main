// Edge Function: interview-turn
// Runs one turn of an AI interview: saves the candidate's answer (if any) and returns the next question.
//
// Security and integrity model:
//  1. The caller's session token is verified (getUser) and must own the interview.
//  2. The SERVER decides the stage, the question number, and when the interview ends (nextAction).
//     The AI only words the next question. Candidate text can never change the plan.
//  3. Turns are written only through append_turn (service role): in order, only while the interview is open,
//     and a repeated request returns the existing question instead of creating a duplicate.
//  4. The AI sees a privacy-reduced summary (no name, email, phone, or links) built once and stored server-side.
//  5. If the AI is unavailable, a plain deterministic question is used so the interview never stalls.
//  6. With no API key configured, the questions are labelled as simulated and the result can never count.
import { createClient, type SupabaseClient } from 'npm:@supabase/supabase-js@2';
import { extractText, getDocumentProxy } from 'npm:unpdf';
import { CLOSING_TEXT, MAX_ANSWER_CHARS, TOTAL_QUESTIONS, buildContext, buildQuestionPrompt, fallbackQuestion, nextAction, parseQuestionReply, positionFor, redactContactDetails, type ProfileFacts, type Turn } from '../_shared/interview.ts';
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
  // Model names change over time. Set the GEMINI_MODEL secret to switch without redeploying.
  geminiModel: Deno.env.get('GEMINI_MODEL') ?? 'gemini-2.5-flash',
  timeoutMs: 30_000,
};

// The database types aren't generated for this project, so the client is used untyped.
// deno-lint-ignore no-explicit-any
type Admin = SupabaseClient<any, 'public', any>;
interface StoredContext { summary: string; facts: ProfileFacts }

/** Best-effort resume text. Any failure just means the interview uses the profile alone. */
async function readResume(admin: Admin, path: string | null): Promise<string | null> {
  if (!path) return null;
  try {
    const { data, error } = await admin.storage.from('resumes').download(path);
    if (error || !data || data.size > 5 * 1024 * 1024) return null;
    const pdf = await getDocumentProxy(new Uint8Array(await data.arrayBuffer()));
    const { text } = await extractText(pdf, { mergePages: true });
    return typeof text === 'string' && text.trim() ? text.slice(0, 8000) : null;
  } catch {
    return null;
  }
}

/** Build, once per interview, the privacy-reduced summary the AI is allowed to see. */
async function buildStoredContext(admin: Admin, studentId: string): Promise<StoredContext> {
  const [{ data: profile }, { data: sp }] = await Promise.all([
    admin.from('profiles').select('full_name').eq('id', studentId).maybeSingle(),
    admin.from('student_profiles').select('degree, branch, graduation_year, bio, resume_path, career_track_id').eq('user_id', studentId).maybeSingle(),
  ]);
  const [{ data: track }, { data: skills }, { data: projects }, { data: experiences }, resumeText] = await Promise.all([
    admin.from('career_tracks').select('name, example_skills').eq('id', sp?.career_track_id ?? '').maybeSingle(),
    admin.from('student_skills').select('skill').eq('student_id', studentId),
    admin.from('student_projects').select('title, description').eq('student_id', studentId),
    admin.from('student_experiences').select('organization, role_title, description').eq('student_id', studentId),
    readResume(admin, sp?.resume_path ?? null),
  ]);

  const names = profile?.full_name ? [profile.full_name as string] : [];
  const facts: ProfileFacts = {
    trackName: (track?.name as string) ?? 'the selected track',
    trackSkills: (track?.example_skills as string[]) ?? [],
    degree: sp?.degree, branch: sp?.branch, graduationYear: sp?.graduation_year,
    skills: (skills ?? []).map((s: { skill: string }) => s.skill),
    projects: (projects ?? []).map((p: { title: string; description: string | null }) => ({ title: p.title, description: p.description })),
    experiences: (experiences ?? []).map((e: { organization: string; role_title: string; description: string | null }) => ({ organization: e.organization, roleTitle: e.role_title, description: e.description })),
    bio: sp?.bio, resumeText,
  };
  const summary = buildContext(facts, names);
  // What is kept for the deterministic fallback: titles and roles only, already cleaned.
  const lite: ProfileFacts = {
    trackName: facts.trackName, trackSkills: facts.trackSkills, skills: [],
    projects: facts.projects.map((p) => ({ title: redactContactDetails(p.title, names) })),
    experiences: facts.experiences.map((e) => ({ organization: redactContactDetails(e.organization, names), roleTitle: redactContactDetails(e.roleTitle, names) })),
  };
  return { summary, facts: lite };
}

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
  let answer: string | null = null;
  try {
    const body = await req.json();
    sessionId = String(body.sessionId ?? '');
    answer = typeof body.answer === 'string' ? body.answer : null;
  } catch { /* handled below */ }
  if (!/^[0-9a-f-]{36}$/i.test(sessionId)) return json(400, { error: 'Send a valid sessionId.' });

  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });

  // Ownership, type, and state come from trusted data, never from the request.
  const { data: session } = await admin.from('assessment_sessions').select('id, student_id, status, template_id, expires_at').eq('id', sessionId).maybeSingle();
  if (!session || session.student_id !== caller.id) return json(404, { error: 'Interview not found.' });
  const { data: template } = await admin.from('assessment_templates').select('kind, career_track_id').eq('id', session.template_id).maybeSingle();
  if (!template || template.kind !== 'ai_interview') return json(400, { error: 'This is not an AI interview.' });

  if (session.status !== 'in_progress') return json(409, { error: 'This interview has ended.', done: true });
  if (session.expires_at && Date.now() > Date.parse(session.expires_at)) {
    await admin.rpc('finish_interview', { p_session: sessionId });
    return json(200, { done: true, reason: 'time' });
  }

  const loadTurns = async (): Promise<Turn[]> => {
    const { data } = await admin.from('ai_interview_turns').select('turn_no, role, stage, skill, content').eq('session_id', sessionId).order('turn_no');
    return (data ?? []) as Turn[];
  };
  let turns = await loadTurns();

  const questionView = (t: Turn, simulated: boolean) => {
    const questionNo = Math.ceil(t.turn_no / 2);
    const pos = positionFor(questionNo);
    return { done: false, question: t.content, turnNo: t.turn_no, questionNo, total: TOTAL_QUESTIONS, stage: pos?.stage ?? t.stage, stageLabel: pos?.stageLabel ?? '', simulated };
  };

  // 2. Save the answer, if one was sent. A repeated send is harmless.
  if (answer !== null && answer.trim() !== '') {
    const text = answer.trim();
    if (text.length > MAX_ANSWER_CHARS) return json(400, { error: `Answers can be up to ${MAX_ANSWER_CHARS} characters.` });
    if (nextAction(turns).kind !== 'await_answer') return json(409, { error: 'There is no open question to answer.' });
    const { error } = await admin.rpc('append_turn', {
      p_session: sessionId, p_turn_no: turns.length + 1, p_role: 'candidate', p_stage: null, p_skill: null, p_content: text, p_source: 'student',
    });
    if (error) return json(409, { error: 'We couldn’t save your answer because the interview is no longer open.' });
    turns = await loadTurns();
  }

  // 3. The server decides what happens next.
  const choice = await resolveProvider((n, a) => admin.rpc(n, a), (n) => Deno.env.get(n));
  const simulated = choice.provider === 'demo';
  const action = nextAction(turns);

  if (action.kind === 'await_answer') return json(200, questionView(turns[turns.length - 1], simulated)); // resume or repeat
  if (action.kind === 'done') {
    await admin.rpc('finish_interview', { p_session: sessionId });
    return json(200, { done: true, closing: CLOSING_TEXT });
  }

  // 4. Ask the next question.
  const position = action.position;
  let stored: StoredContext | null = null;
  const { data: ctxRow } = await admin.from('ai_interview_context').select('context').eq('session_id', sessionId).maybeSingle();
  if (ctxRow?.context) { try { stored = JSON.parse(ctxRow.context as string) as StoredContext; } catch { stored = null; } }
  if (!stored) {
    stored = await buildStoredContext(admin, caller.id);
    await admin.from('ai_interview_context').upsert({ session_id: sessionId, context: JSON.stringify(stored), provider: choice.provider });
  }

  const asked = turns.filter((t) => t.role === 'interviewer' && t.skill).map((t) => t.skill as string);
  let q: { question: string; skill: string | null };
  let source: 'ai' | 'fallback' | 'demo' = 'demo';

  if (choice.provider === 'demo') {
    q = fallbackQuestion(position, stored.facts, asked);
  } else {
    try {
      const prompt = buildQuestionPrompt({ trackName: stored.facts.trackName, trackSkills: stored.facts.trackSkills, context: stored.summary, turns, position });
      let parsed = parseQuestionReply(await callLlm(choice.provider, choice.key, prompt.system, prompt.user, cfg, 400));
      if (!parsed.ok) parsed = parseQuestionReply(await callLlm(choice.provider, choice.key, prompt.system, prompt.user, cfg, 400)); // one retry
      if (!parsed.ok) throw new Error('invalid question');
      q = { question: parsed.question, skill: parsed.skill };
      source = 'ai';
    } catch {
      q = fallbackQuestion(position, stored.facts, asked);
      source = 'fallback';
    }
  }

  const { data: saved, error: appendError } = await admin.rpc('append_turn', {
    p_session: sessionId, p_turn_no: turns.length + 1, p_role: 'interviewer', p_stage: position.stage, p_skill: q.skill, p_content: q.question, p_source: source,
  });
  if (appendError) return json(409, { error: 'The interview is no longer open.' });
  if (saved === false) { // a simultaneous request got there first: return what was saved
    turns = await loadTurns();
    const last = turns[turns.length - 1];
    if (last && last.role === 'interviewer') return json(200, questionView(last, simulated));
  }
  return json(200, { done: false, question: q.question, turnNo: turns.length + 1, questionNo: position.questionNo, total: TOTAL_QUESTIONS, stage: position.stage, stageLabel: position.stageLabel, simulated });
});
