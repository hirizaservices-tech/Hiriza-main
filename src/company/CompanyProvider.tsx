import {
  createContext,
  useCallback,
  useContext,
  useEffect,
  useMemo,
  useState,
  type ReactNode,
} from 'react';
import { useAuth } from '../auth/AuthProvider';
import { supabase } from '../lib/supabase';
import { roleCan, type Capability } from '../lib/permissions';
import type { CompanyOnboarding, CompanySession, MyOrganization, OrgRole } from '../types/domain';

/**
 * The company workspace: which organization the person is acting inside, what
 * their role there is, and what the interface should therefore offer them.
 *
 * `can()` only decides what to render. The database checks the same matrix on
 * every privileged read and write, so a tampered client gains nothing.
 */
export interface CompanyState {
  loading: boolean;
  error: string | null;
  /** Every organization this account is an active member of. */
  organizations: MyOrganization[];
  /** The one currently being worked in, or null while loading or if there are none. */
  org: MyOrganization | null;
  orgId: string | null;
  role: OrgRole | null;
  isVerified: boolean;
  /** Where a work account stands in onboarding, for the pending-account screens. */
  onboarding: CompanyOnboarding | null;
  /** company_session(): email confirmation and membership state, re-read on focus. */
  session: CompanySession | null;
  /** Route prefix ('/company' in production, '/dev/company-preview' in DEV preview). */
  basePath: string;
  can: (capability: Capability) => boolean;
  switchOrg: (orgId: string) => void;
  refresh: () => Promise<void>;
}

export const CompanyContext = createContext<CompanyState | null>(null);

const STORAGE_KEY = 'hiriza.company.org';

function readStoredOrg(): string | null {
  try {
    return window.localStorage.getItem(STORAGE_KEY);
  } catch {
    // Private browsing and blocked storage are fine; the first organization is used instead.
    return null;
  }
}

function storeOrg(orgId: string) {
  try {
    window.localStorage.setItem(STORAGE_KEY, orgId);
  } catch {
    /* not important enough to surface */
  }
}

export function CompanyProvider({ children }: { children: ReactNode }) {
  const { session, role: appRole } = useAuth();
  // Keyed on the user, not the session object: Supabase issues a new session object on
  // every token refresh (about hourly), and reloading on that unmounted the whole
  // workspace behind a "Loading" screen, discarding unsaved forms.
  const userId = session?.user.id ?? null;
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [organizations, setOrganizations] = useState<MyOrganization[]>([]);
  const [onboarding, setOnboarding] = useState<CompanyOnboarding | null>(null);
  const [companySession, setCompanySession] = useState<CompanySession | null>(null);
  const [selectedId, setSelectedId] = useState<string | null>(readStoredOrg);

  const load = useCallback(async () => {
    if (!supabase || !userId) {
      setOrganizations([]);
      setOnboarding(null);
      setLoading(false);
      return;
    }
    setError(null);
    const [orgsRes, onboardRes, sessionRes] = await Promise.all([
      supabase.rpc('my_organizations'),
      supabase.rpc('my_company_onboarding'),
      supabase.rpc('company_session'),
    ]);
    setCompanySession(sessionRes.error ? null : ((sessionRes.data as CompanySession | null) ?? null));

    if (orgsRes.error) {
      setError('We could not load your organizations. Try again in a moment.');
      setOrganizations([]);
    } else {
      setOrganizations((orgsRes.data as MyOrganization[] | null) ?? []);
    }
    // A pending work account is allowed to read this and nothing else, so an
    // error here is expected for other roles and is not worth surfacing.
    setOnboarding(onboardRes.error ? null : ((onboardRes.data as CompanyOnboarding | null) ?? null));
    setLoading(false);
  }, [userId]);

  useEffect(() => {
    if (appRole !== 'company') {
      setLoading(false);
      return;
    }
    setLoading(true);
    void load();
  }, [appRole, load]);

  // Re-read membership when the window regains focus, so a member who was
  // removed or suspended in another session loses the workspace promptly. The
  // database refuses their calls regardless; this just stops a stale screen.
  useEffect(() => {
    if (appRole !== 'company') return;
    const onFocus = () => void load();
    window.addEventListener('focus', onFocus);
    return () => window.removeEventListener('focus', onFocus);
  }, [appRole, load]);

  const org = useMemo(() => {
    if (organizations.length === 0) return null;
    return organizations.find((o) => o.org_id === selectedId) ?? organizations[0];
  }, [organizations, selectedId]);

  const switchOrg = useCallback((orgId: string) => {
    setSelectedId(orgId);
    storeOrg(orgId);
  }, []);

  const value = useMemo<CompanyState>(() => {
    const currentRole = org?.my_role ?? null;
    return {
      loading,
      error,
      organizations,
      org,
      orgId: org?.org_id ?? null,
      role: currentRole,
      isVerified: org?.verification_status === 'verified',
      onboarding,
      session: companySession,
      basePath: '/company',
      can: (capability: Capability) => roleCan(currentRole, capability),
      switchOrg,
      refresh: load,
    };
  }, [loading, error, organizations, org, onboarding, companySession, switchOrg, load]);

  return <CompanyContext.Provider value={value}>{children}</CompanyContext.Provider>;
}

export function useCompany(): CompanyState {
  const ctx = useContext(CompanyContext);
  if (!ctx) throw new Error('useCompany must be used inside CompanyProvider');
  return ctx;
}
