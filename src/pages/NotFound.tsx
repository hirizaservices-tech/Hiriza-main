import { Link } from 'react-router-dom';
import { SiteHeader } from '../components/SiteHeader';

export default function NotFound() {
  return (
    <>
      <SiteHeader minimal />
      <main className="mx-auto max-w-xl px-5 py-24">
        <h1 className="text-3xl font-bold">We can’t find that page</h1>
        <p className="mt-3 text-muted">The link may be broken or the page may have moved.</p>
        <Link to="/" className="btn-primary mt-8">Go to the home page</Link>
      </main>
    </>
  );
}
