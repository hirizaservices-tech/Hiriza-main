import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import type { PostgrestError } from '@supabase/supabase-js';
import { supabase } from '../lib/supabase';
import { functionMessage } from '../lib/errors';

/**
 * Small data layer over the Supabase RPC calls the Company Side uses.
 *
 * Two jobs:
 *   1. Give every screen the same loading / empty / error behaviour, so a page
 *      never renders half-loaded data and never silently swallows a failure.
 *   2. Turn a database error into something worth reading. Our own functions
 *      raise SQLSTATE GZ001 with a message written for the person; anything
 *      else is an internal failure and gets a neutral sentence instead of a
 *      Postgres string.
 */

/** Messages our functions raise deliberately are safe and useful to show. */
export function rpcMessage(error: PostgrestError | null, fallback: string): string {
  if (!error) return fallback;
  if (error.code === 'GZ001') return error.message;
  // 42501 is "insufficient privilege": the server refused on authorization.
  if (error.code === '42501') return 'You do not have permission to do that.';
  return fallback;
}

interface QueryState<T> {
  data: T | null;
  loading: boolean;
  error: string | null;
  /** Re-runs the call. Safe to pass straight to a retry button. */
  reload: () => void;
}

/**
 * Runs an RPC and keeps its result. `args` is compared by value, so a screen
 * can pass filter state directly without causing a render loop.
 */
export function useRpcQuery<T>(
  fn: string | null,
  args: Record<string, unknown> = {},
  options: { fallbackError?: string; skip?: boolean } = {},
): QueryState<T> {
  const { fallbackError = 'We could not load this. Try again in a moment.', skip = false } = options;
  const [data, setData] = useState<T | null>(null);
  const [loading, setLoading] = useState(!skip && Boolean(fn));
  const [error, setError] = useState<string | null>(null);
  const [tick, setTick] = useState(0);

  // Compared by value so callers do not have to memoise their filters.
  const argsKey = JSON.stringify(args ?? {});

  // Guards against a slow response from a previous filter overwriting a newer one.
  const requestId = useRef(0);

  useEffect(() => {
    if (!fn || skip) {
      setLoading(false);
      return;
    }
    if (!supabase) {
      setError('The backend is not connected.');
      setLoading(false);
      return;
    }
    const id = ++requestId.current;
    setLoading(true);
    setError(null);
    void Promise.resolve(
      supabase.rpc(fn, JSON.parse(argsKey) as Record<string, unknown>),
    ).then(({ data: result, error: err }) => {
        if (id !== requestId.current) return; // a newer request has started
        if (err) {
          setError(rpcMessage(err, fallbackError));
          setData(null);
        } else {
          setData((result ?? null) as T | null);
        }
        setLoading(false);
      })
      .catch(() => {
        if (id !== requestId.current) return;
        setError(fallbackError);
        setData(null);
        setLoading(false);
      });
    return () => {
      if (requestId.current === id) requestId.current += 1;
    };
  }, [fn, argsKey, skip, tick, fallbackError]);

  const reload = useCallback(() => setTick((t) => t + 1), []);

  return useMemo(() => ({ data, loading, error, reload }), [data, loading, error, reload]);
}

/**
 * Runs an RPC on demand, for buttons and form submissions. Returns `ok` so the
 * caller can decide what to do next, and never throws.
 */
export function useRpcAction() {
  const pending = useRef(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const run = useCallback(
    async <T = unknown>(
      fn: string,
      args: Record<string, unknown> = {},
      fallbackError = 'That did not work. Try again.',
    ): Promise<{ ok: true; data: T } | { ok: false; message: string }> => {
      if (!supabase) return { ok: false, message: 'The backend is not connected.' };
      pending.current += 1;
      setBusy(true);
      setError(null);
      try {
        const { data, error: err } = await supabase.rpc(fn, args);
        if (err) {
          const message = rpcMessage(err, fallbackError);
          setError(message);
          return { ok: false, message };
        }
        return { ok: true, data: data as T };
      } catch {
        setError(fallbackError);
        return { ok: false, message: fallbackError };
      } finally {
        pending.current = Math.max(0, pending.current - 1);
        setBusy(pending.current > 0);
      }
    },
    [],
  );

  return { run, busy, error, clearError: useCallback(() => setError(null), []) };
}

/**
 * A signed URL for a file in a private bucket. Storage policies decide whether
 * the object can be read at all; this only asks for a short-lived link.
 */
export async function signedUrl(
  bucket: string,
  path: string,
  seconds = 300,
): Promise<string | null> {
  if (!supabase) return null;
  try {
    const { data, error } = await supabase.storage.from(bucket).createSignedUrl(path, seconds);
    if (error) return null;
    return data?.signedUrl ?? null;
  } catch {
    return null;
  }
}

/**
 * Company resume reads always go through the audited company-resume-url Edge Function:
 * since migration 0029 there is no direct Storage read path for employers, so there is
 * nothing to switch off (the former VITE_USE_RESUME_FUNCTION flag only broke resumes).
 */

/**
 * Opens a candidate's resume.
 *
 * company_request_resume() is what decides whether this is allowed, and it
 * writes the document_access_log row before any URL exists. So an access that is
 * refused is never logged as a success, and an access that happens is always
 * logged where the CANDIDATE can see it. That ordering is the point.
 */
export async function openResume(
  orgId: string,
  candidateId: string,
): Promise<{ ok: true; url: string } | { ok: false; message: string }> {
  if (!supabase) return { ok: false, message: 'The backend is not connected.' };

  try {
    const { data, error } = await supabase.functions.invoke('company-resume-url', {
      body: { orgId, candidateId },
    });
    if (error) {
      const fallback = await functionMessage(error, 'We could not open that resume.');
      return { ok: false, message: fallback.text };
    }
    const url = (data as { url?: string } | null)?.url;
    if (!url) return { ok: false, message: 'That resume is no longer available.' };
    return { ok: true, url };
  } catch {
    return { ok: false, message: 'We could not open that resume. Check your connection and try again.' };
  }
}
