import { useEffect, useState } from 'react';
import { Link } from 'react-router-dom';
import { Logo } from './Logo';
import { ScrollProgress } from './ScrollProgress';

// Only sections that exist on the landing page. Courses are out of scope for this version.
const NAV = [
  { href: '/#jobs', label: 'Jobs' },
  { href: '/#how-it-works', label: 'Mock interviews' },
  { href: '/#career-tracks', label: 'Career tracks' },
  { href: '/#for-companies', label: 'For companies' },
];

/** Header bar (PDF p.3/p.7): white, 1px #E2DCF3 bottom border, sticky, soft shadow once scrolled. */
export function SiteHeader({ minimal = false }: { minimal?: boolean }) {
  const [open, setOpen] = useState(false);
  const [scrolled, setScrolled] = useState(false);

  useEffect(() => {
    const onScroll = () => setScrolled(window.scrollY > 4);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => { if (e.key === 'Escape') setOpen(false); };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open]);

  return (
    <header className="site-header sticky top-0 z-40 border-b" data-scrolled={scrolled}>
      <ScrollProgress />
      <div className="mx-auto flex h-[4.25rem] max-w-[1160px] items-center justify-between gap-4 px-5 sm:px-6">
        <Link to="/" aria-label="Hiriza home" onClick={() => setOpen(false)}><Logo /></Link>
        {!minimal && (
          <nav className="hidden items-center gap-7 lg:flex" aria-label="Main navigation">
            {NAV.map((item) => <a key={item.href} href={item.href} className="site-nav-link">{item.label}</a>)}
          </nav>
        )}
        <div className="flex items-center gap-2">
          {!minimal && (
            <div className="hidden items-center gap-3 md:flex">
              <Link to="/login" className="link px-2 text-sm">Log in</Link>
              <Link to="/get-started" className="btn-primary btn-sm">Get started</Link>
            </div>
          )}
          {!minimal && (
            <button
              type="button"
              className="btn-secondary btn-sm lg:hidden"
              aria-label={open ? 'Close navigation menu' : 'Open navigation menu'}
              aria-expanded={open}
              aria-controls="mobile-nav"
              onClick={() => setOpen((value) => !value)}
            >
              {open ? 'Close' : 'Menu'}
            </button>
          )}
        </div>
      </div>
      {!minimal && open && (
        <nav id="mobile-nav" className="border-t border-line bg-white px-5 pb-5 pt-3 shadow-lg lg:hidden" aria-label="Mobile navigation">
          <ul className="flex flex-col gap-1">
            {NAV.map((item) => (
              <li key={item.href}>
                <a href={item.href} onClick={() => setOpen(false)} className="block rounded-lg px-3 py-3 text-sm font-semibold text-body hover:bg-lavender hover:text-brand">{item.label}</a>
              </li>
            ))}
          </ul>
          <div className="mt-3 grid grid-cols-2 gap-2 md:hidden">
            <Link to="/login" className="btn-secondary" onClick={() => setOpen(false)}>Log in</Link>
            <Link to="/get-started" className="btn-primary" onClick={() => setOpen(false)}>Get started</Link>
          </div>
        </nav>
      )}
    </header>
  );
}
