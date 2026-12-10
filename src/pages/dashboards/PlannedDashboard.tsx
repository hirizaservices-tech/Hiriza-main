import { DashboardLayout } from '../../components/DashboardLayout';
import { ChangePasswordPanel } from '../../components/ChangePasswordPanel';
import { Notice, StatusTag, WorkspaceHeader } from '../../components/ui';
import { useAuth } from '../../auth/AuthProvider';

interface Props {
  roleLabel: string;
  title: string;
  intro: string;
  planned: string[];
  phase: string;
}

/** Honest shell: shows the account and what this role will do. The tools themselves aren't built yet. */
export default function PlannedDashboard({ roleLabel, title, intro, planned, phase }: Props) {
  const { session } = useAuth();
  return (
    <DashboardLayout roleLabel={roleLabel}>
      <div className="stack-lg">
        <WorkspaceHeader
          title={title}
          subtitle={intro}
          actions={<StatusTag kind="building" />}
        />

        <div className="grid gap-6 lg:grid-cols-2">
          <section aria-labelledby="account" className="card card-pad">
            <h2 id="account" className="font-display text-xl font-bold text-ink">Your account</h2>
            <dl className="mt-4 space-y-3 text-sm">
              <div><dt className="text-muted">Login email</dt><dd className="font-medium text-ink">{session?.user.email}</dd></div>
              <div><dt className="text-muted">Account type</dt><dd className="font-medium text-ink">{roleLabel}</dd></div>
            </dl>
            <p className="mt-4 text-sm text-muted">Your account was created by the Hiriza administrator. Contact them if you need access changed.</p>
          </section>
          <ChangePasswordPanel />
        </div>

        <Notice tone="warn">Your sign-in works. The tools below are scheduled for {phase} and aren’t available yet.</Notice>

        <ul className="grid gap-3">
          {planned.map((p) => (
            <li key={p} className="card flex items-center justify-between gap-4 px-5 py-4">
              <span className="text-sm font-medium text-ink">{p}</span>
              <StatusTag kind="building" />
            </li>
          ))}
        </ul>
      </div>
    </DashboardLayout>
  );
}
