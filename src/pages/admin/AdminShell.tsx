import { SidebarLayout } from '../../components/SidebarLayout';
import { ADMIN_NAV } from '../../config/nav';
import { useAuth } from '../../auth/AuthProvider';

export default function AdminShell() {
  const { session } = useAuth();
  const header = (
    <div className="rounded-xl bg-mist p-3">
      <p className="font-display text-lg font-bold text-navy">Administration</p>
      <p className="mt-0.5 truncate text-xs text-muted">{session?.user.email}</p>
    </div>
  );
  return <SidebarLayout nav={ADMIN_NAV} header={header} roleLabel="Administrator" />;
}
