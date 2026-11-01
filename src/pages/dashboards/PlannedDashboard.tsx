import { DashboardLayout } from '../../components/DashboardLayout';
import { ChangePasswordPanel } from '../../components/ChangePasswordPanel';
import { Notice, StatusTag } from '../../components/ui';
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
      <h1 className="text-3xl font-bold">{title}</h1>
      <p className="mt-2 max-w-2xl text-muted">{intro}</p>

      <div className="mt-8 grid gap-8 lg:grid-cols-2">
        <section aria-labelledby="account" className="rounded-2xl border border-line bg-white p-6">
          <h2 id="account" className="text-xl font-bold">Your account</h2>
          <dl className="mt-4 space-y-3 text-sm">
            <div><dt className="text-muted">Login email</dt><dd className="font-medium">{session?.user.email}</dd></div>
            <div><dt className="text-muted">Account type</dt><dd className="font-medium">{roleLabel}</dd></div>
          </dl>
          <p className="mt-4 text-sm text-muted">Your account was created by the Hiriza administrator. Contact them if you need access changed.</p>
        </section>
        <ChangePasswordPanel />
      </div>

      <div className="mt-10 max-w-2xl"><Notice tone="warn">Your sign-in works. The tools below are scheduled for {phase} and aren’t available yet.</Notice></div>
      <ul className="mt-6 grid max-w-3xl gap-3">
        {planned.map((p) => (
          <li key={p} className="flex items-center justify-between gap-4 rounded-xl border border-line bg-white px-5 py-4">
            <span>{p}</span>
            <StatusTag kind="building" />
          </li>
        ))}
      </ul>
    </DashboardLayout>
  );
}
