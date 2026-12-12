import { createContext, useCallback, useContext, useEffect, useMemo, useState } from 'react';
import { Link } from 'react-router-dom';
import { useAuth } from '../../auth/AuthProvider';
import { SidebarLayout } from '../../components/SidebarLayout';
import { STUDENT_NAV } from '../../config/nav';
import { supabase } from '../../lib/supabase';
import { initialsOf } from '../../lib/avatar';

interface ShellState {
  name: string;
  avatarUrl: string | null;
  /** Call after the name or picture changes so the sidebar updates. */
  refresh: () => Promise<void>;
}
const ShellContext = createContext<ShellState | null>(null);

export function useStudentShell(): ShellState {
  const ctx = useContext(ShellContext);
  if (!ctx) throw new Error('useStudentShell must be used inside StudentShell');
  return ctx;
}

export function Avatar({ url, name, size = 56 }: { url: string | null; name: string; size?: number }) {
  return url ? (
    <img src={url} alt="" width={size} height={size} className="rounded-full object-cover" style={{ width: size, height: size }} decoding="async" />
  ) : (
    <span
      aria-hidden="true"
      className="inline-flex items-center justify-center rounded-full bg-brand-100 font-display font-bold text-brand-pressed"
      style={{ width: size, height: size, fontSize: size * 0.36 }}
    >
      {initialsOf(name)}
    </span>
  );
}

export default function StudentShell() {
  const { session } = useAuth();
  const uid = session!.user.id;
  const [name, setName] = useState('');
  const [avatarUrl, setAvatarUrl] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    if (!supabase) return;
    try {
      const [p, sp] = await Promise.all([
        supabase.from('profiles').select('full_name').eq('id', uid).maybeSingle(),
        supabase.from('student_profiles').select('avatar_path').eq('user_id', uid).maybeSingle(),
      ]);
      if (p.error || sp.error) return;
      const path = sp.data?.avatar_path as string | null | undefined;
      const signed = path
        ? await supabase.storage.from('avatars').createSignedUrl(path, 3600)
        : null;
      if (signed?.error) return;
      setName(p.data?.full_name ?? '');
      setAvatarUrl(signed?.data?.signedUrl ?? null);
    } catch {
      // Keep the last successfully loaded shell identity during temporary outages.
    }
  }, [uid]);

  useEffect(() => { void refresh(); }, [refresh]);

  const value = useMemo(() => ({ name, avatarUrl, refresh }), [name, avatarUrl, refresh]);

  const header = (
    <Link to="/student/profile" className="flex items-center gap-3 rounded-xl p-2 hover:bg-mist" aria-label="Open your profile">
      <Avatar url={avatarUrl} name={name} />
      <span className="min-w-0">
        <span className="block truncate font-semibold text-navy">{name || 'Your profile'}</span>
        <span className="block text-xs text-muted">View and edit profile</span>
      </span>
    </Link>
  );

  return (
    <ShellContext.Provider value={value}>
      <SidebarLayout nav={STUDENT_NAV} header={header} roleLabel="Student" />
    </ShellContext.Provider>
  );
}
