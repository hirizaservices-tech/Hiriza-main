-- ONE-TIME ADMIN BOOTSTRAP (run manually in the Supabase SQL editor, which uses a trusted server-side role).
-- 1. In Supabase Dashboard > Authentication > Users, create the administrator user (or let them sign up).
-- 2. Replace the email below, then run this script.
-- There is deliberately no public admin registration and no endpoint that grants this role to clients.
update public.user_roles
set role = 'admin'
where user_id = (select id from auth.users where email = 'REPLACE-WITH-ADMIN-EMAIL');

insert into public.audit_logs (action, entity_type, details)
values ('admin.bootstrap', 'user_roles', jsonb_build_object('note', 'First administrator granted via SQL editor'));
