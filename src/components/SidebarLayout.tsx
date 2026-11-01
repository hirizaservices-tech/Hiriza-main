import { useState, type ReactNode } from 'react';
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

export function SidebarLayout({ nav, header, roleLabel }: Props) {
  const { signOut } = useAuth();
  const [open, setOpen] = useState(false);

  const links = (
    <nav aria-label={`${roleLabel} menu`} className="mt-6 flex flex-col gap-1">
      {nav.map((n) => (
        <NavLink
          key={n.to}
          to={n.to}
          end={n.end}
          onClick={() => setOpen(false)}
          className={({ isActive }) =>
            `flex items-center justify-between rounded-lg px-3 py-2.5 text-sm font-medium ${isActive ? 'bg-brand text-white' : 'text-ink hover:bg-mist'}`
          }
        >
          <span>{n.label}</span>
          {n.soon && <span className="rounded-full bg-amber-100 px-2 py-0.5 text-[11px] font-semibold text-ink">Soon</span>}
        </NavLink>
      ))}
    </nav>
  );

  const sidebarBody = (
    <div className="flex h-full flex-col">
      <div>{header}</div>
      {links}
      <div className="mt-auto pt-6">
        <button className="btn-secondary w-full" onClick={() => void signOut()}>Sign out</button>
      </div>
    </div>
  );

  return (
    <div className="min-h-screen bg-mist md:flex">
      {/* Phone and tablet: top bar with a menu button */}
      <div className="sticky top-0 z-30 flex h-14 items-center justify-between border-b border-line bg-paper px-4 md:hidden">
        <Link to="/" aria-label="Hiriza home"><Logo /></Link>
        <button className="btn-quiet" aria-expanded={open} aria-controls="sidebar-drawer" onClick={() => setOpen((v) => !v)}>
          {open ? 'Close' : 'Menu'}
        </button>
      </div>
      {open && (
        <div id="sidebar-drawer" className="fixed inset-x-0 bottom-0 top-14 z-20 overflow-y-auto border-b border-line bg-paper p-5 md:hidden">
          {sidebarBody}
        </div>
      )}

      {/* Desktop: fixed left sidebar */}
      <aside className="hidden w-64 shrink-0 border-r border-line bg-paper md:sticky md:top-0 md:block md:h-screen md:overflow-y-auto">
        <div className="flex h-full flex-col p-5">
          <Link to="/" aria-label="Hiriza home" className="mb-6 block"><Logo /></Link>
          {sidebarBody}
        </div>
      </aside>

      <main className="min-w-0 flex-1 px-5 py-8 md:px-10">
        <div className="mx-auto max-w-5xl"><Outlet /></div>
      </main>
    </div>
  );
}
