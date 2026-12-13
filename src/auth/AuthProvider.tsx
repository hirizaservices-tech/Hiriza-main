import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';
import type { Session } from '@supabase/supabase-js';
import { supabase } from '../lib/supabase';
import type { AccountKind, AccountStatus, AppRole } from '../types/domain';

export type { AppRole, AccountStatus, AccountKind };

export interface AuthState {
  loading: boolean;
  session: Session | null;
  /** Loaded from the trusted user_roles table, never from client-supplied data. */
  role: AppRole | null;
  status: AccountStatus | null;
  /**
   * Whether this account registered as a personal or a work account. Recorded at
   * signup for reporting and for routing after login. It grants nothing: a work
   * account's privileges come from verified organization membership.
   */
  accountKind: AccountKind | null;
  fullName: string | null;
  email: string | null;
  signOut: () => Promise<void>;
  refresh: () => Promise<void>;
}

export const AuthContext = createContext<AuthState | null>(null);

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
  const [accountKind, setAccountKind] = useState<AccountKind | null>(null);
  const [fullName, setFullName] = useState<string | null>(null);
  // Whose role/status the state above currently describes. Until it matches the
  // signed-in user, the identity is still loading (see `loading` below).
  const [identityFor, setIdentityFor] = useState<string | null>(null);
  // Every loadIdentity call gets a number; only the newest one may write state, so a
  // slow response for a previous session can never overwrite the current user's role.
  const identityRequest = useRef(0);

  const loadIdentity = useCallback(async (s: Session | null) => {
    const request = ++identityRequest.current;
    if (!supabase || !s) {
      setRole(null);
      setStatus(null);
      setAccountKind(null);
      setFullName(null);
      setIdentityFor(null);
      return;
    }
    const [roleRes, profileRes] = await Promise.all([
      supabase.from('user_roles').select('role').eq('user_id', s.user.id).maybeSingle(),
      supabase
        .from('profiles')
        .select('account_status, account_kind, full_name')
        .eq('id', s.user.id)
        .maybeSingle(),
    ]);
    if (request !== identityRequest.current) return; // superseded by a newer sign-in/out
    setRole((roleRes.data?.role as AppRole | undefined) ?? null);
    setStatus((profileRes.data?.account_status as AccountStatus | undefined) ?? null);
    setAccountKind((profileRes.data?.account_kind as AccountKind | undefined) ?? null);
    setFullName((profileRes.data?.full_name as string | null | undefined) ?? null);
    setIdentityFor(s.user.id);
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

  // A new sign-in sets the session before its role has been read. Report that as
  // loading, rather than as "signed in with no role", so guards do not briefly show the
  // "account isn't active" screen or route on a missing role. A token refresh for the
  // same user keeps the identity it already has and does not flash a loading state.
  const identityPending = Boolean(session) && identityFor !== session?.user.id;

  const value = useMemo<AuthState>(
    () => ({
      loading: loading || identityPending,
      session,
      role,
      status,
      accountKind,
      fullName,
      email: session?.user.email ?? null,
      signOut: async () => {
        await supabase?.auth.signOut();
      },
      refresh: () => loadIdentity(session),
    }),
    [loading, identityPending, session, role, status, accountKind, fullName, loadIdentity],
  );

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthState {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error('useAuth must be used inside AuthProvider');
  return ctx;
}
