-- Hiriza Phase 4a: organizations, membership roles, and business verification.
--
-- WHY THIS MIGRATION EXISTS
-- The Company Side is multi-tenant. A "work account" is an auth user whose platform role is
-- 'company'; the data they can reach is decided by their MEMBERSHIP of an organization, never by
-- the role claim alone. Email confirmation therefore grants nothing: a work account starts
-- 'pending' and stays powerless until an administrator verifies the business.
--
-- BACKWARD COMPATIBILITY
--  * public.handle_new_user() keeps giving every ordinary signup the 'student' role and an
--    'active' status, exactly as before. Only a signup that explicitly asks for a work account
--    takes the new branch, so existing Candidate Side behaviour and tests are untouched.
--  * Nothing in migrations 0001-0007 is dropped or redefined.

-- ---------------------------------------------------------------------------
-- Types
-- ---------------------------------------------------------------------------

-- Organization-level membership roles, ordered from most to least privileged.
create type public.org_role as enum (
  'owner',
  'company_admin',
  'recruiter',
  'hiring_manager',
  'interviewer',
  'analyst'
);

create type public.org_verification_status as enum ('unverified', 'pending', 'verified', 'rejected');
create type public.org_member_status       as enum ('invited', 'active', 'suspended', 'removed');

-- The account kind chosen at registration. Stored for reporting only; it confers no privilege.
create type public.account_kind as enum ('personal', 'work');

-- ---------------------------------------------------------------------------
-- Registration: distinguish a personal account from a work account
-- ---------------------------------------------------------------------------
alter table public.profiles
  add column account_kind public.account_kind not null default 'personal';

-- Every new auth user still becomes an ACTIVE STUDENT unless the signup explicitly asked for a
-- work account. A work account is created as 'company' + 'pending': it can sign in, create an
-- organization, and submit business verification, and can do nothing else until an administrator
-- approves it. The role is never read from client metadata for anything else, and 'admin' can
-- never be requested this way.
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  v_requested text := lower(coalesce(new.raw_user_meta_data ->> 'account_kind', 'personal'));
  v_is_work   boolean := v_requested = 'work';
  v_name      text := nullif(btrim(coalesce(new.raw_user_meta_data ->> 'full_name', '')), '');
begin
  insert into public.profiles (id, email, phone, full_name, account_kind, account_status)
  values (
    new.id,
    new.email,
    new.phone,
    left(v_name, 120),
    case when v_is_work then 'work' else 'personal' end::public.account_kind,
    case when v_is_work then 'pending' else 'active' end::public.account_status
  );

  insert into public.user_roles (user_id, role)
  values (new.id, case when v_is_work then 'company' else 'student' end::public.app_role);

  return new;
end $$;

-- ---------------------------------------------------------------------------
-- Organizations
-- ---------------------------------------------------------------------------
create table public.organizations (
  id                   uuid primary key default gen_random_uuid(),
  slug                 text not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,58}[a-z0-9]$'),
  name                 text not null check (char_length(btrim(name)) between 2 and 160),
  legal_name           text check (legal_name is null or char_length(legal_name) <= 200),
  tagline              text check (tagline is null or char_length(tagline) <= 200),
  description          text check (description is null or char_length(description) <= 4000),
  industry             text check (industry is null or char_length(industry) <= 120),
  company_size         text check (company_size is null or company_size in ('1-10','11-50','51-200','201-500','501-1000','1001-5000','5000+')),
  founded_year         int  check (founded_year is null or founded_year between 1800 and 2100),
  website_url          text check (website_url  is null or (website_url  ~* '^https?://' and char_length(website_url)  <= 300)),
  linkedin_url         text check (linkedin_url is null or (linkedin_url ~* '^https?://' and char_length(linkedin_url) <= 300)),
  careers_url          text check (careers_url  is null or (careers_url  ~* '^https?://' and char_length(careers_url)  <= 300)),
  contact_email        text check (contact_email is null or (contact_email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' and char_length(contact_email) <= 200)),
  contact_phone        text check (contact_phone is null or char_length(contact_phone) <= 30),
  -- Path inside the private "org-logos" bucket; must live under the organization's own folder.
  logo_path            text check (logo_path is null or logo_path like id::text || '/%'),
  -- Business identifiers collected for verification. Never shown to candidates.
  registration_number  text check (registration_number is null or char_length(registration_number) <= 80),
  tax_id               text check (tax_id is null or char_length(tax_id) <= 80),
  verification_status  public.org_verification_status not null default 'unverified',
  verification_note    text check (verification_note is null or char_length(verification_note) <= 1000),
  verification_submitted_at timestamptz,
  verified_at          timestamptz,
  verified_by          uuid references auth.users (id),
  created_by           uuid references auth.users (id),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now()
);
create trigger organizations_updated_at before update on public.organizations
  for each row execute function public.set_updated_at();
create index organizations_verification on public.organizations (verification_status, created_at desc);

create table public.organization_locations (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references public.organizations (id) on delete cascade,
  label       text check (label is null or char_length(label) <= 120),
  city        text not null check (char_length(btrim(city)) between 1 and 120),
  region      text check (region is null or char_length(region) <= 120),
  country     text not null check (char_length(btrim(country)) between 2 and 120),
  is_headquarters boolean not null default false,
  created_at  timestamptz not null default now()
);
create index organization_locations_org on public.organization_locations (org_id);

-- Evidence uploaded for business verification. Only administrators and the organization's own
-- owners/admins can see the list; the files live in a private bucket.
create table public.organization_documents (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organizations (id) on delete cascade,
  kind         text not null check (kind in ('registration_certificate','tax_document','domain_proof','other')),
  file_path    text not null check (file_path like org_id::text || '/%'),
  original_name text check (original_name is null or char_length(original_name) <= 200),
  uploaded_by  uuid references auth.users (id),
  created_at   timestamptz not null default now()
);
create index organization_documents_org on public.organization_documents (org_id);

-- ---------------------------------------------------------------------------
-- Membership
-- ---------------------------------------------------------------------------
create table public.organization_members (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null references public.organizations (id) on delete cascade,
  user_id    uuid not null references public.profiles (id) on delete cascade,
  role       public.org_role not null,
  status     public.org_member_status not null default 'active',
  job_title  text check (job_title is null or char_length(job_title) <= 120),
  invited_by uuid references auth.users (id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (org_id, user_id)
);
create trigger organization_members_updated_at before update on public.organization_members
  for each row execute function public.set_updated_at();
create index organization_members_user on public.organization_members (user_id, status);
create index organization_members_org  on public.organization_members (org_id, status);

-- Exactly one active owner per organization is not enforced here (ownership can be transferred in
-- two steps), but an organization must never be left without one: remove/demote checks enforce it.

create table public.organization_invitations (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organizations (id) on delete cascade,
  email        text not null check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' and char_length(email) <= 200),
  role         public.org_role not null check (role <> 'owner'),
  job_title    text check (job_title is null or char_length(job_title) <= 120),
  -- Random, single-use token. Compared server-side only. Two version-4 UUIDs give 244 bits of
  -- randomness from the server's CSPRNG, without depending on the pgcrypto extension.
  token        text not null unique
                 default replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''),
  invited_by   uuid references auth.users (id),
  accepted_at  timestamptz,
  accepted_by  uuid references auth.users (id),
  revoked_at   timestamptz,
  expires_at   timestamptz not null default now() + interval '14 days',
  created_at   timestamptz not null default now()
);
create unique index organization_invitations_open
  on public.organization_invitations (org_id, lower(email))
  where accepted_at is null and revoked_at is null;
create index organization_invitations_org on public.organization_invitations (org_id, created_at desc);

-- ---------------------------------------------------------------------------
-- Helper functions
-- SECURITY DEFINER so RLS policies can call them without recursing into the same tables.
-- ---------------------------------------------------------------------------

-- A work account that may sign in and complete onboarding. Confers no data access by itself.
create or replace function public.is_work_account()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = auth.uid()
      and r.role = 'company'
      and p.account_status in ('active', 'pending')
  )
$$;

create or replace function public.is_active_company_user()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.user_roles r
    join public.profiles p on p.id = r.user_id
    where r.user_id = auth.uid() and r.role = 'company' and p.account_status = 'active'
  )
$$;

-- The caller's active role inside one organization, or null when they are not an active member.
create or replace function public.org_role_of(p_org uuid)
returns public.org_role language sql stable security definer set search_path = public as $$
  select m.role
  from public.organization_members m
  where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active'
$$;

create or replace function public.is_org_member(p_org uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select public.org_role_of(p_org) is not null
$$;

create or replace function public.is_org_verified(p_org uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.organizations o
    where o.id = p_org and o.verification_status = 'verified'
  )
$$;

-- Every organization the caller is an active member of. Used by the app to pick a workspace.
create or replace function public.my_organizations()
returns table (
  org_id              uuid,
  slug                text,
  name                text,
  logo_path           text,
  verification_status public.org_verification_status,
  my_role             public.org_role,
  member_count        int
)
language sql stable security definer set search_path = public as $$
  select o.id, o.slug, o.name, o.logo_path, o.verification_status, m.role,
         (select count(*)::int from public.organization_members m2
           where m2.org_id = o.id and m2.status = 'active')
  from public.organization_members m
  join public.organizations o on o.id = m.org_id
  where m.user_id = auth.uid() and m.status = 'active'
  order by o.name
$$;

-- ---------------------------------------------------------------------------
-- Capability matrix. One place decides what each organization role may do, and both RLS policies
-- and the write functions below read it, so the browser can never widen its own permissions.
-- ---------------------------------------------------------------------------
create or replace function public.org_role_can(p_role public.org_role, p_capability text)
returns boolean language sql immutable set search_path = public as $$
  select case p_capability
    -- Delete the organization or transfer ownership.
    when 'org.delete'        then p_role = 'owner'
    when 'org.transfer'      then p_role = 'owner'
    -- Edit the public organization profile and submit verification.
    when 'org.profile'       then p_role in ('owner','company_admin')
    -- Invite, re-role, suspend and remove members.
    when 'org.members'       then p_role in ('owner','company_admin')
    when 'org.settings'      then p_role in ('owner','company_admin')
    when 'audit.view'        then p_role in ('owner','company_admin')
    -- Create, edit, duplicate and close vacancies.
    when 'job.write'         then p_role in ('owner','company_admin','recruiter')
    -- Publishing additionally requires a verified organization (checked by the caller).
    when 'job.publish'       then p_role in ('owner','company_admin','recruiter')
    -- See applications, resumes and screening answers.
    when 'applicant.view'    then p_role in ('owner','company_admin','recruiter','hiring_manager')
    -- Move an application through the pipeline.
    when 'applicant.decide'  then p_role in ('owner','company_admin','recruiter','hiring_manager')
    -- Search discoverable candidates who have consented.
    when 'candidate.search'  then p_role in ('owner','company_admin','recruiter')
    when 'pool.write'        then p_role in ('owner','company_admin','recruiter','hiring_manager')
    -- Schedule, reschedule, cancel and assign interviews.
    when 'interview.manage'  then p_role in ('owner','company_admin','recruiter','hiring_manager')
    -- Write an evaluation for an interview assigned to you.
    when 'interview.evaluate' then p_role in ('owner','company_admin','recruiter','hiring_manager','interviewer')
    -- Read evaluations written by other people.
    when 'evaluation.read.all' then p_role in ('owner','company_admin','recruiter','hiring_manager')
    when 'message.send'      then p_role in ('owner','company_admin','recruiter','hiring_manager')
    when 'analytics.view'    then p_role in ('owner','company_admin','recruiter','hiring_manager','analyst')
    else false
  end
$$;

create or replace function public.org_can(p_org uuid, p_capability text)
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce(public.org_role_can(public.org_role_of(p_org), p_capability), false)
$$;

-- Raise a consistent, user-facing error when a capability is missing.
create or replace function public.require_org_capability(p_org uuid, p_capability text)
returns void language plpgsql stable security definer set search_path = public as $$
begin
  if p_org is null then
    raise exception 'Choose an organization first.' using errcode = 'GZ001';
  end if;
  if public.org_role_of(p_org) is null then
    raise exception 'You are not a member of this organization.' using errcode = 'GZ001';
  end if;
  if not public.org_can(p_org, p_capability) then
    raise exception 'Your role in this organization does not allow that.' using errcode = 'GZ001';
  end if;
end $$;

-- Shared audit helper so every sensitive company action is recorded the same way.
create or replace function public.org_audit(p_org uuid, p_action text, p_entity_type text, p_entity_id text, p_details jsonb default '{}'::jsonb)
returns void language sql security definer set search_path = public as $$
  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), p_action, p_entity_type, p_entity_id,
          coalesce(p_details, '{}'::jsonb) || jsonb_build_object('org_id', p_org));
$$;

-- ---------------------------------------------------------------------------
-- Onboarding: create an organization and submit it for verification
-- ---------------------------------------------------------------------------
create or replace function public.slugify(p_text text)
returns text language sql immutable set search_path = public as $$
  select btrim(regexp_replace(regexp_replace(lower(coalesce(p_text, '')), '[^a-z0-9]+', '-', 'g'), '(^-+|-+$)', '', 'g'), '-')
$$;

-- A work account with no organization yet creates one and becomes its owner. The organization
-- starts UNVERIFIED, so it cannot publish jobs or search candidates until an administrator
-- approves it. A work account may own only one organization through this route.
create or replace function public.company_create_organization(
  p_name     text,
  p_website  text default null,
  p_industry text default null,
  p_size     text default null,
  p_contact_email text default null,
  p_registration_number text default null,
  p_tax_id   text default null,
  p_hq_city  text default null,
  p_hq_country text default null
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_name text := btrim(coalesce(p_name, ''));
  v_base text;
  v_slug text;
  v_n    int := 0;
  v_org  uuid;
begin
  if not public.is_work_account() then
    raise exception 'Only work accounts can create an organization.' using errcode = 'GZ001';
  end if;
  if char_length(v_name) < 2 or char_length(v_name) > 160 then
    raise exception 'Enter your organization name (2-160 characters).' using errcode = 'GZ001';
  end if;
  if exists (
    select 1 from public.organization_members m
    where m.user_id = auth.uid() and m.role = 'owner' and m.status = 'active'
  ) then
    raise exception 'This account already owns an organization.' using errcode = 'GZ001';
  end if;

  v_base := public.slugify(v_name);
  if v_base is null or char_length(v_base) < 3 then
    v_base := 'org-' || substr(md5(v_name || auth.uid()::text), 1, 8);
  end if;
  v_slug := left(v_base, 60);
  while exists (select 1 from public.organizations where slug = v_slug) loop
    v_n := v_n + 1;
    v_slug := left(v_base, 54) || '-' || v_n;
  end loop;

  insert into public.organizations (
    slug, name, website_url, industry, company_size, contact_email,
    registration_number, tax_id, created_by, verification_status
  ) values (
    v_slug, v_name, nullif(btrim(p_website), ''), nullif(btrim(p_industry), ''),
    nullif(btrim(p_size), ''), nullif(btrim(lower(p_contact_email)), ''),
    nullif(btrim(p_registration_number), ''), nullif(btrim(p_tax_id), ''),
    auth.uid(), 'unverified'
  ) returning id into v_org;

  insert into public.organization_members (org_id, user_id, role, status)
  values (v_org, auth.uid(), 'owner', 'active');

  if nullif(btrim(coalesce(p_hq_city, '')), '') is not null
     and nullif(btrim(coalesce(p_hq_country, '')), '') is not null then
    insert into public.organization_locations (org_id, city, country, is_headquarters, label)
    values (v_org, btrim(p_hq_city), btrim(p_hq_country), true, 'Headquarters');
  end if;

  perform public.org_audit(v_org, 'organization.created', 'organizations', v_org::text,
                           jsonb_build_object('name', v_name, 'slug', v_slug));
  return v_org;
end $$;

create or replace function public.company_update_organization(p_org uuid, p_patch jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare
  v_allowed text[] := array[
    'name','legal_name','tagline','description','industry','company_size','founded_year',
    'website_url','linkedin_url','careers_url','contact_email','contact_phone',
    'registration_number','tax_id','logo_path'
  ];
  v_key text;
begin
  perform public.require_org_capability(p_org, 'org.profile');
  if p_patch is null or jsonb_typeof(p_patch) <> 'object' then
    raise exception 'Nothing to save.' using errcode = 'GZ001';
  end if;
  for v_key in select jsonb_object_keys(p_patch) loop
    if not (v_key = any (v_allowed)) then
      raise exception 'That field cannot be changed here.' using errcode = 'GZ001';
    end if;
  end loop;

  update public.organizations o set
    name                = coalesce(nullif(btrim(p_patch ->> 'name'), ''), o.name),
    legal_name          = case when p_patch ? 'legal_name'          then nullif(btrim(p_patch ->> 'legal_name'), '')          else o.legal_name end,
    tagline             = case when p_patch ? 'tagline'             then nullif(btrim(p_patch ->> 'tagline'), '')             else o.tagline end,
    description         = case when p_patch ? 'description'         then nullif(btrim(p_patch ->> 'description'), '')         else o.description end,
    industry            = case when p_patch ? 'industry'            then nullif(btrim(p_patch ->> 'industry'), '')            else o.industry end,
    company_size        = case when p_patch ? 'company_size'        then nullif(btrim(p_patch ->> 'company_size'), '')        else o.company_size end,
    founded_year        = case when p_patch ? 'founded_year'        then nullif(p_patch ->> 'founded_year', '')::int          else o.founded_year end,
    website_url         = case when p_patch ? 'website_url'         then nullif(btrim(p_patch ->> 'website_url'), '')         else o.website_url end,
    linkedin_url        = case when p_patch ? 'linkedin_url'        then nullif(btrim(p_patch ->> 'linkedin_url'), '')        else o.linkedin_url end,
    careers_url         = case when p_patch ? 'careers_url'         then nullif(btrim(p_patch ->> 'careers_url'), '')         else o.careers_url end,
    contact_email       = case when p_patch ? 'contact_email'       then nullif(btrim(lower(p_patch ->> 'contact_email')), '') else o.contact_email end,
    contact_phone       = case when p_patch ? 'contact_phone'       then nullif(btrim(p_patch ->> 'contact_phone'), '')       else o.contact_phone end,
    registration_number = case when p_patch ? 'registration_number' then nullif(btrim(p_patch ->> 'registration_number'), '') else o.registration_number end,
    tax_id              = case when p_patch ? 'tax_id'              then nullif(btrim(p_patch ->> 'tax_id'), '')              else o.tax_id end,
    logo_path           = case when p_patch ? 'logo_path'           then nullif(btrim(p_patch ->> 'logo_path'), '')           else o.logo_path end
  where o.id = p_org;

  perform public.org_audit(p_org, 'organization.updated', 'organizations', p_org::text,
                           jsonb_build_object('fields', (select array_agg(k) from jsonb_object_keys(p_patch) k)));
end $$;

create or replace function public.company_submit_verification(p_org uuid)
returns void language plpgsql security definer set search_path = public as $$
declare o public.organizations;
begin
  perform public.require_org_capability(p_org, 'org.profile');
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

  perform public.org_audit(p_org, 'organization.verification_requested', 'organizations', p_org::text, '{}'::jsonb);
end $$;

create or replace function public.company_add_document(p_org uuid, p_kind text, p_path text, p_original_name text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare v_id uuid;
begin
  perform public.require_org_capability(p_org, 'org.profile');
  if p_kind not in ('registration_certificate','tax_document','domain_proof','other') then
    raise exception 'Unknown document type.' using errcode = 'GZ001';
  end if;
  if p_path is null or p_path not like p_org::text || '/%' then
    raise exception 'The file was not stored in the right place. Try the upload again.' using errcode = 'GZ001';
  end if;
  insert into public.organization_documents (org_id, kind, file_path, original_name, uploaded_by)
  values (p_org, p_kind, p_path, left(nullif(btrim(p_original_name), ''), 200), auth.uid())
  returning id into v_id;
  perform public.org_audit(p_org, 'organization.document_added', 'organization_documents', v_id::text,
                           jsonb_build_object('kind', p_kind));
  return v_id;
end $$;

-- ---------------------------------------------------------------------------
-- Team management
-- ---------------------------------------------------------------------------
create or replace function public.org_list_members(p_org uuid)
returns table (
  member_id  uuid,
  user_id    uuid,
  full_name  text,
  email      text,
  role       public.org_role,
  status     public.org_member_status,
  job_title  text,
  created_at timestamptz
)
language plpgsql stable security definer set search_path = public as $$
begin
  if public.org_role_of(p_org) is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select m.id, m.user_id, p.full_name, p.email, m.role, m.status, m.job_title, m.created_at
      from public.organization_members m
      join public.profiles p on p.id = m.user_id
     where m.org_id = p_org and m.status <> 'removed'
     order by array_position(
                array['owner','company_admin','recruiter','hiring_manager','interviewer','analyst']::public.org_role[],
                m.role),
              p.full_name nulls last;
end $$;

create or replace function public.org_invite_member(p_org uuid, p_email text, p_role public.org_role, p_job_title text default null)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_email text := lower(btrim(coalesce(p_email, '')));
  v_id    uuid;
  v_existing uuid;
begin
  perform public.require_org_capability(p_org, 'org.members');
  if v_email !~* '^[^@\s]+@[^@\s]+\.[^@\s]+$' then
    raise exception 'Enter a valid email address.' using errcode = 'GZ001';
  end if;
  if p_role = 'owner' then
    raise exception 'Ownership is transferred, not invited.' using errcode = 'GZ001';
  end if;

  select m.user_id into v_existing
    from public.organization_members m join public.profiles p on p.id = m.user_id
   where m.org_id = p_org and lower(p.email) = v_email and m.status in ('active','invited','suspended');
  if v_existing is not null then
    raise exception 'That person is already on your team.' using errcode = 'GZ001';
  end if;

  insert into public.organization_invitations (org_id, email, role, job_title, invited_by)
  values (p_org, v_email, p_role, left(nullif(btrim(p_job_title), ''), 120), auth.uid())
  returning id into v_id;

  perform public.org_audit(p_org, 'organization.member_invited', 'organization_invitations', v_id::text,
                           jsonb_build_object('email', v_email, 'role', p_role));
  return v_id;
end $$;

create or replace function public.org_revoke_invitation(p_invitation uuid)
returns void language plpgsql security definer set search_path = public as $$
declare v_org uuid;
begin
  select org_id into v_org from public.organization_invitations where id = p_invitation;
  if v_org is null then
    raise exception 'That invitation no longer exists.' using errcode = 'GZ001';
  end if;
  perform public.require_org_capability(v_org, 'org.members');
  update public.organization_invitations
     set revoked_at = now()
   where id = p_invitation and accepted_at is null and revoked_at is null;
  perform public.org_audit(v_org, 'organization.invitation_revoked', 'organization_invitations', p_invitation::text, '{}'::jsonb);
end $$;

-- An invited person signs up (or signs in) with a work account and redeems the token. The email on
-- the invitation must match their account, so a leaked token cannot be used by someone else.
create or replace function public.org_accept_invitation(p_token text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  inv public.organization_invitations;
  v_email text;
begin
  if not public.is_work_account() then
    raise exception 'Sign in with your work account to accept this invitation.' using errcode = 'GZ001';
  end if;
  select lower(email) into v_email from public.profiles where id = auth.uid();

  select * into inv from public.organization_invitations
   where token = btrim(coalesce(p_token, '')) for update;
  if not found then
    raise exception 'That invitation link is not valid.' using errcode = 'GZ001';
  end if;
  if inv.accepted_at is not null then
    raise exception 'That invitation has already been used.' using errcode = 'GZ001';
  end if;
  if inv.revoked_at is not null then
    raise exception 'That invitation was withdrawn.' using errcode = 'GZ001';
  end if;
  if inv.expires_at < now() then
    raise exception 'That invitation has expired. Ask for a new one.' using errcode = 'GZ001';
  end if;
  if lower(inv.email) <> coalesce(v_email, '') then
    raise exception 'This invitation was sent to a different email address.' using errcode = 'GZ001';
  end if;

  insert into public.organization_members (org_id, user_id, role, status, job_title, invited_by)
  values (inv.org_id, auth.uid(), inv.role, 'active', inv.job_title, inv.invited_by)
  on conflict (org_id, user_id) do update
    set role = excluded.role, status = 'active', job_title = excluded.job_title;

  update public.organization_invitations
     set accepted_at = now(), accepted_by = auth.uid()
   where id = inv.id;

  -- Joining a verified organization activates the member's account. Joining an unverified one
  -- does not: approval still has to come from an administrator.
  if public.is_org_verified(inv.org_id) then
    update public.profiles set account_status = 'active'
     where id = auth.uid() and account_status = 'pending';
  end if;

  perform public.org_audit(inv.org_id, 'organization.member_joined', 'organization_members', auth.uid()::text,
                           jsonb_build_object('role', inv.role));
  return inv.org_id;
end $$;

-- An invited person cannot read the invitations table (that is restricted to people who manage
-- the team), so this returns the open invitations addressed to THEIR OWN email, with the token, so
-- they can accept inside the app instead of needing the email link.
create or replace function public.my_invitations()
returns table (
  invitation_id uuid,
  org_id        uuid,
  org_name      text,
  org_logo_path text,
  role          public.org_role,
  job_title     text,
  token         text,
  invited_by_name text,
  expires_at    timestamptz,
  created_at    timestamptz
)
language plpgsql stable security definer set search_path = public as $$
declare v_email text;
begin
  if auth.uid() is null then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  select lower(p.email) into v_email from public.profiles p where p.id = auth.uid();
  if v_email is null then
    return;
  end if;
  return query
    select i.id, i.org_id, o.name, o.logo_path, i.role, i.job_title, i.token,
           (select full_name from public.profiles where id = i.invited_by),
           i.expires_at, i.created_at
      from public.organization_invitations i
      join public.organizations o on o.id = i.org_id
     where lower(i.email) = v_email
       and i.accepted_at is null
       and i.revoked_at is null
       and i.expires_at > now()
     order by i.created_at desc;
end $$;

create or replace function public.org_set_member_role(p_org uuid, p_user uuid, p_role public.org_role)
returns void language plpgsql security definer set search_path = public as $$
declare v_old public.org_role;
begin
  perform public.require_org_capability(p_org, 'org.members');
  select role into v_old from public.organization_members
   where org_id = p_org and user_id = p_user and status <> 'removed' for update;
  if v_old is null then
    raise exception 'That person is not on your team.' using errcode = 'GZ001';
  end if;
  if p_user = auth.uid() then
    raise exception 'You cannot change your own role.' using errcode = 'GZ001';
  end if;
  if v_old = 'owner' and not public.org_can(p_org, 'org.transfer') then
    raise exception 'Only the owner can change the owner.' using errcode = 'GZ001';
  end if;
  if p_role = 'owner' then
    raise exception 'Use the ownership transfer action instead.' using errcode = 'GZ001';
  end if;
  if v_old = 'owner' and not exists (
    select 1 from public.organization_members
     where org_id = p_org and role = 'owner' and status = 'active' and user_id <> p_user
  ) then
    raise exception 'An organization must always have an owner.' using errcode = 'GZ001';
  end if;

  update public.organization_members set role = p_role
   where org_id = p_org and user_id = p_user;
  perform public.org_audit(p_org, 'organization.member_role_changed', 'organization_members', p_user::text,
                           jsonb_build_object('old', v_old, 'new', p_role));
end $$;

create or replace function public.org_set_member_status(p_org uuid, p_user uuid, p_status public.org_member_status)
returns void language plpgsql security definer set search_path = public as $$
declare v_role public.org_role;
begin
  perform public.require_org_capability(p_org, 'org.members');
  if p_status not in ('active','suspended','removed') then
    raise exception 'Unknown status.' using errcode = 'GZ001';
  end if;
  if p_user = auth.uid() then
    raise exception 'You cannot change your own membership.' using errcode = 'GZ001';
  end if;
  select role into v_role from public.organization_members
   where org_id = p_org and user_id = p_user for update;
  if v_role is null then
    raise exception 'That person is not on your team.' using errcode = 'GZ001';
  end if;
  if v_role = 'owner' and p_status <> 'active' then
    raise exception 'Transfer ownership before removing the owner.' using errcode = 'GZ001';
  end if;

  update public.organization_members set status = p_status
   where org_id = p_org and user_id = p_user;
  perform public.org_audit(p_org, 'organization.member_status_changed', 'organization_members', p_user::text,
                           jsonb_build_object('status', p_status, 'role', v_role));
end $$;

create or replace function public.org_transfer_ownership(p_org uuid, p_to_user uuid)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform public.require_org_capability(p_org, 'org.transfer');
  if p_to_user = auth.uid() then
    raise exception 'That account is already the owner.' using errcode = 'GZ001';
  end if;
  if not exists (
    select 1 from public.organization_members
     where org_id = p_org and user_id = p_to_user and status = 'active'
  ) then
    raise exception 'Choose an active member of your team.' using errcode = 'GZ001';
  end if;

  update public.organization_members set role = 'company_admin'
   where org_id = p_org and user_id = auth.uid();
  update public.organization_members set role = 'owner'
   where org_id = p_org and user_id = p_to_user;

  perform public.org_audit(p_org, 'organization.ownership_transferred', 'organizations', p_org::text,
                           jsonb_build_object('to', p_to_user));
end $$;

-- ---------------------------------------------------------------------------
-- Administrator review of business verification
-- ---------------------------------------------------------------------------
create or replace function public.admin_list_organizations(p_status public.org_verification_status default null)
returns table (
  org_id              uuid,
  name                text,
  slug                text,
  website_url         text,
  industry            text,
  registration_number text,
  tax_id              text,
  verification_status public.org_verification_status,
  verification_note   text,
  submitted_at        timestamptz,
  created_at          timestamptz,
  owner_email         text,
  owner_name          text,
  member_count        int,
  document_count      int,
  job_count           int
)
language plpgsql stable security definer set search_path = public as $$
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  return query
    select o.id, o.name, o.slug, o.website_url, o.industry, o.registration_number, o.tax_id,
           o.verification_status, o.verification_note, o.verification_submitted_at, o.created_at,
           ow.email, ow.full_name,
           (select count(*)::int from public.organization_members m where m.org_id = o.id and m.status = 'active'),
           (select count(*)::int from public.organization_documents d where d.org_id = o.id),
           0
      from public.organizations o
      left join public.organization_members om
             on om.org_id = o.id and om.role = 'owner' and om.status = 'active'
      left join public.profiles ow on ow.id = om.user_id
     where p_status is null or o.verification_status = p_status
     order by case o.verification_status when 'pending' then 0 else 1 end,
              coalesce(o.verification_submitted_at, o.created_at) desc;
end $$;

-- Approving a business is the step that actually grants company privileges: it verifies the
-- organization and activates its members' accounts. Rejecting records the reason and leaves the
-- accounts powerless. Both outcomes are audited.
create or replace function public.admin_review_organization(
  p_org uuid,
  p_decision public.org_verification_status,
  p_note text default null
) returns void language plpgsql security definer set search_path = public as $$
declare v_old public.org_verification_status;
begin
  if not public.is_admin() then
    raise exception 'not authorized' using errcode = '42501';
  end if;
  if p_decision not in ('verified','rejected','unverified') then
    raise exception 'Choose approve, reject, or reset.' using errcode = 'GZ001';
  end if;
  select verification_status into v_old from public.organizations where id = p_org for update;
  if v_old is null then
    raise exception 'That organization does not exist.' using errcode = 'GZ001';
  end if;
  if p_decision = 'rejected' and coalesce(btrim(p_note), '') = '' then
    raise exception 'Give a reason so the company knows what to fix.' using errcode = 'GZ001';
  end if;

  update public.organizations set
    verification_status = p_decision,
    verification_note   = left(nullif(btrim(p_note), ''), 1000),
    verified_at         = case when p_decision = 'verified' then now() else null end,
    verified_by         = case when p_decision = 'verified' then auth.uid() else null end
  where id = p_org;

  if p_decision = 'verified' then
    update public.profiles p set account_status = 'active'
     where p.account_status = 'pending'
       and p.id in (select m.user_id from public.organization_members m
                     where m.org_id = p_org and m.status = 'active');
  end if;

  insert into public.audit_logs (actor_id, action, entity_type, entity_id, details)
  values (auth.uid(), 'organization.reviewed', 'organizations', p_org::text,
          jsonb_build_object('old', v_old, 'new', p_decision, 'note', left(coalesce(p_note, ''), 1000)));
end $$;

-- A work account that has not yet been approved needs to know where it stands. This is the only
-- company-side read a pending account can make.
create or replace function public.my_company_onboarding()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_org    public.organizations;
  v_org_id uuid;
  v_role   public.org_role;
  v_docs   int;
  v_pending_invites int;
begin
  if not public.is_work_account() then
    raise exception 'not authorized' using errcode = '42501';
  end if;

  select m.org_id, m.role into v_org_id, v_role
    from public.organization_members m
   where m.user_id = auth.uid() and m.status in ('active','invited')
   order by case m.role when 'owner' then 0 else 1 end
   limit 1;
  if v_org_id is not null then
    select * into v_org from public.organizations where id = v_org_id;
  end if;

  select count(*)::int into v_pending_invites
    from public.organization_invitations i
    join public.profiles p on lower(p.email) = lower(i.email)
   where p.id = auth.uid() and i.accepted_at is null and i.revoked_at is null and i.expires_at > now();

  if v_org.id is null then
    return jsonb_build_object(
      'state', 'no_organization',
      'pending_invitations', v_pending_invites,
      'account_status', (select account_status from public.profiles where id = auth.uid())
    );
  end if;

  select count(*)::int into v_docs from public.organization_documents where org_id = v_org.id;

  return jsonb_build_object(
    'state', case v_org.verification_status
               when 'verified' then 'verified'
               when 'pending'  then 'awaiting_review'
               when 'rejected' then 'rejected'
               else 'needs_verification' end,
    'org_id', v_org.id,
    'org_name', v_org.name,
    'my_role', v_role,
    'verification_status', v_org.verification_status,
    'verification_note', v_org.verification_note,
    'submitted_at', v_org.verification_submitted_at,
    'document_count', v_docs,
    'has_registration_number', coalesce(btrim(v_org.registration_number), '') <> '',
    'has_website', coalesce(btrim(v_org.website_url), '') <> '',
    'pending_invitations', v_pending_invites,
    'account_status', (select account_status from public.profiles where id = auth.uid())
  );
end $$;

-- ---------------------------------------------------------------------------
-- Private storage for organization logos and verification documents
-- ---------------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('org-logos', 'org-logos', false, 2097152, array['image/jpeg','image/png','image/webp','image/svg+xml'])
on conflict (id) do nothing;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('org-documents', 'org-documents', false, 10485760, array['application/pdf','image/jpeg','image/png'])
on conflict (id) do nothing;

create policy org_logos_read on storage.objects for select
  using (bucket_id = 'org-logos' and public.is_org_member(((storage.foldername(name))[1])::uuid));
create policy org_logos_write on storage.objects for insert
  with check (bucket_id = 'org-logos' and public.org_can(((storage.foldername(name))[1])::uuid, 'org.profile'));
create policy org_logos_update on storage.objects for update
  using (bucket_id = 'org-logos' and public.org_can(((storage.foldername(name))[1])::uuid, 'org.profile'));
create policy org_logos_delete on storage.objects for delete
  using (bucket_id = 'org-logos' and public.org_can(((storage.foldername(name))[1])::uuid, 'org.profile'));

create policy org_documents_read on storage.objects for select
  using (bucket_id = 'org-documents'
         and (public.org_can(((storage.foldername(name))[1])::uuid, 'org.profile') or public.is_admin()));
create policy org_documents_write on storage.objects for insert
  with check (bucket_id = 'org-documents' and public.org_can(((storage.foldername(name))[1])::uuid, 'org.profile'));
create policy org_documents_delete on storage.objects for delete
  using (bucket_id = 'org-documents' and public.org_can(((storage.foldername(name))[1])::uuid, 'org.profile'));

-- ---------------------------------------------------------------------------
-- Row Level Security
-- ---------------------------------------------------------------------------
alter table public.organizations            enable row level security;
alter table public.organization_locations   enable row level security;
alter table public.organization_documents   enable row level security;
alter table public.organization_members     enable row level security;
alter table public.organization_invitations enable row level security;

-- Organizations: members see their own. A VERIFIED organization is also readable by any signed-in
-- user, because candidates need the employer profile behind a job advert. Writes always go through
-- the functions above, so there is no update or insert policy for clients.
create policy orgs_select_member   on public.organizations for select using (public.is_org_member(id));
create policy orgs_select_verified on public.organizations for select using (verification_status = 'verified');
create policy orgs_select_admin    on public.organizations for select using (public.is_admin());

create policy org_locations_select_member on public.organization_locations for select
  using (public.is_org_member(org_id));
create policy org_locations_select_public on public.organization_locations for select
  using (public.is_org_verified(org_id));
create policy org_locations_write on public.organization_locations for all
  using (public.org_can(org_id, 'org.profile')) with check (public.org_can(org_id, 'org.profile'));

-- Verification documents are never readable by candidates or by junior company roles.
create policy org_documents_select on public.organization_documents for select
  using (public.org_can(org_id, 'org.profile') or public.is_admin());
create policy org_documents_delete_own on public.organization_documents for delete
  using (public.org_can(org_id, 'org.profile'));

-- Membership: a member sees their own organizations' rosters. Nobody writes directly.
create policy org_members_select_own  on public.organization_members for select
  using (user_id = auth.uid());
create policy org_members_select_team on public.organization_members for select
  using (public.is_org_member(org_id));
create policy org_members_select_admin on public.organization_members for select
  using (public.is_admin());

create policy org_invitations_select on public.organization_invitations for select
  using (public.org_can(org_id, 'org.members'));

-- ---------------------------------------------------------------------------
-- Privileges
-- ---------------------------------------------------------------------------
grant select on public.organizations, public.organization_locations, public.organization_members to anon, authenticated;
grant select on public.organization_documents, public.organization_invitations to authenticated;
grant insert, update, delete on public.organization_locations to authenticated; -- gated by the policy above
grant delete on public.organization_documents to authenticated;                 -- gated by the policy above

revoke all on public.organizations, public.organization_members, public.organization_invitations from anon;
grant select on public.organizations, public.organization_locations to anon;    -- verified employers only (RLS)

revoke execute on function
  public.is_work_account(), public.is_active_company_user(), public.org_role_of(uuid),
  public.is_org_member(uuid), public.is_org_verified(uuid), public.my_organizations(),
  public.org_role_can(public.org_role, text), public.org_can(uuid, text),
  public.require_org_capability(uuid, text), public.org_audit(uuid, text, text, text, jsonb),
  public.slugify(text),
  public.company_create_organization(text, text, text, text, text, text, text, text, text),
  public.company_update_organization(uuid, jsonb), public.company_submit_verification(uuid),
  public.company_add_document(uuid, text, text, text),
  public.org_list_members(uuid), public.org_invite_member(uuid, text, public.org_role, text),
  public.org_revoke_invitation(uuid), public.org_accept_invitation(text), public.my_invitations(),
  public.org_set_member_role(uuid, uuid, public.org_role),
  public.org_set_member_status(uuid, uuid, public.org_member_status),
  public.org_transfer_ownership(uuid, uuid),
  public.admin_list_organizations(public.org_verification_status),
  public.admin_review_organization(uuid, public.org_verification_status, text),
  public.my_company_onboarding()
  from public, anon;

grant execute on function
  public.is_work_account(), public.is_active_company_user(), public.org_role_of(uuid),
  public.is_org_member(uuid), public.is_org_verified(uuid), public.my_organizations(),
  public.org_can(uuid, text),
  public.company_create_organization(text, text, text, text, text, text, text, text, text),
  public.company_update_organization(uuid, jsonb), public.company_submit_verification(uuid),
  public.company_add_document(uuid, text, text, text),
  public.org_list_members(uuid), public.org_invite_member(uuid, text, public.org_role, text),
  public.org_revoke_invitation(uuid), public.org_accept_invitation(text), public.my_invitations(),
  public.org_set_member_role(uuid, uuid, public.org_role),
  public.org_set_member_status(uuid, uuid, public.org_member_status),
  public.org_transfer_ownership(uuid, uuid),
  public.admin_list_organizations(public.org_verification_status),
  public.admin_review_organization(uuid, public.org_verification_status, text),
  public.my_company_onboarding()
  to authenticated;

-- Internal helpers stay callable by policies (SECURITY DEFINER) but not by clients directly.
grant execute on function public.org_role_can(public.org_role, text), public.slugify(text) to authenticated;
