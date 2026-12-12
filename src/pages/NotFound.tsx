import { Link } from 'react-router-dom';
import { SiteHeader } from '../components/SiteHeader';
import { SiteFooter } from '../components/SiteFooter';

export default function NotFound() {
  return (
    <div className="flex min-h-screen flex-col bg-surface">
      <SiteHeader minimal />
      <main className="mx-auto flex w-full max-w-xl flex-1 items-center px-5 py-16">
        <div className="card card-pad w-full">
          <span className="section-kicker">404 · Not found</span>
          <h1 className="mt-4 text-3xl font-bold text-ink">We can’t find that page</h1>
          <p className="mt-3 text-body">The link may be broken or the page may have moved.</p>
          <div className="mt-7 flex flex-wrap gap-3">
            <Link to="/" className="btn-primary">Go to the home page</Link>
            <Link to="/student/jobs" className="btn-secondary">Browse jobs</Link>
          </div>
        </div>
      </main>
      <SiteFooter />
    </div>
  );
}
