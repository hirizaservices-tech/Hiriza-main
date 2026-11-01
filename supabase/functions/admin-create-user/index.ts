// Edge Function: admin-create-user
// Lets an ACTIVE ADMINISTRATOR create an interviewer, company, or startup account.
// Why a function: creating users needs the service-role key, which must never reach the browser.
//
// Security model:
//  1. The caller's session token is verified with Supabase Auth (getUser).
//  2. The caller's role is read from the trusted user_roles table, never from the request body.
//  3. Only interviewer / company / startup can be created here. Admins are never created by this function.
//  4. If assigning the role fails, the new auth user is deleted so no half-made account is left behind.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { validateNewAccount } from '../_shared/accountRules.ts';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
}

Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return json(405, { error: 'Use POST.' });

  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !anonKey || !serviceKey) return json(500, { error: 'The function is not configured.' });

  // 1. Who is calling?
  const authHeader = req.headers.get('Authorization') ?? '';
  const asCaller = createClient(url, anonKey, { global: { headers: { Authorization: authHeader } } });
  const { data: userData, error: userError } = await asCaller.auth.getUser();
  if (userError || !userData.user) return json(401, { error: 'Log in again and retry.' });
  const caller = userData.user;

  // 2. Is the caller an active admin? (service client reads trusted tables)
  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
  const [roleRes, profileRes] = await Promise.all([
    admin.from('user_roles').select('role').eq('user_id', caller.id).maybeSingle(),
    admin.from('profiles').select('account_status').eq('id', caller.id).maybeSingle(),
  ]);
  if (roleRes.data?.role !== 'admin' || profileRes.data?.account_status !== 'active') {
    return json(403, { error: 'Only administrators can create accounts.' });
  }

  // 3. Validate input on the server.
  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json(400, { error: 'Send a JSON body.' }); }
  const checked = validateNewAccount({
    email: String(body.email ?? ''),
    fullName: String(body.fullName ?? ''),
    role: String(body.role ?? ''),
    password: String(body.password ?? ''),
  });
  if (!checked.ok) return json(400, { error: 'Check the highlighted fields.', fields: checked.errors });
  const { email, fullName, role, password } = checked.value;

  // 4. Create the auth user (confirmed, so they can log in straight away).
  const created = await admin.auth.admin.createUser({ email, password, email_confirm: true });
  if (created.error || !created.data.user) {
    const taken = /already|registered|exists/i.test(created.error?.message ?? '');
    return json(taken ? 409 : 400, { error: taken ? 'An account with this email already exists.' : 'The account could not be created.' });
  }
  const newId = created.data.user.id;

  // 5. Replace the default student role with the requested role, then name and audit it.
  //    (A database trigger gives every new auth user the student role first.)
  const roleUpdate = await admin.from('user_roles').update({ role, granted_by: caller.id }).eq('user_id', newId);
  const nameUpdate = await admin.from('profiles').update({ full_name: fullName, account_status: 'active' }).eq('id', newId);
  if (roleUpdate.error || nameUpdate.error) {
    await admin.auth.admin.deleteUser(newId); // roll back; never leave a wrongly-roled account
    return json(500, { error: 'The account could not be set up. Nothing was created.' });
  }
  await admin.from('audit_logs').insert({
    actor_id: caller.id,
    action: 'account.created',
    entity_type: 'user_roles',
    entity_id: newId,
    details: { role, email },
  });

  return json(201, { id: newId, email, role, fullName });
});
