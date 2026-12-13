import { Suspense, lazy } from 'react';
import { PageTransition } from './components/transitions';
import { Navigate, Route, Routes } from 'react-router-dom';
import { RequireRole } from './auth/RequireRole';
import Landing from './pages/Landing';
import AuthPage from './pages/AuthPage';
import { ForgotPassword, ResetPassword } from './pages/PasswordReset';
import ProfessionalAccess from './pages/ProfessionalAccess';
import LegalPlaceholder from './pages/LegalPlaceholder';
import EmployerTerms from './pages/EmployerTerms';
import NotFound from './pages/NotFound';

// Candidate Side
import StudentShell from './pages/student/StudentShell';
import StudentOverview from './pages/student/StudentOverview';
import StudentProfile from './pages/student/StudentProfile';
import AssessmentList from './pages/student/AssessmentList';
import SessionRouter from './pages/student/SessionRouter';
import HumanInterview from './pages/student/HumanInterview';
import Scores from './pages/student/Scores';
import StudentJobs from './pages/student/Jobs';
import StudentJobDetail from './pages/student/JobDetail';
import StudentApplications from './pages/student/Applications';
import StudentInterviews from './pages/student/MyInterviews';
import StudentMessages from './pages/student/Messages';

// Administration
import AdminShell from './pages/admin/AdminShell';
import AdminOverview from './pages/admin/AdminOverview';
import AdminAccounts from './pages/admin/AdminAccounts';
import AdminCompanies from './pages/admin/AdminCompanies';
import AdminJobs from './pages/admin/AdminJobs';
import AdminSettings from './pages/admin/AdminSettings';
import AdminQuestionBank from './pages/admin/AdminQuestionBank';
import AdminApiKeys from './pages/admin/AdminApiKeys';
import AdminAiInterviews from './pages/admin/AdminAiInterviews';
import AdminHuman from './pages/admin/AdminHuman';
import AdminScores from './pages/admin/AdminScores';
import AdminAudit from './pages/admin/AdminAudit';

// Company Side
import { RequireCapability, RequireCompany, RequireWorkAccount } from './company/RequireCompany';
import CompanyShell from './company/CompanyShell';
import CompanyDashboard from './company/pages/Dashboard';
import CompanyOnboarding from './company/pages/Onboarding';
import CompanyJobs from './company/pages/Jobs';
import CompanyJobEditor from './company/pages/JobEditor';
import CompanyApplicants from './company/pages/Applicants';
import CompanyApplicantDetail from './company/pages/ApplicantDetail';
import CompanyTeam from './company/pages/Team';
import CompanyProfilePage from './company/pages/CompanyProfile';
import CompanySettings from './company/pages/Settings';
import JoinTeam from './company/pages/JoinTeam';

import PlannedDashboard from './pages/dashboards/PlannedDashboard';

const DevCompanyPreview = import.meta.env.DEV
  ? lazy(() => import('./company/preview/CompanyPreviewApp'))
  : null;

export default function App() {
  return (
    <PageTransition>
      <Routes>
        {/* Public */}
        <Route path="/" element={<Landing />} />
        <Route path="/login" element={<AuthPage mode="login" />} />
        <Route path="/get-started" element={<AuthPage mode="signup" />} />
        <Route path="/admin/login" element={<AuthPage mode="login" fixedRole="admin" />} />
        <Route path="/forgot-password" element={<ForgotPassword />} />
        <Route path="/reset-password" element={<ResetPassword />} />
        <Route path="/professional-access" element={<ProfessionalAccess />} />
        <Route path="/privacy" element={<LegalPlaceholder kind="privacy" />} />
        <Route path="/terms" element={<LegalPlaceholder kind="terms" />} />
        <Route path="/employer-terms" element={<EmployerTerms />} />

        {/* Candidate Side */}
        <Route path="/student" element={<RequireRole allow="student"><StudentShell /></RequireRole>}>
          <Route index element={<StudentOverview />} />
          <Route path="profile" element={<StudentProfile />} />
          <Route path="jobs" element={<StudentJobs />} />
          <Route path="jobs/:jobId" element={<StudentJobDetail />} />
          <Route path="applications" element={<StudentApplications />} />
          <Route path="interviews" element={<StudentInterviews />} />
          <Route path="messages" element={<StudentMessages />} />
          <Route path="online-assessment" element={<AssessmentList kind="oa" />} />
          <Route path="ai-interview" element={<AssessmentList kind="ai_interview" />} />
          <Route path="assessments" element={<Navigate to="/student/online-assessment" replace />} />
          <Route path="session/:sessionId" element={<SessionRouter />} />
          <Route path="human-interview" element={<HumanInterview />} />
          <Route path="scores" element={<Scores />} />
        </Route>

        {/*
          Company Side.

          Two guards, because a work account has two legitimate states. The
          onboarding and invitation routes accept a PENDING account, because
          registering a business and submitting it for verification has to be
          possible before anyone has approved it. Everything else needs an active
          account with an active organization membership.
        */}
        <Route
          path="/company/onboarding"
          element={<RequireWorkAccount><CompanyOnboarding /></RequireWorkAccount>}
        />
        <Route path="/company/join" element={<JoinTeam />} />

        <Route path="/company" element={<RequireCompany><CompanyShell /></RequireCompany>}>
          <Route index element={<CompanyDashboard />} />
          <Route
            path="jobs"
            element={<RequireCapability capability="analytics.view"><CompanyJobs /></RequireCapability>}
          />
          <Route
            path="jobs/new"
            element={<RequireCapability capability="job.write"><CompanyJobEditor /></RequireCapability>}
          />
          <Route
            path="jobs/:jobId"
            element={<RequireCapability capability="job.write"><CompanyJobEditor /></RequireCapability>}
          />
          <Route
            path="applicants"
            element={<RequireCapability capability="applicant.view"><CompanyApplicants /></RequireCapability>}
          />
          <Route
            path="applicants/:applicationId"
            element={<RequireCapability capability="applicant.view"><CompanyApplicantDetail /></RequireCapability>}
          />
          <Route
            path="team"
            element={<RequireCapability capability="org.members"><CompanyTeam /></RequireCapability>}
          />
          <Route path="profile" element={<CompanyProfilePage />} />
          <Route path="settings" element={<CompanySettings />} />
        </Route>

        {/* Still planned */}
        <Route
          path="/interviewer"
          element={
            <RequireRole allow="interviewer">
              <PlannedDashboard
                roleLabel="Interviewer"
                title="Interviewer dashboard"
                intro="This is where you’ll manage your availability and evaluate candidates."
                phase="Phase 3"
                planned={['Interviewer profile and supported tracks', 'Availability settings', 'Matching interview requests', 'Assigned interviews and meeting details', 'Structured evaluation form']}
              />
            </RequireRole>
          }
        />
        <Route
          path="/startup"
          element={
            <RequireRole allow="startup">
              <PlannedDashboard
                roleLabel="Startup"
                title="Startup dashboard"
                intro="This is where you’ll post roles and discover verified early-career talent."
                phase="Phase 4"
                planned={['Startup profile', 'Jobs and internships', 'Verified candidate discovery with filters', 'Shortlists and invitations', 'Recruitment pipeline']}
              />
            </RequireRole>
          }
        />

        {/* Administration */}
        <Route path="/admin" element={<RequireRole allow="admin" loginPath="/admin/login"><AdminShell /></RequireRole>}>
          <Route index element={<AdminOverview />} />
          <Route path="accounts" element={<AdminAccounts />} />
          <Route path="companies" element={<AdminCompanies />} />
          <Route path="jobs" element={<AdminJobs />} />
          <Route path="settings" element={<AdminSettings />} />
          <Route path="question-bank" element={<AdminQuestionBank />} />
          <Route path="api-keys" element={<AdminApiKeys />} />
          <Route path="ai-interviews" element={<AdminAiInterviews />} />
          <Route path="human-interviews" element={<AdminHuman />} />
          <Route path="scores" element={<AdminScores />} />
          <Route path="audit" element={<AdminAudit />} />
        </Route>

        {/* Development-only Company Portal Preview Mode; dead-code eliminated in production */}
        {import.meta.env.DEV && DevCompanyPreview && (
          <Route
            path="/dev/company-preview/*"
            element={
              <Suspense fallback={<div className="p-8 text-sm text-muted">Loading preview…</div>}>
                <DevCompanyPreview />
              </Suspense>
            }
          />
        )}

        <Route path="*" element={<NotFound />} />
      </Routes>
    </PageTransition>
  );
}
