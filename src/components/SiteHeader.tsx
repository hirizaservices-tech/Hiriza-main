import { useState } from 'react';
import { Link } from 'react-router-dom';
import { Logo } from './Logo';
import { DarkModeToggle } from './ui/DarkModeToggle';
import { ScrollProgress } from './ScrollProgress';

const NAV = [
  { href: '/#how-it-works', label: 'How it works' },
  { href: '/#career-tracks', label: 'Career tracks' },
  { href: '/#for-companies', label: 'Organizations' },
];

export function SiteHeader({ minimal = false }: { minimal?: boolean }) {
  const [open, setOpen] = useState(false);
  return (
    <header className="site-header sticky top-0 z-40 border-b">
      <ScrollProgress />
      <div className="mx-auto flex h-[4.65rem] max-w-[1240px] items-center justify-between px-5 sm:px-7">
        <Link to="/" aria-label="Hiriza home" onClick={() => setOpen(false)}><Logo /></Link>
        {!minimal && (
          <nav className="hidden items-center gap-7 md:flex" aria-label="Main navigation">
            {NAV.map((item) => <a key={item.href} href={item.href} className="site-nav-link">{item.label}</a>)}
          </nav>
        )}
        <div className="flex items-center gap-2.5">
          <DarkModeToggle size="md" />
          {!minimal && <div className="hidden items-center gap-1.5 md:flex"><Link to="/login" className="btn-quiet">Log in</Link><Link to="/get-started" className="btn-primary">Get started <span aria-hidden="true">↗</span></Link></div>}
          {!minimal && <button type="button" className="btn-secondary !min-h-10 !px-3 md:hidden" aria-label={open ? 'Close navigation menu' : 'Open navigation menu'} aria-expanded={open} aria-controls="mobile-nav" onClick={() => setOpen((value) => !value)}>{open ? 'Close' : 'Menu'}</button>}
        </div>
      </div>
      {!minimal && open && (
        <nav id="mobile-nav" className="border-t border-line bg-paper px-5 pb-5 pt-3 shadow-lg md:hidden" aria-label="Mobile navigation">
          <ul className="flex flex-col gap-1">{NAV.map((item) => <li key={item.href}><a href={item.href} onClick={() => setOpen(false)} className="block rounded-xl px-3 py-3 text-sm font-semibold text-ink hover:bg-mist">{item.label}</a></li>)}</ul>
          <div className="mt-3 grid grid-cols-2 gap-2"><Link to="/login" className="btn-secondary" onClick={() => setOpen(false)}>Log in</Link><Link to="/get-started" className="btn-primary" onClick={() => setOpen(false)}>Get started ↗</Link></div>
        </nav>
      )}
    </header>
  );
}
