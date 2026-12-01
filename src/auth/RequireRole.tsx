import type { ReactNode } from 'react';
import { Link, Navigate } from 'react-router-dom';
import { ROLE_HOME, useAuth, type AppRole } from './AuthProvider';
import { isBackendConfigured } from '../lib/supabase';
import { BackendNotConfigured } from '../components/ui';
import { SiteHeader } from '../components/SiteHeader';

/**
 * Route guard. This is a usability layer only: every protected read or write is
 * independently enforced by Row Level Security and database functions.
 */
export function RequireRole({ allow, children, loginPath = '/login' }: { allow: AppRole; children: ReactNode; loginPath?: string }) {
  const { loading, session, role, status, signOut } = useAuth();

  if (!isBackendConfigured) {
    return (
      <Shell>
        <BackendNotConfigured />
      </Shell>
    );
  }
  if (loading) return <Shell><p className="text-muted" role="status">Loading your account…</p></Shell>;
  if (!session) return <Navigate to={loginPath} replace />;

  if (!role || status !== 'active') {
    return (
      <Shell>
        <h1 className="text-2xl font-bold">Your account isn’t active yet</h1>
        <p className="mt-3 max-w-xl text-muted">
          {status === 'suspended' || status === 'deactivated'
            ? 'This account has been suspended or deactivated. Contact the Hiriza team if you think this is a mistake.'
            : 'Your account is waiting for approval or doesn’t have a role assigned yet. You’ll be able to continue once an administrator has activated it.'}
        </p>
        <button className="btn-secondary mt-6" onClick={() => void signOut()}>Sign out</button>
      </Shell>
    );
  }
  if (role !== allow) return <Navigate to={ROLE_HOME[role]} replace />;
  return <>{children}</>;
}

function Shell({ children }: { children: ReactNode }) {
  return (
    <div className="min-h-screen bg-paper">
      <SiteHeader minimal />
      <main className="mx-auto max-w-3xl px-5 py-16">
        {children}
        <p className="mt-10 text-sm"><Link className="text-brand underline" to="/">Back to the home page</Link></p>
      </main>
    </div>
  );
}
