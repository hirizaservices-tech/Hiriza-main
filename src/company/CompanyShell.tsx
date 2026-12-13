import { useEffect, useRef, useState, type ReactNode } from 'react';
import { Link, NavLink, Outlet, useLocation } from 'react-router-dom';
import { useAuth } from '../auth/AuthProvider';
import { Logo } from '../components/Logo';
import { useCompany } from './CompanyProvider';
import { useRpcAction, useRpcQuery, signedUrl } from './useRpc';
import {
  Avatar,
  BackToTop,
  Chip,
  IconBell,
  IconBriefcase,
  IconBuilding,
  IconCog,
  IconGrid,
  IconShield,
  IconUsers,
  VerificationChip,
  initialsOf,
  relativeTime,
} from './components/kit';
import type { Capability } from '../lib/permissions';
import type { CompanyDashboard, NotificationRow } from '../types/domain';
import { ORG_ROLE_LABEL } from '../types/domain';

interface NavEntry {
  to: string;
  label: string;
  icon: () => ReactNode;
  end?: boolean;
  /** Hidden when the role does not hold this capability. */
  capability?: Capability;
  /** Small count badge, taken from the dashboard figures. */
  count?: number;
}

export default function CompanyShell() {
  const { signOut, email, fullName } = useAuth();
  const { org, organizations, role, basePath, can, switchOrg, isVerified } = useCompany();
  const location = useLocation();
  const [menuOpen, setMenuOpen] = useState(false);
  const [switcherOpen, setSwitcherOpen] = useState(false);
  const [logoUrl, setLogoUrl] = useState<string | null>(null);
  const switcherRef = useRef<HTMLDivElement>(null);

  // Dashboard figures double as the sidebar counts, so there is only one call.
  const dash = useRpcQuery<CompanyDashboard>('company_dashboard', { p_org: org?.org_id }, {
    skip: !org,
  });

  useEffect(() => {
    setMenuOpen(false);
    setSwitcherOpen(false);
  }, [location.pathname]);

  useEffect(() => {
    if (!menuOpen && !switcherOpen) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        setMenuOpen(false);
        setSwitcherOpen(false);
      }
    };
    const onClick = (e: MouseEvent) => {
      if (switcherOpen && switcherRef.current && !switcherRef.current.contains(e.target as Node)) {
        setSwitcherOpen(false);
      }
    };
    document.addEventListener('keydown', onKey);
    document.addEventListener('mousedown', onClick);
    return () => {
      document.removeEventListener('keydown', onKey);
      document.removeEventListener('mousedown', onClick);
    };
  }, [menuOpen, switcherOpen]);

  useEffect(() => {
    let cancelled = false;
    if (!org?.logo_path) {
      setLogoUrl(null);
      return;
    }
    void signedUrl('org-logos', org.logo_path, 3600).then((url) => {
      if (!cancelled) setLogoUrl(url);
    });
    return () => {
      cancelled = true;
    };
  }, [org?.logo_path]);

  const d = dash.data;
  const nav: NavEntry[] = [
    { to: basePath, label: 'Dashboard', icon: IconGrid, end: true },
    {
      to: `${basePath}/jobs`,
      label: 'Jobs',
      icon: IconBriefcase,
      capability: 'analytics.view',
      count: d?.jobs.published,
    },
    {
      to: `${basePath}/applicants`,
      label: 'Applicants',
      icon: IconUsers,
      capability: 'applicant.view',
      count: d?.applications?.new,
    },
  ];

  const orgNav: NavEntry[] = [
    { to: `${basePath}/profile`, label: 'Company profile', icon: IconBuilding },
    {
      to: `${basePath}/team`,
      label: 'Team',
      icon: IconUsers,
      capability: 'org.members',
      count: d?.team?.pending_invitations,
    },
    { to: `${basePath}/settings`, label: 'Settings', icon: IconCog },
  ];

  const visible = (entries: NavEntry[]) => entries.filter((e) => !e.capability || can(e.capability));

  const sidebar = (
    <div className="flex h-full flex-col">
      <Link to="/" aria-label="Hiriza home" className="mb-3 block px-1.5">
        <Logo />
      </Link>

      {/* Organization switcher */}
      <div className="relative px-0.5" ref={switcherRef}>
        <button
          className="org-switch"
          aria-expanded={switcherOpen}
          aria-haspopup="listbox"
          onClick={() => setSwitcherOpen((v) => !v)}
          disabled={organizations.length <= 1}
        >
          <span className="org-logo">
            {logoUrl ? <img src={logoUrl} alt="" width={34} height={34} decoding="async" /> : initialsOf(org?.name, 'H')}
          </span>
          <span className="min-w-0 flex-1">
            <span className="block truncate text-sm font-bold">{org?.name ?? 'No organization'}</span>
            <span className="muted-sm block truncate">{role ? ORG_ROLE_LABEL[role] : ''}</span>
          </span>
          {organizations.length > 1 && (
            <span className="muted-sm" aria-hidden="true">
              ⌄
            </span>
          )}
        </button>
        {switcherOpen && organizations.length > 1 && (
          <ul
            className="card popover-in absolute inset-x-0.5 z-20 mt-1 overflow-hidden p-1"
            role="listbox"
            aria-label="Switch organization"
          >
            {organizations.map((o) => (
              <li key={o.org_id}>
                <button
                  role="option"
                  aria-selected={o.org_id === org?.org_id}
                  className="flex w-full items-center gap-2 rounded-lg px-2 py-2 text-left text-sm hover:bg-mist"
                  onClick={() => {
                    switchOrg(o.org_id);
                    setSwitcherOpen(false);
                  }}
                >
                  <span className="org-logo" style={{ width: '1.6rem', height: '1.6rem', fontSize: '.65rem' }}>
                    {initialsOf(o.name, 'H')}
                  </span>
                  <span className="min-w-0 flex-1 truncate">{o.name}</span>
                  {o.verification_status !== 'verified' && <Chip tone="warn">Pending</Chip>}
                </button>
              </li>
            ))}
          </ul>
        )}
      </div>

      {!isVerified && (
        <Link to={`${basePath}/profile`} className="mt-2 block">
          <div className="banner banner-warn" style={{ padding: '.6rem .7rem', fontSize: '.78rem' }}>
            <span className="banner-grow">
              <strong className="block">Not verified yet</strong>
              You cannot publish jobs or search candidates until Hiriza approves your business.
            </span>
          </div>
        </Link>
      )}

      <nav aria-label="Recruitment" className="wsidebar-section">
        <p className="wsidebar-label">Recruitment</p>
        <div className="flex flex-col gap-0.5">
          {visible(nav).map((n) => (
            <NavLink key={n.to} to={n.to} end={n.end} className="wnav-link">
              <span className="wnav-icon">{n.icon()}</span>
              <span className="min-w-0 flex-1 truncate">{n.label}</span>
              {typeof n.count === 'number' && n.count > 0 && (
                <span className="wnav-count">{n.count > 99 ? '99+' : n.count}</span>
              )}
            </NavLink>
          ))}
        </div>
      </nav>

      <nav aria-label="Organization" className="wsidebar-section">
        <p className="wsidebar-label">Organization</p>
        <div className="flex flex-col gap-0.5">
          {visible(orgNav).map((n) => (
            <NavLink key={n.to} to={n.to} className="wnav-link">
              <span className="wnav-icon">{n.icon()}</span>
              <span className="min-w-0 flex-1 truncate">{n.label}</span>
              {typeof n.count === 'number' && n.count > 0 && <span className="wnav-count">{n.count}</span>}
            </NavLink>
          ))}
        </div>
      </nav>

      <div className="mt-auto pt-4">
        <div className="rounded-xl bg-mist p-2.5">
          <div className="row">
            <Avatar name={fullName ?? email} size={30} />
            <span className="min-w-0 flex-1">
              <span className="block truncate text-xs font-semibold">{fullName || 'Your account'}</span>
              <span className="muted-sm block truncate" style={{ fontSize: '.68rem' }}>
                {email}
              </span>
            </span>
          </div>
          <button className="btn-secondary btn-sm mt-2 w-full" onClick={() => void signOut()}>
            Sign out
          </button>
          <div className="mt-2.5 flex items-center justify-between px-0.5 text-xs text-muted">
            <Link to="/employer-terms" className="hover:text-brand">Employer terms</Link>
            <Link to="/professional-access" className="hover:text-brand">Help</Link>
          </div>
        </div>
      </div>
    </div>
  );

  return (
    <div className="workspace">
      <a
        href="#company-main"
        className="sr-only focus:not-sr-only focus:fixed focus:left-3 focus:top-3 focus:z-50 focus:rounded-lg focus:bg-white focus:px-3 focus:py-2 focus:text-sm focus:font-semibold focus:text-ink focus:shadow-md"
      >
        Skip to content
      </a>
      {/* Phone and tablet bar */}
      <div className="sticky top-0 z-40 flex h-14 items-center justify-between gap-2 border-b border-line bg-paper px-4 lg:hidden">
        <Link to="/" aria-label="Hiriza home">
          <Logo />
        </Link>
        <div className="row">
          <NotificationBell />
          <button
            className="btn-secondary btn-sm"
            aria-expanded={menuOpen}
            aria-controls="company-drawer"
            onClick={() => setMenuOpen((v) => !v)}
          >
            {menuOpen ? 'Close' : 'Menu'}
          </button>
        </div>
      </div>
      {menuOpen && (
        <div
          id="company-drawer"
          className="mobile-drawer fixed inset-x-0 bottom-0 top-14 z-30 overflow-y-auto border-b border-line bg-paper p-4 lg:hidden"
        >
          {sidebar}
        </div>
      )}

      <div className="workspace-grid">
        <aside className="wsidebar hidden lg:flex">{sidebar}</aside>
        <main id="company-main" className="workspace-main">
          <div className="workspace-inner">
            {/* Desktop top row: verification state and account tools */}
            <div className="mb-5 hidden items-center justify-between gap-3 lg:flex">
              <div className="row">
                {org && <VerificationChip status={org.verification_status} />}
                {org && <span className="muted-sm">{org.name}</span>}
              </div>
              <div className="row">
                <NotificationBell />
              </div>
            </div>
            <div key={location.pathname} className="outlet-transition">
              <Outlet />
            </div>
          </div>
        </main>
      </div>
      <BackToTop />
    </div>
  );
}

/**
 * Notifications come from the notifications table, which is written only by
 * database triggers on the rows that actually changed. Nothing here is
 * synthesised in the browser, so a notification always has a real event behind it.
 */
function NotificationBell() {
  const [open, setOpen] = useState(false);
  const { run } = useRpcAction();
  const panelRef = useRef<HTMLDivElement>(null);
  const notifications = useRpcQuery<NotificationRow[]>('my_notifications', {
    p_unread_only: false,
    p_limit: 25,
  });

  const rows = notifications.data ?? [];
  const unread = rows.filter((n) => !n.read_at).length;

  useEffect(() => {
    if (!open) return;
    function onClick(e: MouseEvent) {
      if (panelRef.current && !panelRef.current.contains(e.target as Node)) setOpen(false);
    }
    function onKey(e: KeyboardEvent) {
      if (e.key === 'Escape') setOpen(false);
    }
    document.addEventListener('mousedown', onClick);
    document.addEventListener('keydown', onKey);
    return () => {
      document.removeEventListener('mousedown', onClick);
      document.removeEventListener('keydown', onKey);
    };
  }, [open]);

  async function markAllRead() {
    await run('mark_notifications_read', { p_ids: null });
    notifications.reload();
  }

  return (
    <div className="relative" ref={panelRef}>
      <button
        className="btn-secondary btn-sm"
        aria-expanded={open}
        aria-label={unread > 0 ? `Notifications, ${unread} unread` : 'Notifications'}
        onClick={() => setOpen((v) => !v)}
      >
        <IconBell />
        {unread > 0 && <span className="wnav-count">{unread > 99 ? '99+' : unread}</span>}
      </button>
      {open && (
        <div
          className="card popover-in absolute right-0 z-30 mt-2 w-[min(92vw,22rem)] overflow-hidden"
          role="region"
          aria-label="Notifications"
        >
          <div className="card-head" style={{ padding: '.7rem .9rem' }}>
            <h2 className="card-title" style={{ fontSize: '.88rem' }}>
              Notifications
            </h2>
            {unread > 0 && (
              <button className="btn-quiet btn-sm" onClick={() => void markAllRead()}>
                Mark all read
              </button>
            )}
          </div>
          <div className="max-h-[22rem] overflow-y-auto">
            {notifications.loading && <p className="muted-sm p-4">Loading…</p>}
            {!notifications.loading && rows.length === 0 && (
              <p className="muted-sm p-4">Nothing yet. Updates about applications and interviews appear here.</p>
            )}
            <ul>
              {rows.map((n) => {
                const body = (
                  <>
                    <span className="row justify-between gap-2">
                      <strong className="truncate-1 text-sm">{n.title}</strong>
                      {!n.read_at && <span className="chip-dot text-brand" aria-label="Unread" />}
                    </span>
                    {n.body && <span className="muted-sm mt-0.5 block truncate-2">{n.body}</span>}
                    <span className="muted-sm mt-1 block" style={{ fontSize: '.68rem' }}>
                      {relativeTime(n.created_at)}
                    </span>
                  </>
                );
                return (
                  <li key={n.notification_id} className="border-b border-line last:border-0">
                    {n.link ? (
                      <Link
                        to={n.link}
                        className="block px-3.5 py-2.5 hover:bg-mist"
                        onClick={() => {
                          void run('mark_notifications_read', { p_ids: [n.notification_id] }).then(() =>
                            notifications.reload(),
                          );
                          setOpen(false);
                        }}
                      >
                        {body}
                      </Link>
                    ) : (
                      <div className="px-3.5 py-2.5">{body}</div>
                    )}
                  </li>
                );
              })}
            </ul>
          </div>
        </div>
      )}
    </div>
  );
}

/** Shown on pages that need verification, instead of a form that would fail. */
export function VerificationRequired({ what }: { what: string }) {
  return (
    <div className="state-block">
      <span className="state-icon" aria-hidden="true">
        <IconShield />
      </span>
      <p className="state-title">Verification needed</p>
      <p className="state-text">
        Hiriza verifies every employer before they can {what}. It protects candidates from
        fraudulent job adverts, so there is no way around it.
      </p>
      <Link className="btn-primary btn-sm mt-2" to="/company/profile">
        Go to verification
      </Link>
    </div>
  );
}
