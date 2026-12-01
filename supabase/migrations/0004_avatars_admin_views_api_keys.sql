-- Hiriza Phase 2b:
--  1. Profile pictures (private storage).
--  2. Human-interview eligibility counts only the student's CURRENT track.
--  3. Administrators no longer read student profile details. They see assessment data through
--     anonymous views that show a short candidate code, never a name, email, college, or resume.
--  4. API keys pasted by an administrator are stored encrypted in Supabase Vault. They are never
--     returned to any browser after saving. Only the service role (Edge Functions) can read them.

-- ---------------------------------------------------------------------------
-- 1. Profile pictures
-- ---------------------------------------------------------------------------
alter table public.student_profiles
  add column avatar_path text
  check (avatar_path is null or avatar_path like user_id::text || '/%');

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', false, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;

create policy avatars_select_own on storage.objects for select
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy avatars_insert_own on storage.objects for insert
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and public.is_active_student());
create policy avatars_update_own on storage.objects for update
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text and public.is_active_student());
create policy avatars_delete_own on storage.objects for delete
  using (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

-- ---------------------------------------------------------------------------
-- 2. Eligibility is per track. Old results stay in the student's history but only the
--    AI interview results for the CURRENT track can make them eligible.
-- ---------------------------------------------------------------------------
create or replace function public.get_my_eligibility()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_threshold numeric := public.get_setting_number('ai_eligibility_threshold', 70);
  v_track uuid;
  v_best numeric;
  v_demo boolean;
begin
  if not public.is_active_student() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select career_track_id into v_track from public.student_profiles where user_id = auth.uid();
  if v_track is null then
    return jsonb_build_object('state', 'pending', 'best_ai_score', null, 'threshold', v_threshold,
                              'only_simulated_results', false, 'track_selected', false);
  end if;

  select max(r.score) into v_best
    from public.assessment_results r
    join public.assessment_sessions s on s.id = r.session_id
    join public.assessment_templates t on t.id = s.template_id
   where r.student_id = auth.uid() and t.kind = 'ai_interview' and t.career_track_id = v_track and not r.is_demo;

  select exists (
    select 1 from public.assessment_results r
      join public.assessment_sessions s on s.id = r.session_id
      join public.assessment_templates t on t.id = s.template_id
     where r.student_id = auth.uid() and t.kind = 'ai_interview' and t.career_track_id = v_track and r.is_demo
  ) into v_demo;

  return jsonb_build_object(
    'state', case when v_best is null then 'pending' when v_best >= v_threshold then 'eligible' else 'not_yet' end,
    'best_ai_score', v_best,
    'threshold', v_threshold,
    'only_simulated_results', v_best is null and v_demo,
    'track_selected', true
  );
end $$;

-- ---------------------------------------------------------------------------
-- 3. Administrators do not read student profile details.
-- ---------------------------------------------------------------------------
drop policy if exists profiles_select_admin on public.profiles;
drop policy if exists sessions_select_admin on public.assessment_sessions;
drop policy if exists results_select_admin on public.assessment_results;

insert into public.platform_settings (key, value, description)
values ('anon_salt', to_jsonb(gen_random_uuid()::text), 'Internal. Salt for anonymous candidate codes. Not editable.')
on conflict (key) do nothing;

-- A stable, anonymous code such as C-3FA9B2. The same student always gets the same code.
create or replace function public.candidate_code(p_student uuid)
returns text language sql stable security definer set search_path = public as $$
  select 'C-' || upper(substr(md5(p_student::text || coalesce((select value #>> '{}' from public.platform_settings where key = 'anon_salt'), '')), 1, 6))
$$;

-- Attempts (online assessments and AI interviews) with no personal details.
create or replace function public.admin_list_attempts(p_kind public.assessment_kind default null, p_limit int default 200)
returns table (
  candidate_code   text,
  track_name       text,
  kind             public.assessment_kind,
  status           public.assessment_status,
  started_at       timestamptz,
  submitted_at     timestamptz,
  score            numeric,
  provider         text,
  is_demo          boolean,
  dimension_scores jsonb
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select public.candidate_code(s.student_id), ct.name, t.kind, s.status, s.started_at, s.submitted_at,
           r.score, r.provider, r.is_demo, r.dimension_scores
      from public.assessment_sessions s
      join public.assessment_templates t on t.id = s.template_id
      join public.career_tracks ct on ct.id = t.career_track_id
      left join public.assessment_results r on r.session_id = s.id
     where p_kind is null or t.kind = p_kind
     order by s.started_at desc
     limit least(greatest(p_limit, 1), 500);
end $$;

create or replace function public.admin_score_summary()
returns table (track_name text, kind public.assessment_kind, attempts int, scored int, avg_score numeric, simulated int)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select ct.name, t.kind, count(*)::int, count(r.id)::int,
           round(avg(r.score) filter (where not r.is_demo), 1),
           (count(r.id) filter (where r.is_demo))::int
      from public.assessment_sessions s
      join public.assessment_templates t on t.id = s.template_id
      join public.career_tracks ct on ct.id = t.career_track_id
      left join public.assessment_results r on r.session_id = s.id
     group by ct.name, ct.sort_order, t.kind
     order by ct.sort_order, t.kind;
end $$;

-- ---------------------------------------------------------------------------
-- 4. API keys (encrypted in Supabase Vault)
-- ---------------------------------------------------------------------------
do $$ begin
  if not exists (select 1 from pg_namespace where nspname = 'vault') then
    create extension supabase_vault;
  end if;
end $$;

create table public.integration_keys (
  provider        text primary key check (provider in ('anthropic', 'gemini')),
  vault_secret_id uuid not null,
  last4           text not null,
  updated_by      uuid references auth.users (id),
  updated_at      timestamptz not null default now()
);
alter table public.integration_keys enable row level security;   -- no policies: no client access at all
revoke all on public.integration_keys from anon, authenticated;

create or replace function public.admin_save_api_key(p_provider text, p_secret text)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_secret text := btrim(coalesce(p_secret, ''));
  v_id uuid;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_provider not in ('anthropic', 'gemini') then
    raise exception 'unknown provider' using errcode = '22023';
  end if;
  if char_length(v_secret) < 20 or char_length(v_secret) > 300 or v_secret ~ '\s' then
    raise exception 'That doesn’t look like an API key.' using errcode = '22023';
  end if;

  select vault_secret_id into v_id from public.integration_keys where provider = p_provider;
  if found then
    perform vault.update_secret(v_id, v_secret);
  else
    v_id := vault.create_secret(v_secret, 'hiriza_' || p_provider, 'Hiriza API key for ' || p_provider);
  end if;

  insert into public.integration_keys (provider, vault_secret_id, last4, updated_by, updated_at)
  values (p_provider, v_id, right(v_secret, 4), auth.uid(), now())
  on conflict (provider) do update
    set vault_secret_id = excluded.vault_secret_id, last4 = excluded.last4,
        updated_by = excluded.updated_by, updated_at = excluded.updated_at;

  -- The audit record names the provider only. The key itself is never logged.
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'api_key.saved', 'integration_keys', p_provider, jsonb_build_object('provider', p_provider));
end $$;

create or replace function public.admin_list_api_keys()
returns table (provider text, last4 text, updated_at timestamptz)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query select k.provider, k.last4, k.updated_at from public.integration_keys k order by k.provider;
end $$;

create or replace function public.admin_delete_api_key(p_provider text)
returns void language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select vault_secret_id into v_id from public.integration_keys where provider = p_provider;
  if not found then return; end if;
  delete from vault.secrets where id = v_id;
  delete from public.integration_keys where provider = p_provider;
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'api_key.deleted', 'integration_keys', p_provider, jsonb_build_object('provider', p_provider));
end $$;

-- Only the trusted service role (Edge Functions) can read a decrypted key.
create or replace function public.get_api_key(p_provider text)
returns text language sql stable security definer set search_path = public as $$
  select d.decrypted_secret
    from public.integration_keys k
    join vault.decrypted_secrets d on d.id = k.vault_secret_id
   where k.provider = p_provider
$$;

-- AI interviews can now be scored by either supported provider.
create or replace function public.record_ai_result(
  p_session_id uuid, p_score numeric, p_dims jsonb, p_feedback text,
  p_rubric text, p_provider text, p_is_demo boolean
) returns void language plpgsql security definer set search_path = public as $$
declare s public.assessment_sessions;
begin
  select * into s from public.assessment_sessions where id = p_session_id for update;
  if not found or s.status <> 'scoring' then
    raise exception 'session is not awaiting a score' using errcode = '22023';
  end if;
  if p_score is null or p_score < 0 or p_score > 100 then
    raise exception 'score out of range' using errcode = '22023';
  end if;
  if p_provider not in ('anthropic', 'gemini', 'demo') then
    raise exception 'unknown provider' using errcode = '22023';
  end if;
  -- A result from the demo provider is always flagged as simulated, whatever the caller says.
  insert into public.assessment_results (session_id, student_id, score, dimension_scores, feedback, rubric_version, provider, is_demo)
  values (s.id, s.student_id, p_score, coalesce(p_dims, '{}'::jsonb), p_feedback, p_rubric, p_provider, p_provider = 'demo');
  update public.assessment_sessions set status = 'scored' where id = s.id;
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.candidate_code(uuid), public.admin_list_attempts(public.assessment_kind, int), public.admin_score_summary(),
  public.admin_save_api_key(text, text), public.admin_list_api_keys(), public.admin_delete_api_key(text),
  public.get_api_key(text), public.get_my_eligibility(),
  public.record_ai_result(uuid, numeric, jsonb, text, text, text, boolean)
  from public, anon, authenticated;
grant execute on function
  public.admin_list_attempts(public.assessment_kind, int), public.admin_score_summary(),
  public.admin_save_api_key(text, text), public.admin_list_api_keys(), public.admin_delete_api_key(text),
  public.get_my_eligibility()
  to authenticated;
grant execute on function public.get_api_key(text), public.record_ai_result(uuid, numeric, jsonb, text, text, text, boolean)
  to service_role;
