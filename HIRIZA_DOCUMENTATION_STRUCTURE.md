# HIRIZA — Documentation Structure

**Date:** 2026-12-13

---

## 1. Final Root Documentation Structure

| Root File | Role | Status |
|---|---|---|
| `README.md` | Project overview, local setup, scripts, and links to canonical docs | **Retained & Updated** |
| `INTEGRATION_CONTRACT.md` | Mandatory shared database schema, capability matrix, privacy & consent rules | **Retained** |
| `STAGING_SETUP.md` | Step-by-step Windows CMD staging & production Supabase deployment guide | **Retained** |
| `PHASE_REGISTER.md` | Detailed phase-by-phase build register and scope decisions | **Retained** |
| `HIRIZA_FRONTEND_FINAL_REPORT.md` | Consolidated frontend architecture, Trust Violet Pro UI, Company Side QA, and bug audit | **New (Consolidated)** |
| `HIRIZA_BACKEND_TECHNICAL_REFERENCE.md` | Consolidated backend audit, acceptance status, and complete RPC/Edge Function response reference | **New (Consolidated)** |
| `HIRIZA_PERFORMANCE_REPORT.md` | Consolidated 34-index plan, N+1 SQL remediation (`0035`), and frontend caching/optimistic update report | **New (Consolidated)** |
| `HIRIZA_FINAL_STABILIZATION_REPORT.md` | Final stabilization testing, fixes, cleanup, and verification results | **New (Required Report)** |
| `HIRIZA_DOCUMENTATION_STRUCTURE.md` | Documentation inventory and consolidation map (this file) | **New (Required Report)** |
| `HIRIZA_SECURITY_AUDIT.md` | Confidential file, `.gitignore`, credential, and dependency security audit | **New (Required Report)** |
| `HIRIZA_COMPANY_PREVIEW_ACCESS.md` | Local & team access guide for `/dev/company-preview` | **New (Required Report)** |

Subdirectory docs (`docs/EMAIL_DELIVERY.md`, `docs/EMAIL_PROVIDER_POLICY.md`, `docs/SECURITY_AUDIT_2026-11-23.md`, `docs/WEBHOOKS.md`, and `docs/history/*`) remain intact.

---

## 2. Original Root Files Merged & Deleted

| Deleted Root File | Merged Into | Reason |
|---|---|---|
| `COMPANY_SIDE_DELIVERY.md` | Already archived in `docs/history/COMPANY_SIDE_DELIVERY.md` | Byte-for-byte duplicate in root |
| `HIRIZA_FIXES_AND_VERIFICATION_REPORT.md` | Already archived in `docs/history/HIRIZA_FIXES_AND_VERIFICATION_REPORT.md` | Byte-for-byte duplicate in root |
| `HIRIZA_UI_RELEASE_NOTES.md` | Already archived in `docs/history/HIRIZA_UI_RELEASE_NOTES.md` | Byte-for-byte duplicate in root |
| `RELEASE_VERIFICATION.md` | Already archived in `docs/history/RELEASE_VERIFICATION.md` | Byte-for-byte duplicate in root |
| `HIRIZA_COMPANY_PREVIEW_VERIFICATION.md` | `HIRIZA_FRONTEND_FINAL_REPORT.md` | Consolidated into single frontend report |
| `HIRIZA_COMPANY_SIDE_FINAL_QA_REPORT.md` | `HIRIZA_FRONTEND_FINAL_REPORT.md` | Consolidated into single frontend report |
| `HIRIZA_FRONTEND_IMPLEMENTATION_REPORT.md` | `HIRIZA_FRONTEND_FINAL_REPORT.md` | Consolidated into single frontend report |
| `HIRIZA_FRONTEND_REDESIGN_AND_VERIFICATION_REPORT.md` | `HIRIZA_FRONTEND_FINAL_REPORT.md` | Consolidated into single frontend report |
| `HIRIZA_FRONTEND_BUG_AUDIT.md` | `HIRIZA_FRONTEND_FINAL_REPORT.md` | Consolidated into single frontend report |
| `BACKEND_AUDIT_REPORT.md` | `HIRIZA_BACKEND_TECHNICAL_REFERENCE.md` | Consolidated into single backend reference |
| `Backend_Response_Data.md` | `HIRIZA_BACKEND_TECHNICAL_REFERENCE.md` | Consolidated into single backend reference |
| `HIRIZA_BACKEND_ACCEPTANCE_2026-11-30.md` | `HIRIZA_BACKEND_TECHNICAL_REFERENCE.md` | Consolidated into single backend reference |
| `PERFORMANCE_INDEX_PLAN.md` | `HIRIZA_PERFORMANCE_REPORT.md` | Consolidated into single performance report |
| `PERFORMANCE_REMEDIATION_REPORT.md` | `HIRIZA_PERFORMANCE_REPORT.md` | Consolidated into single performance report |
| `HIRIZA_DOCUMENTATION_CLEANUP_REPORT.md` | `HIRIZA_DOCUMENTATION_STRUCTURE.md` | Superseded by this complete documentation structure |
