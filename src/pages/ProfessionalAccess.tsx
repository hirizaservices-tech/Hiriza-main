import { Link } from 'react-router-dom';
import { SiteHeader } from '../components/SiteHeader';
import { PageShell } from '../components/ui';

/**
 * Explains how each kind of professional account is created, now that employers
 * register themselves rather than waiting for an administrator.
 */
export default function ProfessionalAccess() {
  return (
    <>
      <SiteHeader minimal />
      <PageShell
        title="Employer and interviewer access"
        intro="Employers create their own work account and then verify their business. Interviewer and startup logins are still created by the Hiriza administrator."
      >
        <section>
          <h2 className="font-display text-xl font-bold">Hiring on Hiriza</h2>
          <ol className="mt-4 space-y-5 text-ink">
            <li>
              <strong className="font-semibold">Create a work account</strong> with your work email.
              Choose "Employer" when you sign up.
            </li>
            <li>
              <strong className="font-semibold">Set up your organization</strong> and add your
              business registration number, website and a business document.
            </li>
            <li>
              <strong className="font-semibold">We verify your business.</strong> A Hiriza
              administrator reviews what you submitted. Confirming your email address does not grant
              company access on its own: approval does.
            </li>
            <li>
              <strong className="font-semibold">Start hiring.</strong> Once approved you can publish
              vacancies, review applicants, search consenting candidates and run interviews, and
              invite your colleagues with the right role each.
            </li>
          </ol>
          <div className="row mt-6">
            <Link to="/get-started?kind=work" className="btn-primary btn-sm">
              Create a work account
            </Link>
            <Link to="/login" className="btn-secondary btn-sm">
              Log in
            </Link>
          </div>
        </section>

        <section className="mt-10">
          <h2 className="font-display text-xl font-bold">Interviewer and startup logins</h2>
          <p className="mt-3 text-muted">
            These accounts cannot be created on the website. The Hiriza administrator creates each
            one and sends a login email and a temporary password, which you change from your
            dashboard after signing in for the first time.
          </p>
        </section>

        <p className="mt-8 rounded-lg border border-amber/50 bg-amber-100 px-4 py-3 text-sm">
          If your company already has a Hiriza organization, ask an owner or company admin to invite
          you instead of creating a second one. Their invitation is tied to your work email address.
        </p>

        <p className="mt-8 text-sm text-muted">
          Have your login?{' '}
          <Link to="/login" className="font-medium text-brand underline">
            Log in
          </Link>
        </p>
      </PageShell>
    </>
  );
}
