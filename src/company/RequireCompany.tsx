import type { ReactNode } from 'react';
import { Link, Navigate } from 'react-router-dom';
import { ROLE_HOME, useAuth } from '../auth/AuthProvider';
import { isBackendConfigured } from '../lib/supabase';
import { BackendNotConfigured } from '../components/ui';
import { SiteHeader } from '../components/SiteHeader';
import { CompanyProvider, useCompany } from './CompanyProvider';

/**
 * Route guards for the Company Side. These are a usability layer only: every
 * protected read and write is independently enforced by Row Level Security and
 * by SECURITY DEFINER functions that re-check organization membership.
 *
 * Two guards, because a work account has two legitimate states:
 *
 *   RequireWorkAccount  the account is a company account and may finish
 *                       onboarding. It can be 'pending', because registering
 *                       and submitting business verification has to be possible
 *                       before an administrator has approved anything.
 *
 *   RequireCompany      the account is active AND an active member of at least
 *                       one organization. This is what the real dashboard needs.
 */

function Shell({ children }: { children: ReactNode }) {
  return (
    <div className="min-h-screen bg-paper">
      <SiteHeader minimal />
      <main className="mx-auto max-w-3xl px-5 py-16">
        {children}
        <p className="mt-10 text-sm">
          <Link className="text-brand underline" to="/">
            Back to the home page
          </Link>
        </p>
      </main>
    </div>
  );
}

function Loading({ what }: { what: string }) {
  return (
    <Shell>
      <p className="text-muted" role="status">
        {what}
      </p>
    </Shell>
  );
}

function SuspendedNotice() {
  const { status, signOut } = useAuth();
  return (
    <Shell>
      <h1 className="text-2xl font-bold">This account is not available</h1>
      <p className="mt-3 max-w-xl text-muted">
        {status === 'suspended'
          ? 'This account has been suspended. Contact the Hiriza team if you think this is a mistake.'
          : 'This account has been deactivated.'}
      </p>
      <button className="btn-secondary mt-6" onClick={() => void signOut()}>
        Sign out
      </button>
    </Shell>
  );
}

/** Lets a company account through even while it is waiting for approval. */
export function RequireWorkAccount({ children }: { children: ReactNode }) {
  const { loading, session, role, status } = useAuth();

  if (!isBackendConfigured) {
    return (
      <Shell>
        <BackendNotConfigured />
      </Shell>
    );
  }
  if (loading) return <Loading what="Loading your account…" />;
  if (!session) return <Navigate to="/login" replace />;
  if (status === 'suspended' || status === 'deactivated') return <SuspendedNotice />;

  if (role !== 'company') {
    // Someone signed in with a personal account. Send them to their own home.
    return role ? <Navigate to={ROLE_HOME[role]} replace /> : <Loading what="Loading your account…" />;
  }

  return <CompanyProvider>{children}</CompanyProvider>;
}

/**
 * Requires an active account with an active organization membership. Anyone who
 * has not got there yet is sent to onboarding, which explains what is missing.
 */
function CompanyGate({ children }: { children: ReactNode }) {
  const { status } = useAuth();
  const { loading, organizations } = useCompany();

  if (loading) return <Loading what="Loading your workspace…" />;

  // No organization yet, or the account has not been activated by an
  // administrator: onboarding is the right place, and it says why.
  if (organizations.length === 0 || status !== 'active') {
    return <Navigate to="/company/onboarding" replace />;
  }
  return <>{children}</>;
}

export function RequireCompany({ children }: { children: ReactNode }) {
  return (
    <RequireWorkAccount>
      <CompanyGate>{children}</CompanyGate>
    </RequireWorkAccount>
  );
}

/**
 * Hides a whole page from a role that cannot use it. The matching server
 * function refuses the same caller, so this is purely about not showing someone
 * a screen full of errors.
 */
export function RequireCapability({
  capability,
  children,
}: {
  capability: Parameters<ReturnType<typeof useCompany>['can']>[0];
  children: ReactNode;
}) {
  const { can, role } = useCompany();
  if (!can(capability)) {
    return (
      <div className="rounded-2xl border border-line bg-card p-8 text-center">
        <h1 className="text-xl font-bold">You do not have access to this page</h1>
        <p className="mx-auto mt-3 max-w-md text-sm text-muted">
          Your role in this organization{role ? ` (${role.replace('_', ' ')})` : ''} does not include
          this area. Ask an owner or company admin if you need it.
        </p>
        <Link className="btn-secondary mt-6" to="/company">
          Back to the dashboard
        </Link>
      </div>
    );
  }
  return <>{children}</>;
}
