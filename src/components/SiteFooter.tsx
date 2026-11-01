import type { ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { Logo } from './Logo';

export function SiteFooter() {
  return (
    <footer className="site-footer">
      <div className="mx-auto grid max-w-[1240px] gap-10 px-5 py-14 sm:px-7 md:grid-cols-[1.5fr_1fr_1fr_1fr] lg:py-16">
        <div>
          <Logo light />
          <p className="mt-4 max-w-xs text-sm leading-7 text-white/65">Build Careers. Power Ventures.</p>
          <p className="mt-5 max-w-xs text-xs leading-6 text-white/45">Hiriza is an early-stage pilot. Any sample content on this site is clearly labelled as illustrative.</p>
        </div>
        <FooterColumn title="Explore"><a href="/#how-it-works">How it works</a><a href="/#career-tracks">Career tracks</a><Link to="/professional-access">Professional access</Link></FooterColumn>
        <FooterColumn title="Get started"><Link to="/get-started">Create a profile</Link><Link to="/login">Log in</Link><a href="/#for-companies">For organizations</a></FooterColumn>
        <FooterColumn title="Information"><Link to="/privacy">Privacy</Link><Link to="/terms">Terms</Link><span className="text-white/40">Contact details coming soon</span></FooterColumn>
      </div>
      <div className="border-t border-white/10"><div className="mx-auto flex max-w-[1240px] flex-col gap-2 px-5 py-5 text-xs text-white/40 sm:px-7 sm:flex-row sm:items-center sm:justify-between"><span>© {new Date().getFullYear()} Hiriza. All rights reserved.</span><span>Built around preparation, evidence, and consent.</span></div></div>
    </footer>
  );
}

function FooterColumn({ title, children }: { title: string; children: ReactNode }) {
  return <div><h2 className="font-display text-sm font-bold tracking-wide text-white">{title}</h2><div className="mt-4 flex flex-col items-start gap-3 text-sm text-white/65 [&_a:hover]:text-white">{children}</div></div>;
}
