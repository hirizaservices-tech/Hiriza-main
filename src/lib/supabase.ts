import { createClient } from '@supabase/supabase-js';

const url = import.meta.env.VITE_SUPABASE_URL as string | undefined;
const anonKey = import.meta.env.VITE_SUPABASE_ANON_KEY as string | undefined;

/** True only when real project values are present. No fake backend is ever substituted. */
export const isBackendConfigured = Boolean(url && anonKey && !url.includes('YOUR-PROJECT'));

export const phoneOtpEnabled = import.meta.env.VITE_ENABLE_PHONE_OTP === 'true';

export const supabase = isBackendConfigured ? createClient(url!, anonKey!) : null;
