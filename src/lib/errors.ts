import { FunctionsHttpError, type PostgrestError } from '@supabase/supabase-js';

/** Messages raised by our own database rules (SQLSTATE GZ001) are written for students and safe to show. */
export function studentMessage(error: PostgrestError | null, fallback: string): string {
  return error && error.code === 'GZ001' ? error.message : fallback;
}


/** Turn an Edge Function failure into a message for the student. */
export async function functionMessage(err: unknown, fallback: string): Promise<{ text: string; status: number | null }> {
  if (err instanceof FunctionsHttpError) {
    const status = err.context.status;
    if (status === 404) return { text: 'This part of Hiriza isn’t switched on yet. Ask the administrator to deploy the interview functions.', status };
    try {
      const j = await err.context.json();
      if (j?.error) return { text: String(j.error), status };
    } catch { /* keep the fallback */ }
    return { text: fallback, status };
  }
  return { text: fallback, status: null };
}
