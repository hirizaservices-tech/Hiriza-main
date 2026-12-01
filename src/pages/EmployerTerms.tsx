import { Link } from 'react-router-dom';
import { SiteHeader } from '../components/SiteHeader';
import { PageShell } from '../components/ui';

export default function EmployerTerms() {
  return (
    <>
      <SiteHeader minimal />
      <PageShell title="Employer Terms" intro="Company-side rules for using HIRIZA to publish vacancies and review candidates.">
        <div className="space-y-5 text-ink">
          <p className="text-sm text-muted">Working draft · Version 2026-11-28-v1 · Requires legal review before public launch.</p>
          <section><h2 className="font-semibold">Genuine vacancies</h2><p>Companies must post real, current vacancies with genuine openings and accurate descriptions, locations, requirements and compensation details.</p></section>
          <section><h2 className="font-semibold">No candidate charges</h2><p>Companies must not ask candidates for registration fees, application fees, security deposits, training charges, payment to join or any other payment as a condition of applying, interviewing or getting hired.</p></section>
          <section><h2 className="font-semibold">No misleading contact or unsafe requests</h2><p>Job adverts must not publish personal phone numbers or private WhatsApp links. Companies must not request OTPs, PINs, banking credentials or unnecessary sensitive identity information through a vacancy.</p></section>
          <section><h2 className="font-semibold">Candidate data and consent</h2><p>Companies may access candidate information only through HIRIZA, only for legitimate hiring purposes and only to the extent permitted by the candidate's eligibility, consent and HIRIZA access rules. Candidate contact details must not be copied, sold or used for unrelated marketing.</p></section>
          <section><h2 className="font-semibold">Moderation and verification</h2><p>Company and job submissions may be reviewed. HIRIZA may request additional information, reject or pause a vacancy, suspend access or block an organization where fraud, misuse or policy violations are identified. Verification is not a guarantee of future conduct.</p></section>
          <section><h2 className="font-semibold">Account responsibility</h2><p>The person accepting these terms confirms they are authorised to represent the organization. The organization is responsible for keeping its team access secure and removing members who no longer need access.</p></section>
          <section><h2 className="font-semibold">No guarantee of hiring outcomes</h2><p>HIRIZA does not guarantee that a vacancy will receive applications or that a company will hire a particular candidate.</p></section>
        </div>
        <p className="mt-8 text-sm text-muted">This draft is not legal advice and must be reviewed by an Indian legal professional before production use.</p>
        <Link className="btn-secondary btn-sm mt-5 inline-flex" to="/get-started?kind=work">Back to company registration</Link>
      </PageShell>
    </>
  );
}
