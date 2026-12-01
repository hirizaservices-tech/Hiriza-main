// Edge Function: company-resume-url
//
// Mints a short-lived link to a candidate's resume for an authorized employer,
// and records the access, in one server-side step.
//
// WHY THIS EXISTS
// Migration 0029 removes the employer Storage SELECT policy, so company clients
// cannot fetch resume objects directly. This is the only company-side read path:
// it calls the caller-authorized and audited RPC, then creates a five-minute URL.
//
// SECURITY MODEL
//  1. The caller's session token is verified with Supabase Auth (getUser).
//  2. Authorization is NOT decided here. It is decided by
//     company_request_resume(), called AS THE CALLER, so Row Level Security and
//     the organization capability matrix both apply exactly as they would in the
//     browser. This function cannot widen anyone's access.
//  3. That same call writes the document_access_log row, so an access that is
//     refused is never logged as a success, and one that happens is always
//     logged where the candidate can see it.
//  4. Only then does the service-role client create the signed URL. The
//     service-role key never leaves the function.
//  5. The URL is short lived (5 minutes) and single purpose.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { withBrowserAccess } from '../_shared/browserAccess.ts';

function json(_req: Request, status: number, body: Record<string, unknown>) {
  // CORS headers are added by withBrowserAccess (only the HIRIZA site's origin).
  return new Response(JSON.stringify(body), { status, headers: { 'Content-Type': 'application/json' } });
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const LINK_SECONDS = 300;

Deno.serve(withBrowserAccess(async (req: Request) => {
  if (req.method !== 'POST') return json(req, 405, { error: 'Use POST.' });

  const url = Deno.env.get('SUPABASE_URL');
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY');
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (!url || !anonKey || !serviceKey) return json(req, 500, { error: 'The function is not configured.' });

  // 1. Who is calling?
  const authHeader = req.headers.get('Authorization') ?? '';
  if (!authHeader) return json(req, 401, { error: 'Log in again and retry.' });

  const asCaller = createClient(url, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false },
  });
  const { data: userData, error: userError } = await asCaller.auth.getUser();
  if (userError || !userData.user) return json(req, 401, { error: 'Log in again and retry.' });

  // 2. Validate the request body.
  let body: Record<string, unknown>;
  try {
    body = await req.json();
  } catch {
    return json(req, 400, { error: 'Send a JSON body.' });
  }
  const orgId = String(body.orgId ?? '');
  const candidateId = String(body.candidateId ?? '');
  if (!UUID.test(orgId) || !UUID.test(candidateId)) {
    return json(req, 400, { error: 'Send a valid organization and candidate id.' });
  }

  // 3. Authorize and record, AS THE CALLER. This is the whole security decision:
  //    the function refuses unless this organization has real grounds to read
  //    this resume, and it writes the access log in the same transaction.
  const { data: grant, error: grantError } = await asCaller.rpc('company_request_resume', {
    p_org: orgId,
    p_candidate: candidateId,
  });

  if (grantError) {
    // GZ001 messages are written for the person and safe to pass through.
    const message =
      grantError.code === 'GZ001'
        ? grantError.message
        : 'You are not allowed to open this resume.';
    return json(req, grantError.code === 'GZ001' ? 400 : 403, { error: message });
  }

  const { bucket, path, reason } = (grant ?? {}) as {
    bucket?: string;
    path?: string;
    reason?: string;
  };
  if (bucket !== 'resumes' || !path) {
    return json(req, 404, { error: 'That resume is no longer available.' });
  }

  // 4. Only now, with the access authorized and recorded, mint the link.
  const admin = createClient(url, serviceKey, { auth: { persistSession: false } });
  const signed = await admin.storage.from(bucket).createSignedUrl(path, LINK_SECONDS);
  if (signed.error || !signed.data?.signedUrl) {
    return json(req, 502, { error: 'We could not create a link to that file. Try again.' });
  }

  return json(req, 200, {
    url: signed.data.signedUrl,
    expiresInSeconds: LINK_SECONDS,
    reason,
  });
}));
