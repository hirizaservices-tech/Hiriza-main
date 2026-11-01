-- Hiriza Phase 1b: administrator account management.
-- Accounts for interviewers, companies, and startups are created by an admin through the
-- admin-create-user Edge Function. These two functions let the admin list and suspend them.

create or replace function public.admin_list_accounts()
returns table (
  user_id        uuid,
  email          text,
  full_name      text,
  role           public.app_role,
  account_status public.account_status,
  created_at     timestamptz
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select p.id, p.email, p.full_name, r.role, p.account_status, p.created_at
    from public.profiles p
    join public.user_roles r on r.user_id = p.id
    where r.role <> 'student'
    order by p.created_at desc;
end $$;

-- Suspend, deactivate, or reactivate an account. Admins cannot change their own account or
-- another admin's account through the app. Every change is audited.
create or replace function public.admin_set_account_status(p_user_id uuid, p_status public.account_status)
returns void language plpgsql security definer set search_path = public as $$
declare
  old_status public.account_status;
  target_role public.app_role;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_user_id = auth.uid() then
    raise exception 'you cannot change your own account status' using errcode = '22023';
  end if;

  select p.account_status, r.role into old_status, target_role
  from public.profiles p join public.user_roles r on r.user_id = p.id
  where p.id = p_user_id;

  if not found then
    raise exception 'account not found' using errcode = '22023';
  end if;
  if target_role = 'admin' then
    raise exception 'administrator accounts cannot be changed here' using errcode = '22023';
  end if;

  update public.profiles set account_status = p_status where id = p_user_id;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'account.status_changed', 'profiles', p_user_id::text,
          jsonb_build_object('old', old_status, 'new', p_status, 'role', target_role));
end $$;

revoke execute on function public.admin_list_accounts() from public, anon;
revoke execute on function public.admin_set_account_status(uuid, public.account_status) from public, anon;
grant execute on function public.admin_list_accounts() to authenticated;
grant execute on function public.admin_set_account_status(uuid, public.account_status) to authenticated;
