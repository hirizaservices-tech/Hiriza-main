import { SiteHeader } from '../components/SiteHeader';
import { PageShell } from '../components/ui';

export default function LegalPlaceholder({ kind }: { kind: 'privacy' | 'terms' }) {
  const title = kind === 'privacy' ? 'Privacy policy' : 'Terms of use';
  return (
    <>
      <SiteHeader minimal />
      <PageShell title={title} intro="This page is a placeholder. The full text hasn’t been written or reviewed yet.">
        {kind === 'privacy' ? (
          <ul className="space-y-3 text-ink">
            <li>Your resume is stored privately and isn’t shown to companies by default.</li>
            <li>Companies and startups can only see your profile if you consent and a human interview has been completed.</li>
            <li>You can withdraw employer-visibility consent at any time from your dashboard.</li>
          </ul>
        ) : (
          <ul className="space-y-3 text-ink">
            <li>Hiriza doesn’t guarantee employment, interviews, or placement.</li>
            <li>AI assessments are one input and don’t prove a person’s overall ability.</li>
          </ul>
        )}
        <p className="mt-8 text-sm text-muted">Have this text reviewed by a legal professional before the pilot launches.</p>
      </PageShell>
    </>
  );
}
