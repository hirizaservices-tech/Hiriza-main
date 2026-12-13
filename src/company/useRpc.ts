import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type SetStateAction } from 'react';
import type { PostgrestError } from '@supabase/supabase-js';
import { supabase } from '../lib/supabase';
import { functionMessage } from '../lib/errors';

export interface PreviewRpcHandler {
  query: (fn: string, args: Record<string, unknown>) => unknown;
  action: (
    fn: string,
    args: Record<string, unknown>,
  ) => Promise<{ ok: true; data: unknown } | { ok: false; message: string }>;
  /** Optional revision counter so useRpcQuery refreshes when local preview state mutates. */
  revision?: number;
  /** Optional sample direct table reads for CompanyProfile/JobEditor in DEV preview. */
  readTable?: (table: string, args?: Record<string, unknown>) => unknown;
  mutateTable?: (table: string, op: string, args?: Record<string, unknown>) => Promise<{ error: { message: string } | null; data?: unknown }>;
}

/**
 * Development-only context for /dev/company-preview. Always null in production
 * and on all normal routes so Supabase RPCs run unmodified.
 */
export const PreviewRpcContext = createContext<PreviewRpcHandler | null>(null);

export function usePreviewRpc(): PreviewRpcHandler | null {
  const ctx = useContext(PreviewRpcContext);
  return import.meta.env.DEV ? ctx : null;
}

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
const SUPABASE_CONNECTION_MESSAGE =
  'Cannot reach the Supabase project. Check that VITE_SUPABASE_URL points to the intended, reachable project and that its DNS is resolving.';

function isNetworkFailure(error: unknown): boolean {
  const message = error instanceof Error
    ? error.message
    : typeof error === 'string'
      ? error
      : error && typeof error === 'object' && 'message' in error
        ? String((error as { message?: unknown }).message ?? '')
        : '';
  return /failed to fetch|networkerror|network request failed|err_name_not_resolved|fetch failed|load failed/i.test(message);
}

export function rpcMessage(error: PostgrestError | null, fallback: string): string {
  if (!error) return fallback;
  if (isNetworkFailure(error.message)) return SUPABASE_CONNECTION_MESSAGE;
  if (error.code === 'GZ001') return error.message;
  // 42501 is "insufficient privilege": the server refused on authorization.
  if (error.code === '42501') return 'You do not have permission to do that.';
  return fallback;
}

interface RpcCacheEntry {
  data: unknown;
  expiresAt: number;
}

const rpcQueryCache = new Map<string, RpcCacheEntry>();
const rpcCacheGenerations = new Map<string, number>();

function bumpCacheGeneration(key: string): void {
  rpcCacheGenerations.set(key, (rpcCacheGenerations.get(key) ?? 0) + 1);
}

/** Invalidate one argument-specific RPC result, or every cached result for an RPC. */
export function invalidateRpcCache(fn: string, args?: Record<string, unknown>): void {
  if (args) {
    const key = `${fn}:${JSON.stringify(args)}`;
    bumpCacheGeneration(`key:${key}`);
    rpcQueryCache.delete(key);
    return;
  }
  bumpCacheGeneration(`fn:${fn}`);
  for (const key of rpcQueryCache.keys()) {
    if (key.startsWith(`${fn}:`)) rpcQueryCache.delete(key);
  }
}

interface QueryState<T> {
  data: T | null;
  /** Updates current query data immediately; cache-aware when caching is enabled. */
  setData: (value: SetStateAction<T | null>) => void;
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
  options: { fallbackError?: string; skip?: boolean; cacheTtlMs?: number } = {},
): QueryState<T> {
  const preview = usePreviewRpc();
  const { fallbackError = 'We could not load this. Try again in a moment.', skip = false, cacheTtlMs = 0 } = options;
  const [data, setDataState] = useState<T | null>(null);
  const dataRef = useRef<T | null>(null);
  dataRef.current = data;
  const [loading, setLoading] = useState(!skip && Boolean(fn));
  const [error, setError] = useState<string | null>(null);
  const [tick, setTick] = useState(0);

  // Compared by value so callers do not have to memoise their filters.
  const argsKey = JSON.stringify(args ?? {});
  const cacheKey = fn ? `${fn}:${argsKey}` : '';

  // Guards against a slow response from a previous filter overwriting a newer one.
  const requestId = useRef(0);

  useEffect(() => {
    if (!fn || skip) {
      setLoading(false);
      return;
    }
    if (preview) {
      try {
        const result = preview.query(fn, JSON.parse(argsKey) as Record<string, unknown>);
        const value = (result ?? null) as T | null;
        dataRef.current = value;
        setDataState(value);
        setError(null);
      } catch (err) {
        setError(err instanceof Error ? err.message : fallbackError);
        dataRef.current = null;
        setDataState(null);
      }
      setLoading(false);
      return;
    }
    if (!supabase) {
      setError('The backend is not connected.');
      setLoading(false);
      return;
    }
    if (cacheTtlMs > 0 && tick === 0) {
      const cached = rpcQueryCache.get(cacheKey);
      if (cached && cached.expiresAt > Date.now()) {
        dataRef.current = cached.data as T | null;
        setDataState(dataRef.current);
        setError(null);
        setLoading(false);
        return;
      }
      if (cached) rpcQueryCache.delete(cacheKey);
    }

    const id = ++requestId.current;
    const keyGeneration = rpcCacheGenerations.get(`key:${cacheKey}`) ?? 0;
    const functionGeneration = rpcCacheGenerations.get(`fn:${fn}`) ?? 0;
    setLoading(true);
    setError(null);
    void Promise.resolve(
      supabase.rpc(fn, JSON.parse(argsKey) as Record<string, unknown>),
    ).then(({ data: result, error: err }) => {
        if (id !== requestId.current) return; // a newer request has started
        if (err) {
          setError(rpcMessage(err, fallbackError));
          dataRef.current = null;
          setDataState(null);
          rpcQueryCache.delete(cacheKey);
        } else {
          const value = (result ?? null) as T | null;
          dataRef.current = value;
          setDataState(value);
          if (
            cacheTtlMs > 0
            && value !== null
            && keyGeneration === (rpcCacheGenerations.get(`key:${cacheKey}`) ?? 0)
            && functionGeneration === (rpcCacheGenerations.get(`fn:${fn}`) ?? 0)
          ) {
            rpcQueryCache.set(cacheKey, { data: value, expiresAt: Date.now() + cacheTtlMs });
          }
        }
        setLoading(false);
      })
      .catch((caught: unknown) => {
        if (id !== requestId.current) return;
        setError(isNetworkFailure(caught) ? SUPABASE_CONNECTION_MESSAGE : fallbackError);
        dataRef.current = null;
        setDataState(null);
        rpcQueryCache.delete(cacheKey);
        setLoading(false);
      });
    return () => {
      if (requestId.current === id) requestId.current += 1;
    };
  }, [fn, argsKey, cacheKey, skip, tick, fallbackError, cacheTtlMs, preview, preview?.revision]);

  const setCachedData = useCallback((value: SetStateAction<T | null>) => {
    // An optimistic write supersedes any read that began before it.
    requestId.current += 1;
    if (cacheKey) bumpCacheGeneration(`key:${cacheKey}`);
    const next = typeof value === 'function'
      ? (value as (current: T | null) => T | null)(dataRef.current)
      : value;
    dataRef.current = next;
    setDataState(next);
    if (cacheTtlMs > 0 && cacheKey) {
      if (next === null) rpcQueryCache.delete(cacheKey);
      else rpcQueryCache.set(cacheKey, { data: next, expiresAt: Date.now() + cacheTtlMs });
    }
  }, [cacheKey, cacheTtlMs]);

  const reload = useCallback(() => setTick((t) => t + 1), []);

  return useMemo(() => ({ data, setData: setCachedData, loading, error, reload }),
    [data, setCachedData, loading, error, reload]);
}

/**
 * Runs an RPC on demand, for buttons and form submissions. Returns `ok` so the
 * caller can decide what to do next, and never throws.
 */
export function useRpcAction() {
  const preview = usePreviewRpc();
  const pending = useRef(0);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  const run = useCallback(
    async <T = unknown>(
      fn: string,
      args: Record<string, unknown> = {},
      fallbackError = 'That did not work. Try again.',
    ): Promise<{ ok: true; data: T } | { ok: false; message: string }> => {
      if (preview) {
        pending.current += 1;
        setBusy(true);
        setError(null);
        try {
          const res = await preview.action(fn, args);
          if (!res.ok) setError(res.message);
          return res as { ok: true; data: T } | { ok: false; message: string };
        } finally {
          pending.current = Math.max(0, pending.current - 1);
          setBusy(pending.current > 0);
        }
      }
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
      } catch (caught: unknown) {
        const message = isNetworkFailure(caught) ? SUPABASE_CONNECTION_MESSAGE : fallbackError;
        setError(message);
        return { ok: false, message };
      } finally {
        pending.current = Math.max(0, pending.current - 1);
        setBusy(pending.current > 0);
      }
    },
    [preview],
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
