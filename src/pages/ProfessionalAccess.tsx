import { Link } from 'react-router-dom';
import { SiteHeader } from '../components/SiteHeader';
import { PageShell } from '../components/ui';

export default function ProfessionalAccess() {
  return (
    <>
      <SiteHeader minimal />
      <PageShell
        title="Interviewer, company, and startup logins"
        intro="These accounts can’t be created on the website. The Hiriza administrator creates each one and gives you a login email and password."
      >
        <ol className="space-y-5 text-ink">
          <li><strong className="font-semibold">The administrator creates your account</strong> as an interviewer, company, or startup, and sends you a login email and a temporary password.</li>
          <li><strong className="font-semibold">You log in</strong> from the login page. Choose your account type from the list, then enter your email and password.</li>
          <li><strong className="font-semibold">You change your password</strong> from your dashboard after your first login.</li>
        </ol>
        <p className="mt-8 rounded-lg border border-amber/50 bg-amber-100 px-4 py-3 text-sm">Your dashboard opens as soon as you log in. The tools inside it are still being built and are marked as in development.</p>
        <p className="mt-8 text-sm text-muted">
          Have your login? <Link to="/login" className="font-medium text-brand underline">Log in</Link>
        </p>
      </PageShell>
    </>
  );
}
