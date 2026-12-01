import { createClient } from '@supabase/supabase-js';
import { describeConfigProblem, resolveSupabaseConfig } from './supabaseConfig';

const config = resolveSupabaseConfig({
  VITE_SUPABASE_URL: import.meta.env.VITE_SUPABASE_URL as string | undefined,
  VITE_SUPABASE_ANON_KEY: import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined,
});

if (!config.configured && import.meta.env.DEV && import.meta.env.MODE !== 'test') {
  // Developer hint only. The UI already shows its "backend not configured" state.
  console.warn(`[hiriza] Supabase is not configured: ${describeConfigProblem(config.reason)}`);
}

/** True only when real project values are present. No fake backend is ever substituted. */
export const isBackendConfigured = config.configured;

export const phoneOtpEnabled = import.meta.env.VITE_ENABLE_PHONE_OTP === 'true';

export const supabase = config.configured ? createClient(config.url, config.anonKey) : null;

/** Project URL, used when an administrator turns on the scheduled background jobs. */
export const supabaseProjectUrl = config.configured ? config.url : null;
