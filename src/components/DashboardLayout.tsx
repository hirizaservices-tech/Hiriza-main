import type { ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../auth/AuthProvider';
import { Logo } from './Logo';

export function DashboardLayout({ roleLabel, children }: { roleLabel: string; children: ReactNode }) {
  const { session, signOut } = useAuth();
  return (
    <div className="min-h-screen bg-mist">
      <header className="border-b border-line bg-paper">
        <div className="mx-auto flex h-16 max-w-6xl items-center justify-between px-5">
          <Link to="/" aria-label="Hiriza home"><Logo /></Link>
          <div className="flex items-center gap-4 text-sm">
            <span className="hidden text-muted sm:inline">{roleLabel}{session?.user.email ? `: ${session.user.email}` : ''}</span>
            <button className="btn-secondary" onClick={() => void signOut()}>Sign out</button>
          </div>
        </div>
      </header>
      <main className="mx-auto max-w-6xl px-5 py-10">{children}</main>
    </div>
  );
}
