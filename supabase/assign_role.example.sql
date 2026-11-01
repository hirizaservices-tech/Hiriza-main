-- FALLBACK ONLY (use this if the admin-create-user Edge Function is not deployed yet).
-- 1. Supabase Dashboard > Authentication > Users > Add user (tick "Auto Confirm User"). Give them an email and password.
-- 2. Edit the email and role below, then run this in the SQL Editor.
update public.user_roles
set role = 'company'                       -- interviewer | company | startup
where user_id = (select id from auth.users where email = 'REPLACE-WITH-USER-EMAIL');

update public.profiles
set full_name = 'REPLACE WITH NAME', account_status = 'active'
where id = (select id from auth.users where email = 'REPLACE-WITH-USER-EMAIL');

insert into public.audit_logs (action, entity_type, details)
values ('account.created_manually', 'user_roles', jsonb_build_object('note', 'Role assigned via SQL editor'));
