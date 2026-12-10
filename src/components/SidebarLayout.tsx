import { useEffect, useState, type ReactNode } from 'react';
import { Link, NavLink, Outlet } from 'react-router-dom';
import type { NavItem } from '../config/nav';
import { useAuth } from '../auth/AuthProvider';
import { Logo } from './Logo';

interface Props {
  nav: NavItem[];
  /** Top of the sidebar: the student's picture and name, or the admin title. */
  header: ReactNode;
  roleLabel: string;
}

function navIcon(to: string): ReactNode {
  const cls = 'h-4 w-4 shrink-0';
  const props = { className: cls, viewBox: '0 0 24 24', fill: 'none', stroke: 'currentColor', strokeWidth: 2, strokeLinecap: 'round' as const, strokeLinejoin: 'round' as const, 'aria-hidden': true as const };

  if (to === '/student' || to === '/admin') {
    return <svg {...props}><rect x="3" y="3" width="7" height="9" rx="1.5" /><rect x="14" y="3" width="7" height="5" rx="1.5" /><rect x="14" y="12" width="7" height="9" rx="1.5" /><rect x="3" y="16" width="7" height="5" rx="1.5" /></svg>;
  }
  if (to.includes('profile') || to.includes('accounts')) {
    return <svg {...props}><circle cx="12" cy="8" r="4" /><path d="M4 20c0-3.5 3.6-6 8-6s8 2.5 8 6" /></svg>;
  }
  if (to.includes('jobs')) {
    return <svg {...props}><rect x="2" y="7" width="20" height="14" rx="2" /><path d="M16 7V5a2 2 0 0 0-2-2h-4a2 2 0 0 0-2 2v2" /></svg>;
  }
  if (to.includes('applications')) {
    return <svg {...props}><path d="M9 5H7a2 2 0 0 0-2 2v12a2 2 0 0 0 2 2h10a2 2 0 0 0 2-2V7a2 2 0 0 0-2-2h-2" /><rect x="9" y="3" width="6" height="4" rx="1" /><path d="m9 14 2 2 4-4" /></svg>;
  }
  if (to.includes('interviews') || to.includes('interview')) {
    return <svg {...props}><rect x="3" y="4" width="18" height="18" rx="2" /><path d="M16 2v4M8 2v4M3 10h18" /></svg>;
  }
  if (to.includes('messages')) {
    return <svg {...props}><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z" /></svg>;
  }
  if (to.includes('assessment') || to.includes('question-bank')) {
    return <svg {...props}><path d="M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z" /><path d="M14 2v6h6M9 15l2 2 4-4" /></svg>;
  }
  if (to.includes('scores')) {
    return <svg {...props}><path d="M3 3v18h18" /><path d="m7 14 4-4 4 3 5-6" /></svg>;
  }
  if (to.includes('companies')) {
    return <svg {...props}><path d="M3 21h18M5 21V7l7-4 7 4v14M9 21v-4h6v4" /></svg>;
  }
  if (to.includes('settings')) {
    return <svg {...props}><circle cx="12" cy="12" r="3" /><path d="M19.4 15a1.65 1.65 0 0 0 .33 1.82l.06.06a2 2 0 1 1-2.83 2.83l-.06-.06a1.65 1.65 0 0 0-1.82-.33 1.65 1.65 0 0 0-1 1.51V21a2 2 0 0 1-4 0v-.09A1.65 1.65 0 0 0 9 19.4a1.65 1.65 0 0 0-1.82.33l-.06.06a2 2 0 1 1-2.83-2.83l.06-.06a1.65 1.65 0 0 0 .33-1.82 1.65 1.65 0 0 0-1.51-1H3a2 2 0 0 1 0-4h.09A1.65 1.65 0 0 0 4.6 9a1.65 1.65 0 0 0-.33-1.82l-.06-.06a2 2 0 1 1 2.83-2.83l.06.06a1.65 1.65 0 0 0 1.82.33H9a1.65 1.65 0 0 0 1-1.51V3a2 2 0 0 1 4 0v.09a1.65 1.65 0 0 0 1 1.51 1.65 1.65 0 0 0 1.82-.33l.06-.06a2 2 0 1 1 2.83 2.83l-.06.06a1.65 1.65 0 0 0-.33 1.82V9a1.65 1.65 0 0 0 1.51 1H21a2 2 0 0 1 0 4h-.09a1.65 1.65 0 0 0-1.51 1z" /></svg>;
  }
  if (to.includes('api-keys')) {
    return <svg {...props}><path d="m21 2-2 2m-7.61 7.61a5.5 5.5 0 1 1-7.778 7.778 5.5 5.5 0 0 1 7.777-7.777zm0 0L15.5 7.5m0 0 3 3L22 7l-3-3m-3.5 3.5L19 4" /></svg>;
  }
  if (to.includes('audit')) {
    return <svg {...props}><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z" /></svg>;
  }
  return <svg {...props}><circle cx="12" cy="12" r="4" /></svg>;
}

export function SidebarLayout({ nav, header, roleLabel }: Props) {
  const { signOut } = useAuth();
  const [open, setOpen] = useState(false);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false); };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open]);

  const links = (
    <nav aria-label={`${roleLabel} menu`} className="wsidebar-section">
      <p className="wsidebar-label">{roleLabel} workspace</p>
      <div className="flex flex-col gap-0.5">
        {nav.map((n) => (
          <NavLink
            key={n.to}
            to={n.to}
            end={n.end}
            onClick={() => setOpen(false)}
            className="wnav-link"
          >
            <span className="wnav-icon">{navIcon(n.to)}</span>
            <span className="min-w-0 flex-1 truncate">{n.label}</span>
            {n.soon && <span className="chip chip-neutral">Soon</span>}
          </NavLink>
        ))}
      </div>
    </nav>
  );

  const sidebarBody = (
    <div className="flex h-full flex-col">
      <Link to="/" aria-label="Hiriza home" className="mb-4 hidden lg:block"><Logo /></Link>
      <div>{header}</div>
      {links}
      <div className="mt-auto pt-4">
        <button className="btn-secondary btn-sm w-full" onClick={() => void signOut()}>Sign out</button>
      </div>
    </div>
  );

  return (
    <div className="workspace">
      {/* Phone and tablet: top bar with a menu button */}
      <div className="sticky top-0 z-40 flex h-14 items-center justify-between border-b border-line bg-paper px-4 lg:hidden">
        <Link to="/" aria-label="Hiriza home"><Logo /></Link>
        <button
          type="button"
          className="btn-secondary btn-sm"
          aria-expanded={open}
          aria-controls="sidebar-drawer"
          onClick={() => setOpen((v) => !v)}
        >
          {open ? 'Close' : 'Menu'}
        </button>
      </div>
      {open && (
        <div id="sidebar-drawer" className="fixed inset-x-0 bottom-0 top-14 z-30 overflow-y-auto border-b border-line bg-paper p-4 lg:hidden">
          {sidebarBody}
        </div>
      )}

      <div className="workspace-grid">
        <aside className="wsidebar hidden lg:flex">{sidebarBody}</aside>
        <main className="workspace-main">
          <div className="workspace-inner"><Outlet /></div>
        </main>
      </div>
    </div>
  );
}
