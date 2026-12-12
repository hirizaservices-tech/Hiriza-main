// Wraps a browser-called Edge Function so that only the HIRIZA site may call it.
// See access.ts for the rules. The decision is made once per request and stamped on
// every response the handler returns, including errors and preflight replies.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { allowedOrigins, decideCors } from './access.ts';

function serviceClient() {
  const url = Deno.env.get('SUPABASE_URL');
  const key = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  return url && key ? createClient(url, key, { auth: { persistSession: false } }) : null;
}

export function withBrowserAccess(handler: (req: Request) => Promise<Response>) {
  return async (req: Request): Promise<Response> => {
    const origin = req.headers.get('Origin');
    const allowed = origin ? await allowedOrigins(Deno.env.get('HIRIZA_APP_URL'), serviceClient()) : [];
    const decision = decideCors(origin, allowed);
    if (!decision.allowed) {
      return new Response(JSON.stringify({ error: 'Origin not allowed.' }), {
        status: 403,
        headers: { ...decision.headers, 'Content-Type': 'application/json' },
      });
    }
    if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: decision.headers });

    let res: Response;
    try {
      res = await handler(req);
    } catch (err) {
      console.error('Unhandled error', err instanceof Error ? err.message : String(err));
      res = new Response(JSON.stringify({ error: 'Something went wrong. Try again.' }), {
        status: 500,
        headers: { 'Content-Type': 'application/json' },
      });
    }
    const headers = new Headers(res.headers);
    headers.delete('Access-Control-Allow-Origin');
    for (const [k, v] of Object.entries(decision.headers)) headers.set(k, v);
    return new Response(res.body, { status: res.status, statusText: res.statusText, headers });
  };
}
