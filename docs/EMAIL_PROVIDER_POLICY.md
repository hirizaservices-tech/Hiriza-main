# HIRIZA email-provider policy

Effective in source from migration `0036_allow_personal_email_for_companies.sql`.

- Students and company users can register and log in with the existing email/password flow using any valid email provider, including Gmail.
- Google OAuth is not enabled by this change.
- Company email confirmation remains required. Company registration also retains the existing verified-phone and Employer Terms requirements.
- Company verification retains the required profile and business-identifier fields enforced by `assert_company_verification_profile_complete`.
- The existing `free_email` classification remains visible to administrators as contextual information; it does not block verification submission or approval.
- Under the existing Company Side MVP rules, supporting document uploads remain optional. The business profile still requires a registration number, identifier type, website, LinkedIn page, registered address, industry, company size, and founding year.

## Deployment

This change adds migration `0036`; it does not rewrite migrations `0001`–`0035` and has not been applied to staging or production by this source change. Apply and verify it on staging first, run the company verification SQL tests, and only then apply it to production.
