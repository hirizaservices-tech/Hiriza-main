import type { ReactNode } from 'react';
import { Link } from 'react-router-dom';
import { LogoMark } from './Logo';

/** Footer (PDF p.3/p.7): white, top border, ink brand line, body links with violet hover, muted copyright. */
export function SiteFooter() {
  return (
    <footer className="site-footer">
      <div className="mx-auto grid max-w-[1160px] gap-10 px-5 py-12 sm:px-6 md:grid-cols-[1.5fr_1fr_1fr_1fr]">
        <div>
          <p className="flex items-center gap-2.5 text-lg font-bold text-ink"><LogoMark size={28} /> Hiriza</p>
          <p className="mt-3 text-sm font-semibold text-ink">Build Careers. Power Ventures.</p>
          <p className="mt-4 max-w-xs text-xs leading-6 text-muted">Hiriza is an early-stage pilot. Any sample content on this site is clearly labelled as illustrative.</p>
        </div>
        <FooterColumn title="Explore"><a href="/#jobs">Jobs</a><a href="/#how-it-works">How it works</a><a href="/#career-tracks">Career tracks</a><Link to="/professional-access">Professional access</Link></FooterColumn>
        <FooterColumn title="Get started"><Link to="/get-started">Create a profile</Link><Link to="/login">Log in</Link><a href="/#for-companies">For companies</a></FooterColumn>
        <FooterColumn title="Information"><Link to="/privacy">Privacy</Link><Link to="/terms">Terms</Link><Link to="/employer-terms">Employer terms</Link><span className="text-muted">Contact details coming soon</span></FooterColumn>
      </div>
      <div className="border-t border-line">
        <div className="mx-auto flex max-w-[1160px] flex-col gap-2 px-5 py-5 text-xs text-muted sm:flex-row sm:items-center sm:justify-between sm:px-6">
          <span>© {new Date().getFullYear()} Hiriza. All rights reserved.</span>
          <span>Built around preparation, evidence, and consent.</span>
        </div>
      </div>
    </footer>
  );
}

function FooterColumn({ title, children }: { title: string; children: ReactNode }) {
  return (
    <div>
      <h2 className="text-sm font-bold text-ink">{title}</h2>
      <div className="mt-4 flex flex-col items-start gap-3 text-sm">{children}</div>
    </div>
  );
}
