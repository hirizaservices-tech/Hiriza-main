import { useCallback, useMemo, useState } from 'react';
import { Navigate, Route, Routes, useNavigate } from 'react-router-dom';
import { AuthContext, type AuthState } from '../../auth/AuthProvider';
import { CompanyContext, type CompanyState } from '../CompanyProvider';
import { PreviewRpcContext, type PreviewRpcHandler } from '../useRpc';
import { roleCan, type Capability } from '../../lib/permissions';
import { ORG_ROLE_LABEL, type ApplicationDetail, type ApplicationStatus, type JobStatus, type OrgRole } from '../../types/domain';
import CompanyShell from '../CompanyShell';
import CompanyDashboard from '../pages/Dashboard';
import CompanyJobs from '../pages/Jobs';
import CompanyJobEditor from '../pages/JobEditor';
import CompanyApplicants from '../pages/Applicants';
import CompanyApplicantDetail from '../pages/ApplicantDetail';
import CompanyTeam from '../pages/Team';
import CompanyProfilePage from '../pages/CompanyProfile';
import CompanySettings from '../pages/Settings';
import {
  SAMPLE_APPLICANTS,
  SAMPLE_AUDIT,
  SAMPLE_DOCUMENTS,
  SAMPLE_INVITATIONS,
  SAMPLE_JOBS,
  SAMPLE_LOCATIONS,
  SAMPLE_MEMBERS,
  SAMPLE_NOTIFICATIONS,
  SAMPLE_ONBOARDING,
  SAMPLE_ORGANIZATION,
  SAMPLE_ORGANIZATIONS,
  SAMPLE_ORG_ID,
  SAMPLE_SETTINGS,
  SAMPLE_WEBHOOKS,
  buildSampleApplicationDetail,
  buildSampleDashboard,
  buildSampleJobDetail,
} from './previewFixtures';

const ALL_ROLES: OrgRole[] = ['owner', 'company_admin', 'recruiter', 'hiring_manager', 'interviewer', 'analyst'];

/**
 * Development-only Company Portal Preview Mode (/dev/company-preview/*).
 * Mounted only when import.meta.env.DEV is true. Uses in-memory sample fixtures
 * and never sends mutations or queries to Supabase.
 */
export default function CompanyPreviewApp() {
  const navigate = useNavigate();
  const [orgId, setOrgId] = useState(SAMPLE_ORG_ID);
  const [previewRole, setPreviewRole] = useState<OrgRole>('owner');
  const [revision, setRevision] = useState(0);

  const [jobs, setJobs] = useState(SAMPLE_JOBS);
  const [applicants, setApplicants] = useState(SAMPLE_APPLICANTS);
  const [members, setMembers] = useState(SAMPLE_MEMBERS);
  const [invitations, setInvitations] = useState(SAMPLE_INVITATIONS);
  const [organization, setOrganization] = useState(SAMPLE_ORGANIZATION);
  const [settings, setSettings] = useState(SAMPLE_SETTINGS);
  const [notifications, setNotifications] = useState(SAMPLE_NOTIFICATIONS);
  const [audit, setAudit] = useState(SAMPLE_AUDIT);
  const [customNotes, setCustomNotes] = useState<Record<string, ApplicationDetail['notes']>>({});

  const resetAll = useCallback(() => {
    setOrgId(SAMPLE_ORG_ID);
    setPreviewRole('owner');
    setJobs(SAMPLE_JOBS);
    setApplicants(SAMPLE_APPLICANTS);
    setMembers(SAMPLE_MEMBERS);
    setInvitations(SAMPLE_INVITATIONS);
    setOrganization(SAMPLE_ORGANIZATION);
    setSettings(SAMPLE_SETTINGS);
    setNotifications(SAMPLE_NOTIFICATIONS);
    setAudit(SAMPLE_AUDIT);
    setCustomNotes({});
    setRevision((r) => r + 1);
  }, []);

  const organizations = useMemo(
    () => SAMPLE_ORGANIZATIONS.map((o) => (o.org_id === SAMPLE_ORG_ID ? { ...o, my_role: previewRole } : o)),
    [previewRole],
  );
  const currentOrg = useMemo(
    () => organizations.find((o) => o.org_id === orgId) ?? organizations[0],
    [organizations, orgId],
  );

  const authValue = useMemo<AuthState>(
    () => ({
      loading: false,
      session: null,
      role: 'company',
      status: 'active',
      accountKind: 'work',
      fullName: 'Priyank Kanzariya (Sample)',
      email: 'preview@sample.hiriza.local',
      signOut: async () => {
        navigate('/');
      },
      refresh: async () => {},
    }),
    [navigate],
  );

  const companyValue = useMemo<CompanyState>(
    () => ({
      loading: false,
      error: null,
      organizations,
      org: currentOrg,
      orgId: currentOrg.org_id,
      role: currentOrg.my_role,
      isVerified: currentOrg.verification_status === 'verified',
      onboarding: SAMPLE_ONBOARDING,
      session: {
        signed_in: true,
        app_role: 'company',
        account_status: 'active',
        email_confirmed: true,
        active_memberships: 1,
        suspended_memberships: 0,
        designation: 'Placement Coordinator',
        signup_org_name: organization.name,
      },
      basePath: '/dev/company-preview',
      can: (cap: Capability) => roleCan(currentOrg.my_role, cap),
      switchOrg: (id: string) => setOrgId(id),
      refresh: async () => {
        setRevision((r) => r + 1);
      },
    }),
    [organizations, currentOrg, organization.name],
  );

  const previewRpc = useMemo<PreviewRpcHandler>(
    () => ({
      revision,
      query: (fn, args) => {
        switch (fn) {
          case 'company_dashboard':
            return buildSampleDashboard(jobs, applicants, members, invitations, audit, currentOrg.my_role);
          case 'company_list_jobs': {
            const st = args.p_status as JobStatus | null | undefined;
            return st ? jobs.filter((j) => j.status === st) : jobs;
          }
          case 'get_job': {
            const id = String(args.p_job ?? '');
            const found = jobs.find((j) => j.job_id === id) ?? jobs[0];
            return found ? buildSampleJobDetail(found) : null;
          }
          case 'company_list_applications': {
            const pJob = (args.p_job as string | null) || null;
            const pStatus = (args.p_status as ApplicationStatus | null) || null;
            const pQuery = String(args.p_query ?? '').trim().toLowerCase();
            const filtered = applicants.filter((a) => {
              if (pJob && a.job_id !== pJob) return false;
              if (pStatus && a.status !== pStatus) return false;
              if (pQuery) {
                const hay = `${a.candidate_name ?? ''} ${a.candidate_email ?? ''} ${a.job_title}`.toLowerCase();
                if (!hay.includes(pQuery)) return false;
              }
              return true;
            });
            return filtered.map((a) => ({ ...a, total_count: filtered.length }));
          }
          case 'company_get_application': {
            const id = String(args.p_app ?? '');
            const row = applicants.find((a) => a.application_id === id) ?? applicants[0];
            if (!row) return null;
            const detail = buildSampleApplicationDetail(row);
            if (customNotes[row.application_id]) {
              detail.notes = [...customNotes[row.application_id], ...detail.notes];
            }
            return detail;
          }
          case 'org_list_members':
            return members;
          case 'org_list_invitations':
            return invitations;
          case 'company_get_profile':
            return {
              ...organization,
              me: {
                full_name: 'Priyank Kanzariya (Sample)',
                email: 'preview@sample.hiriza.local',
                phone: '+919428217047',
                designation: 'Placement Coordinator',
                role: currentOrg.my_role,
              },
              locations: SAMPLE_LOCATIONS,
            };
          case 'my_company_onboarding':
            return SAMPLE_ONBOARDING;
          case 'company_get_settings':
            return { ...settings, can_edit: roleCan(currentOrg.my_role, 'org.settings') };
          case 'company_list_webhooks':
            return SAMPLE_WEBHOOKS;
          case 'company_audit_log':
            return audit;
          case 'my_notifications':
            return notifications;
          default:
            return null;
        }
      },
      action: async (fn, args) => {
        switch (fn) {
          case 'mark_notifications_read': {
            const ids = args.p_ids as number[] | null | undefined;
            const now = new Date().toISOString();
            setNotifications((prev) =>
              prev.map((n) => (!ids || ids.includes(n.notification_id) ? { ...n, read_at: now } : n)),
            );
            setRevision((r) => r + 1);
            return { ok: true, data: null };
          }
          case 'company_set_job_status': {
            const id = String(args.p_job ?? '');
            const next = args.p_status as JobStatus;
            setJobs((prev) => prev.map((j) => (j.job_id === id ? { ...j, status: next } : j)));
            setRevision((r) => r + 1);
            return { ok: true, data: null };
          }
          case 'company_submit_job': {
            const id = String(args.p_job ?? '');
            setJobs((prev) => prev.map((j) => (j.job_id === id ? { ...j, status: 'pending_review' } : j)));
            setRevision((r) => r + 1);
            return { ok: true, data: null };
          }
          case 'company_duplicate_job': {
            const id = String(args.p_job ?? '');
            const src = jobs.find((j) => j.job_id === id);
            if (!src) return { ok: false, message: 'Sample vacancy not found.' };
            const copyId = `00000000-0000-4000-8000-${Date.now().toString().slice(-12)}`;
            setJobs((prev) => [
              {
                ...src,
                job_id: copyId,
                title: `${src.title} (Copy)`,
                status: 'draft',
                published_at: null,
                application_count: 0,
                view_count: 0,
                shortlisted_count: 0,
                interview_count: 0,
                hired_count: 0,
                new_count: 0,
              },
              ...prev,
            ]);
            setRevision((r) => r + 1);
            return { ok: true, data: copyId };
          }
          case 'company_upsert_job': {
            const pJob = args.p_job as string | null | undefined;
            const patch = (args.p_patch ?? {}) as Record<string, unknown>;
            const id = pJob || `00000000-0000-4000-8000-${Date.now().toString().slice(-12)}`;
            if (pJob) {
              setJobs((prev) =>
                prev.map((j) =>
                  j.job_id === pJob
                    ? { ...j, title: String(patch.title ?? j.title), openings: Number(patch.openings ?? j.openings) }
                    : j,
                ),
              );
            } else {
              setJobs((prev) => [
                {
                  ...SAMPLE_JOBS[2],
                  job_id: id,
                  title: String(patch.title ?? 'New Sample Vacancy'),
                  status: 'draft',
                  created_at: new Date().toISOString(),
                },
                ...prev,
              ]);
            }
            setRevision((r) => r + 1);
            return { ok: true, data: id };
          }
          case 'company_set_application_status': {
            const appId = String(args.p_app ?? '');
            const nextStatus = args.p_status as ApplicationStatus;
            setApplicants((prev) =>
              prev.map((a) =>
                a.application_id === appId
                  ? { ...a, status: nextStatus, status_changed_at: new Date().toISOString() }
                  : a,
              ),
            );
            setRevision((r) => r + 1);
            return { ok: true, data: null };
          }
          case 'company_bulk_set_status': {
            const ids = (args.p_apps as string[]) ?? [];
            const nextStatus = args.p_status as ApplicationStatus;
            setApplicants((prev) =>
              prev.map((a) =>
                ids.includes(a.application_id)
                  ? { ...a, status: nextStatus, status_changed_at: new Date().toISOString() }
                  : a,
              ),
            );
            setRevision((r) => r + 1);
            return { ok: true, data: { updated: ids.length, skipped: [] } };
          }
          case 'company_add_application_note': {
            const appId = String(args.p_app ?? '');
            const body = String(args.p_body ?? '').trim();
            if (!body) return { ok: false, message: 'Write a note first.' };
            setCustomNotes((prev) => ({
              ...prev,
              [appId]: [
                {
                  id: `note-${Date.now()}`,
                  body,
                  created_at: new Date().toISOString(),
                  author_name: 'Priyank Kanzariya (Sample)',
                },
                ...(prev[appId] ?? []),
              ],
            }));
            setRevision((r) => r + 1);
            return { ok: true, data: null };
          }
          case 'company_update_settings': {
            const patch = (args.p_patch ?? {}) as Partial<typeof settings>;
            setSettings((prev) => ({ ...prev, ...patch, updated_at: new Date().toISOString() }));
            setRevision((r) => r + 1);
            return { ok: true, data: { ...settings, ...patch } };
          }
          case 'company_update_organization': {
            const patch = (args.p_patch ?? {}) as Partial<typeof organization>;
            setOrganization((prev) => ({ ...prev, ...patch, updated_at: new Date().toISOString() }));
            setRevision((r) => r + 1);
            return { ok: true, data: null };
          }
          case 'org_revoke_invitation': {
            const invId = String(args.p_invitation ?? '');
            setInvitations((prev) => prev.filter((i) => i.invitation_id !== invId));
            setRevision((r) => r + 1);
            return { ok: true, data: null };
          }
          default:
            return { ok: true, data: null };
        }
      },
      readTable: (table) => {
        if (table === 'organization_locations') return SAMPLE_LOCATIONS;
        if (table === 'organization_documents') return SAMPLE_DOCUMENTS;
        return [];
      },
    }),
    [revision, jobs, applicants, members, invitations, organization, settings, notifications, audit, customNotes, currentOrg.my_role],
  );

  return (
    <AuthContext.Provider value={authValue}>
      <PreviewRpcContext.Provider value={previewRpc}>
        <CompanyContext.Provider value={companyValue}>
          {/* Clear development-only banner; never bundled in production */}
          <div
            data-preview-banner="true"
            className="border-b border-line bg-lavender px-4 py-2 text-xs text-ink"
            role="region"
            aria-label="Development preview controls"
          >
            <div className="mx-auto flex max-w-[1240px] flex-wrap items-center justify-between gap-2">
              <div className="row gap-2">
                <span className="chip chip-violet">DEVELOPMENT PREVIEW</span>
                <span className="text-body">
                  Sample data only — local in-memory Company Portal preview, no backend requests sent.
                </span>
              </div>
              <div className="row gap-2">
                <label htmlFor="preview-role" className="font-semibold text-ink">
                  Preview role:
                </label>
                <select
                  id="preview-role"
                  className="input"
                  style={{ width: 'auto', minHeight: '1.9rem', padding: '0.2rem 0.6rem', fontSize: '0.78rem' }}
                  value={previewRole}
                  onChange={(e) => setPreviewRole(e.target.value as OrgRole)}
                >
                  {ALL_ROLES.map((r) => (
                    <option key={r} value={r}>
                      {ORG_ROLE_LABEL[r]}
                    </option>
                  ))}
                </select>
                <button type="button" className="btn-secondary btn-sm" onClick={resetAll}>
                  Reset sample data
                </button>
              </div>
            </div>
          </div>

          <Routes>
            <Route element={<CompanyShell />}>
              <Route index element={<CompanyDashboard />} />
              <Route path="jobs" element={<CompanyJobs />} />
              <Route path="jobs/new" element={<CompanyJobEditor />} />
              <Route path="jobs/:jobId" element={<CompanyJobEditor />} />
              <Route path="applicants" element={<CompanyApplicants />} />
              <Route path="applicants/:applicationId" element={<CompanyApplicantDetail />} />
              <Route path="team" element={<CompanyTeam />} />
              <Route path="profile" element={<CompanyProfilePage />} />
              <Route path="settings" element={<CompanySettings />} />
              <Route path="*" element={<Navigate to="/dev/company-preview" replace />} />
            </Route>
          </Routes>
        </CompanyContext.Provider>
      </PreviewRpcContext.Provider>
    </AuthContext.Provider>
  );
}
