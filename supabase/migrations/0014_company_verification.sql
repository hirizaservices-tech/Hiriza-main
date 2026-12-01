-- Hiriza Company Side, Phase 3: company verification.
--
-- Decision recorded with the product owner (2026-11-22): a free mailbox
-- (gmail.com and the like) is ALLOWED at signup, and flagged to the
-- administrator together with any mismatch between the email domain and the
-- company website. Signals inform the reviewer; they never approve or reject
-- on their own.
--
-- Also adds a full submission history: every request for verification is kept
-- with a snapshot of what was submitted and the decision taken, so a
-- resubmission after a rejection can be compared with the earlier attempt.

-- ---------------------------------------------------------------------------
-- Free mailbox providers. A table, so the list can be extended without a code change.
-- ---------------------------------------------------------------------------
create table public.free_email_domains (
  domain text primary key check (domain = lower(domain) and domain ~ '^[a-z0-9.-]+\.[a-z]{2,}$')
);
insert into public.free_email_domains (domain) values
  ('gmail.com'), ('googlemail.com'), ('yahoo.com'), ('yahoo.co.in'), ('ymail.com'),
  ('outlook.com'), ('hotmail.com'), ('live.com'), ('msn.com'), ('aol.com'),
  ('icloud.com'), ('me.com'), ('proton.me'), ('protonmail.com'), ('rediffmail.com'),
  ('zoho.com'), ('zohomail.in'), ('mail.com'), ('gmx.com'), ('gmx.net'), ('yandex.com'),
  ('tutanota.com'), ('fastmail.com')
on conflict do nothing;
alter table public.free_email_domains enable row level security;
create policy free_email_domains_read on public.free_email_domains for select using (true);
grant select on public.free_email_domains to authenticated;

-- ---------------------------------------------------------------------------
-- Domain helpers
-- ---------------------------------------------------------------------------
create or replace function public.email_domain(p_email text)
returns text language sql immutable set search_path = public as $$
  select nullif(lower(btrim(split_part(coalesce(p_email, ''), '@', 2))), '')
$$;

-- "https://www.Careers.Acme.co.in:8443/jobs?x=1" -> "careers.acme.co.in"
create or replace function public.url_host(p_url text)
returns text language sql immutable set search_path = public as $$
  select nullif(
    regexp_replace(
      split_part(split_part(split_part(lower(regexp_replace(btrim(coalesce(p_url, '')), '^[a-z]+://', '', 'i')),
                                       '/', 1), '?', 1), ':', 1),
      '^www\.', ''),
    '')
$$;

-- True when the email domain is the website host or a parent of it, or the
-- website host is a subdomain of the email domain. "acme.co.in" matches
-- "careers.acme.co.in" and the other way round; "acme.com" does not match
-- "notacme.com".
create or replace function public.domains_match(p_email_domain text, p_host text)
returns boolean language sql immutable set search_path = public as $$
  select p_email_domain is not null and p_host is not null and (
    p_email_domain = p_host
    or p_host like '%.' || p_email_domain
    or p_email_domain like '%.' || p_host
  )
$$;

-- Everything the reviewer should look at, computed from current data.
create or replace function public.organization_verification_signals(p_org uuid)
returns jsonb language plpgsql stable security definer set search_path = public, auth as $$
declare
  o public.organizations;
  v_owner_email text;
  v_owner_confirmed boolean;
  v_email_domain text;
  v_host text;
  v_kinds text[];
begin
  select * into o from public.organizations where id = p_org;
  if not found then return null; end if;

  select lower(u.email), u.email_confirmed_at is not null
    into v_owner_email, v_owner_confirmed
    from public.organization_members m
    join auth.users u on u.id = m.user_id
   where m.org_id = p_org and m.role = 'owner' and m.status = 'active'
   limit 1;

  v_email_domain := public.email_domain(v_owner_email);
  v_host := public.url_host(o.website_url);
  select coalesce(array_agg(distinct d.kind order by d.kind), '{}') into v_kinds
    from public.organization_documents d where d.org_id = p_org;

  return jsonb_build_object(
    'owner_email', v_owner_email,
    'owner_email_confirmed', coalesce(v_owner_confirmed, false),
    'owner_email_domain', v_email_domain,
    'free_email', exists (select 1 from public.free_email_domains f where f.domain = v_email_domain),
    'website_host', v_host,
    'email_matches_website', public.domains_match(v_email_domain, v_host),
    'contact_email_matches_website', public.domains_match(public.email_domain(o.contact_email), v_host),
    'has_registration_number', coalesce(btrim(o.registration_number), '') <> '',
    'has_business_id_type', o.business_id_type is not null,
    'has_registered_address', coalesce(btrim(o.registered_address_line1), '') <> ''
                              and coalesce(btrim(o.registered_country), '') <> '',
    'document_kinds', to_jsonb(v_kinds),
    'has_domain_proof', 'domain_proof' = any (v_kinds),
    -- Warnings, in the order a reviewer should read them.
    'warnings', to_jsonb(array_remove(array[
      case when exists (select 1 from public.free_email_domains f where f.domain = v_email_domain)
           then 'The owner registered with a free email provider (' || v_email_domain || ').' end,
      case when v_host is not null and v_email_domain is not null
                and not public.domains_match(v_email_domain, v_host)
                and not exists (select 1 from public.free_email_domains f where f.domain = v_email_domain)
           then 'The owner''s email domain (' || v_email_domain || ') does not match the website (' || v_host || ').' end,
      case when v_host is null then 'No company website.' end,
      case when o.business_id_type is null then 'The type of business identifier is not stated.' end,
      case when coalesce(btrim(o.registered_address_line1), '') = '' then 'No registered office address.' end,
      case when not ('domain_proof' = any (v_kinds))
                and (exists (select 1 from public.free_email_domains f where f.domain = v_email_domain)
                     or not public.domains_match(v_email_domain, v_host))
           then 'No proof of domain ownership, although the email does not prove it either.' end
    ], null))
  );
end $$;

-- ---------------------------------------------------------------------------
-- Submission history
-- ---------------------------------------------------------------------------
create table public.verification_submissions (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references public.organizations (id) on delete cascade,
  attempt       int not null check (attempt >= 1),
  submitted_by  uuid references auth.users (id) on delete set null,
  submitted_at  timestamptz not null default now(),
  -- What the reviewer saw: the business details and the signals at that moment.
  snapshot      jsonb not null,
  signals       jsonb not null,
  document_count int not null default 0,
  decision      text not null default 'pending'
                  check (decision in ('pending', 'verified', 'rejected', 'withdrawn', 'reset')),
  decided_by    uuid references auth.users (id) on delete set null,
  decided_at    timestamptz,
  decision_note text check (decision_note is null or char_length(decision_note) <= 1000),
  unique (org_id, attempt)
);
create index verification_submissions_org on public.verification_submissions (org_id, attempt desc);
-- At most one open submission per organization.
create unique index verification_submissions_one_open
  on public.verification_submissions (org_id) where decision = 'pending';

alter table public.verification_submissions enable row level security;
create policy vs_select_org on public.verification_submissions for select
  using (public.org_can(org_id, 'org.profile'));
create policy vs_select_admin on public.verification_submissions for select
  using (public.is_admin());
grant select on public.verification_submissions to authenticated;
revoke insert, update, delete on public.verification_submissions from anon, authenticated;

-- Written by a trigger on the status change itself, so the history cannot be
-- skipped by any code path that changes verification status.
create or replace function public.track_verification_submission()
returns trigger language plpgsql security definer set search_path = public as $$
declare v_attempt int;
begin
  if new.verification_status is not distinct from old.verification_status then
    return new;
  end if;

  if new.verification_status = 'pending' then
    select coalesce(max(attempt), 0) + 1 into v_attempt
      from public.verification_submissions where org_id = new.id;
    insert into public.verification_submissions (
      org_id, attempt, submitted_by, snapshot, signals, document_count
    ) values (
      new.id, v_attempt, auth.uid(),
      jsonb_build_object(
        'name', new.name, 'legal_name', new.legal_name, 'website_url', new.website_url,
        'business_id_type', new.business_id_type, 'registration_number', new.registration_number,
        'tax_id', new.tax_id,
        'registered_address', concat_ws(', ', new.registered_address_line1, new.registered_address_line2,
                                        new.registered_city, new.registered_state,
                                        new.registered_postal_code, new.registered_country)),
      public.organization_verification_signals(new.id),
      (select count(*) from public.organization_documents d where d.org_id = new.id)
    );
  elsif old.verification_status = 'pending' then
    update public.verification_submissions
       set decision = case new.verification_status
                        when 'verified' then 'verified'
                        when 'rejected' then 'rejected'
                        else 'reset' end,
           decided_by = auth.uid(),
           decided_at = now(),
           decision_note = new.verification_note
     where org_id = new.id and decision = 'pending';
  end if;
  return new;
end $$;
create trigger organizations_track_verification
  after update of verification_status on public.organizations
  for each row execute function public.track_verification_submission();

-- ---------------------------------------------------------------------------
-- Submitting, withdrawing, resubmitting
-- ---------------------------------------------------------------------------

-- Migration 0008's rules, unchanged, plus: a confirmed owner email. The signals
-- are captured by the trigger above.
create or replace function public.company_submit_verification(p_org uuid)
returns void language plpgsql security definer set search_path = public as $$
declare o public.organizations;
begin
  perform public.require_org_capability(p_org, 'org.profile');
  if not public.my_email_confirmed() then
    raise exception 'Confirm your email address before requesting verification.' using errcode = 'GZ001';
  end if;
  select * into o from public.organizations where id = p_org for update;

  if o.verification_status = 'verified' then
    raise exception 'This organization is already verified.' using errcode = 'GZ001';
  end if;
  if o.verification_status = 'pending' then
    raise exception 'Your verification request is already being reviewed.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.registration_number), '') = '' then
    raise exception 'Add your business registration number before requesting verification.' using errcode = 'GZ001';
  end if;
  if coalesce(btrim(o.website_url), '') = '' then
    raise exception 'Add your company website before requesting verification.' using errcode = 'GZ001';
  end if;
  if not exists (select 1 from public.organization_documents d where d.org_id = p_org) then
    raise exception 'Upload at least one business document before requesting verification.' using errcode = 'GZ001';
  end if;

  update public.organizations
     set verification_status = 'pending',
         verification_submitted_at = now(),
         verification_note = null
   where id = p_org;

  perform public.org_audit(p_org, 'organization.verification_requested', 'organizations', p_org::text,
    jsonb_build_object('resubmission', o.verification_status = 'rejected'));
end $$;

-- A company can pull a pending request back to fix something, rather than wait
-- for a rejection.
create or replace function public.company_withdraw_verification(p_org uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'org.profile');
  if (select verification_status from public.organizations where id = p_org) <> 'pending' then
    raise exception 'There is no request under review to withdraw.' using errcode = 'GZ001';
  end if;
  update public.organizations set verification_status = 'unverified' where id = p_org;
  update public.verification_submissions
     set decision = 'withdrawn', decided_at = now(), decided_by = auth.uid()
   where org_id = p_org and decision in ('pending', 'reset')
     and attempt = (select max(attempt) from public.verification_submissions where org_id = p_org);
  perform public.org_audit(p_org, 'organization.verification_withdrawn', 'organizations', p_org::text, '{}'::jsonb);
end $$;

-- The organization's own view of its verification history.
create or replace function public.company_verification_history(p_org uuid)
returns table (
  attempt int, submitted_at timestamptz, decision text, decided_at timestamptz,
  decision_note text, document_count int, snapshot jsonb
)
language plpgsql stable security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'org.profile');
  return query
    select s.attempt, s.submitted_at, s.decision, s.decided_at, s.decision_note,
           s.document_count, s.snapshot
      from public.verification_submissions s
     where s.org_id = p_org
     order by s.attempt desc;
end $$;

-- ---------------------------------------------------------------------------
-- Administrator review
-- ---------------------------------------------------------------------------

-- Everything a reviewer needs for one organization, in one call.
create or replace function public.admin_get_organization_review(p_org uuid)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'organization', (select to_jsonb(o) from public.organizations o where o.id = p_org),
    'signals', public.organization_verification_signals(p_org),
    'documents', coalesce((select jsonb_agg(jsonb_build_object(
                    'id', d.id, 'kind', d.kind, 'file_path', d.file_path,
                    'original_name', d.original_name, 'created_at', d.created_at)
                    order by d.created_at desc)
                  from public.organization_documents d where d.org_id = p_org), '[]'::jsonb),
    'history', coalesce((select jsonb_agg(jsonb_build_object(
                    'attempt', s.attempt, 'submitted_at', s.submitted_at, 'decision', s.decision,
                    'decided_at', s.decided_at, 'decision_note', s.decision_note,
                    'snapshot', s.snapshot, 'signals', s.signals, 'document_count', s.document_count)
                    order by s.attempt desc)
                  from public.verification_submissions s where s.org_id = p_org), '[]'::jsonb),
    'locations', coalesce((select jsonb_agg(to_jsonb(l))
                  from public.organization_locations l where l.org_id = p_org), '[]'::jsonb)
  );
end $$;

-- Warning counts for the admin list, so the queue can show which requests need a closer look.
create or replace function public.admin_organization_flags(p_status public.org_verification_status default null)
returns table (org_id uuid, free_email boolean, email_matches_website boolean,
               warning_count int, attempt_count int)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select o.id,
           coalesce((sig ->> 'free_email')::boolean, false),
           coalesce((sig ->> 'email_matches_website')::boolean, false),
           coalesce(jsonb_array_length(sig -> 'warnings'), 0),
           (select count(*)::int from public.verification_submissions s where s.org_id = o.id)
      from public.organizations o
      cross join lateral (select public.organization_verification_signals(o.id) as sig) x
     where p_status is null or o.verification_status = p_status;
end $$;

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
revoke execute on function
  public.organization_verification_signals(uuid), public.track_verification_submission(),
  public.company_withdraw_verification(uuid), public.company_verification_history(uuid),
  public.admin_get_organization_review(uuid),
  public.admin_organization_flags(public.org_verification_status)
  from public, anon, authenticated;
grant execute on function
  public.company_withdraw_verification(uuid), public.company_verification_history(uuid),
  public.admin_get_organization_review(uuid),
  public.admin_organization_flags(public.org_verification_status)
  to authenticated;
grant execute on function public.email_domain(text), public.url_host(text),
  public.domains_match(text, text) to authenticated;
