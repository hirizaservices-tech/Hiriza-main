import { PageTransition } from './components/transitions';
import { Navigate, Route, Routes } from 'react-router-dom';
import { RequireRole } from './auth/RequireRole';
import Landing from './pages/Landing';
import AuthPage from './pages/AuthPage';
import ProfessionalAccess from './pages/ProfessionalAccess';
import LegalPlaceholder from './pages/LegalPlaceholder';
import NotFound from './pages/NotFound';
import StudentShell from './pages/student/StudentShell';
import StudentOverview from './pages/student/StudentOverview';
import StudentProfile from './pages/student/StudentProfile';
import AssessmentList from './pages/student/AssessmentList';
import SessionRouter from './pages/student/SessionRouter';
import HumanInterview from './pages/student/HumanInterview';
import Scores from './pages/student/Scores';
import AdminShell from './pages/admin/AdminShell';
import AdminOverview from './pages/admin/AdminOverview';
import AdminAccounts from './pages/admin/AdminAccounts';
import AdminSettings from './pages/admin/AdminSettings';
import AdminQuestionBank from './pages/admin/AdminQuestionBank';
import AdminApiKeys from './pages/admin/AdminApiKeys';
import AdminAiInterviews from './pages/admin/AdminAiInterviews';
import AdminHuman from './pages/admin/AdminHuman';
import AdminScores from './pages/admin/AdminScores';
import AdminAudit from './pages/admin/AdminAudit';
import PlannedDashboard from './pages/dashboards/PlannedDashboard';

export default function App() {
  return (
    <PageTransition>
    <Routes>
      <Route path="/" element={<Landing />} />
      <Route path="/login" element={<AuthPage mode="login" />} />
      <Route path="/get-started" element={<AuthPage mode="signup" />} />
      <Route path="/admin/login" element={<AuthPage mode="login" fixedRole="admin" />} />
      <Route path="/professional-access" element={<ProfessionalAccess />} />
      <Route path="/privacy" element={<LegalPlaceholder kind="privacy" />} />
      <Route path="/terms" element={<LegalPlaceholder kind="terms" />} />

      <Route path="/student" element={<RequireRole allow="student"><StudentShell /></RequireRole>}>
        <Route index element={<StudentOverview />} />
        <Route path="profile" element={<StudentProfile />} />
        <Route path="online-assessment" element={<AssessmentList kind="oa" />} />
        <Route path="ai-interview" element={<AssessmentList kind="ai_interview" />} />
        <Route path="assessments" element={<Navigate to="/student/online-assessment" replace />} />
        <Route path="session/:sessionId" element={<SessionRouter />} />
        <Route path="human-interview" element={<HumanInterview />} />
        <Route path="scores" element={<Scores />} />
      </Route>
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
        path="/company"
        element={
          <RequireRole allow="company">
            <PlannedDashboard
              roleLabel="Company"
              title="Company dashboard"
              intro="This is where you’ll post opportunities and discover verified candidates."
              phase="Phase 4"
              planned={['Company profile', 'Jobs and internships', 'Verified candidate discovery with filters', 'Shortlists and invitations', 'Recruitment pipeline']}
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
      <Route path="/admin" element={<RequireRole allow="admin" loginPath="/admin/login"><AdminShell /></RequireRole>}>
        <Route index element={<AdminOverview />} />
        <Route path="accounts" element={<AdminAccounts />} />
        <Route path="settings" element={<AdminSettings />} />
        <Route path="question-bank" element={<AdminQuestionBank />} />
        <Route path="api-keys" element={<AdminApiKeys />} />
        <Route path="ai-interviews" element={<AdminAiInterviews />} />
        <Route path="human-interviews" element={<AdminHuman />} />
        <Route path="scores" element={<AdminScores />} />
        <Route path="audit" element={<AdminAudit />} />
      </Route>
      <Route path="*" element={<NotFound />} />
    </Routes>
    </PageTransition>
  );
}
