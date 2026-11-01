import { createContext, useCallback, useContext, useEffect, useMemo, useState, type ReactNode } from 'react';
import type { Session } from '@supabase/supabase-js';
import { supabase } from '../lib/supabase';

export type AppRole = 'student' | 'interviewer' | 'company' | 'startup' | 'admin';
export type AccountStatus = 'active' | 'pending' | 'suspended' | 'deactivated';

interface AuthState {
  loading: boolean;
  session: Session | null;
  /** Loaded from the trusted user_roles table, never from client-supplied data. */
  role: AppRole | null;
  status: AccountStatus | null;
  signOut: () => Promise<void>;
  refresh: () => Promise<void>;
}

const AuthContext = createContext<AuthState | null>(null);

export const ROLE_HOME: Record<AppRole, string> = {
  student: '/student',
  interviewer: '/interviewer',
  company: '/company',
  startup: '/startup',
  admin: '/admin',
};

export function AuthProvider({ children }: { children: ReactNode }) {
  const [loading, setLoading] = useState(Boolean(supabase));
  const [session, setSession] = useState<Session | null>(null);
  const [role, setRole] = useState<AppRole | null>(null);
  const [status, setStatus] = useState<AccountStatus | null>(null);

  const loadIdentity = useCallback(async (s: Session | null) => {
    if (!supabase || !s) {
      setRole(null);
      setStatus(null);
      return;
    }
    const [roleRes, profileRes] = await Promise.all([
      supabase.from('user_roles').select('role').eq('user_id', s.user.id).maybeSingle(),
      supabase.from('profiles').select('account_status').eq('id', s.user.id).maybeSingle(),
    ]);
    setRole((roleRes.data?.role as AppRole | undefined) ?? null);
    setStatus((profileRes.data?.account_status as AccountStatus | undefined) ?? null);
  }, []);

  useEffect(() => {
    if (!supabase) return;
    let cancelled = false;
    supabase.auth.getSession().then(async ({ data }) => {
      if (cancelled) return;
      setSession(data.session);
      await loadIdentity(data.session);
      if (!cancelled) setLoading(false);
    });
    const { data: sub } = supabase.auth.onAuthStateChange((_event, next) => {
      setSession(next);
      // Defer so we never call the client inside the auth callback itself.
      setTimeout(() => {
        void loadIdentity(next);
      }, 0);
    });
    return () => {
      cancelled = true;
      sub.subscription.unsubscribe();
    };
  }, [loadIdentity]);

  const value = useMemo<AuthState>(
    () => ({
      loading,
      session,
      role,
      status,
      signOut: async () => {
        await supabase?.auth.signOut();
      },
      refresh: () => loadIdentity(session),
    }),
    [loading, session, role, status, loadIdentity],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside AuthProvider');
  return ctx;
}
