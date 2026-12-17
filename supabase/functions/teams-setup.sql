-- =============================================================================
-- Konneqta Teams: organization signup
-- Run in the Supabase SQL Editor before enabling /teams/signup.
-- Safe to re-run: this script also upgrades an existing Teams schema in place
-- (foreign keys, guards, privileges, and function bodies). It never deletes
-- workspace data.
-- =============================================================================
--
-- Personal accounts remain in auth.users / profiles. An organization is a
-- separate workspace connected to its owner through organization_memberships.
-- Creating a workspace never creates or modifies a personal profile/card.
--
-- Account deletion: deleting an auth account removes that user's memberships
-- but never destroys a workspace. If the account owned workspaces, those rows
-- keep their created_by set to null. A sole owner must transfer ownership
-- before the account (or their membership) can be removed — see section 5.
--
-- Employee management (invites, role changes, removal) is not implemented yet.
-- When it is, it must go through new security definer RPCs gated on the
-- owner/admin role; direct INSERT/UPDATE/DELETE on these tables is revoked
-- for every client role in section 4, and the last-owner guard in section 5
-- already blocks removing or demoting the last owner.
-- =============================================================================

create table if not exists public.organizations (
    id uuid primary key default gen_random_uuid(),
    name text not null check (char_length(name) between 2 and 120),
    slug text not null unique
        check (slug ~ '^[a-z0-9]+(-[a-z0-9]+)*$' and char_length(slug) between 3 and 50),
    website text check (
        website is null or (
            char_length(website) <= 2048
            and website ~ '^https?://[^[:space:]]+$'
        )
    ),
    industry text check (
        industry is null or industry in (
            'Technology',
            'Creative & media',
            'Professional services',
            'Finance',
            'Education',
            'Healthcare',
            'Retail & e-commerce',
            'Nonprofit',
            'Other'
        )
    ),
    company_size text check (
        company_size is null or company_size in ('1', '2–10', '11–50', '51–200', '201–500', '501+')
    ),
    contact_email text check (
        contact_email is null or (
            char_length(contact_email) <= 254
            and contact_email ~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'
        )
    ),
    logo_url text check (
        logo_url is null or (
            char_length(logo_url) <= 2048
            and logo_url ~ '^https?://[^[:space:]]+$'
        )
    ),
    created_by uuid references auth.users(id) on delete set null,
    created_at timestamptz not null default now()
);

create table if not exists public.organization_memberships (
    organization_id uuid not null references public.organizations(id) on delete cascade,
    user_id uuid not null references auth.users(id) on delete cascade,
    role text not null default 'member' check (role in ('owner', 'admin', 'member')),
    created_at timestamptz not null default now(),
    primary key (organization_id, user_id)
);

create index if not exists organization_memberships_user_id_idx
    on public.organization_memberships (user_id);

-- An organization can only ever have one owner. Combined with the last-owner
-- guard (section 5), this makes ownership transfers a simple pair of updates:
-- promote the new owner first, then demote the old one.
create unique index if not exists organization_memberships_single_owner_idx
    on public.organization_memberships (organization_id)
    where role = 'owner';

-- =============================================================================
-- 2. Upgrade existing installs
-- =============================================================================
-- create table if not exists does not alter tables that already exist, so the
-- created_by foreign key is normalized here. On the old schema it cascaded
-- from auth.users, which destroyed the whole workspace when an account was
-- deleted; the intended behaviour is "set null" (keep the workspace).

alter table public.organizations alter column created_by drop not null;

do $upgrade_created_by_fk$
declare
    v_constraint_name text;
    v_on_delete char;
begin
    select pc.conname, pc.confdeltype
    into v_constraint_name, v_on_delete
    from pg_constraint pc
    join pg_attribute pa
      on pa.attrelid = pc.conrelid
     and pa.attnum = any (pc.conkey)
    where pc.conrelid = 'public.organizations'::regclass
      and pc.contype = 'f'
      and pc.confrelid = 'auth.users'::regclass
      and pa.attname = 'created_by'
      and cardinality(pc.conkey) = 1;

    if v_constraint_name is null then
        alter table public.organizations
            add constraint organizations_created_by_fkey
            foreign key (created_by) references auth.users(id)
            on delete set null;
    elsif v_on_delete <> 'n' then
        execute format(
            'alter table public.organizations drop constraint %I',
            v_constraint_name
        );
        alter table public.organizations
            add constraint organizations_created_by_fkey
            foreign key (created_by) references auth.users(id)
            on delete set null;
    end if;
end;
$upgrade_created_by_fk$;

-- =============================================================================
-- 3. Row level security
-- =============================================================================

alter table public.organizations enable row level security;
alter table public.organization_memberships enable row level security;

drop policy if exists "organization_members_can_read_organizations"
    on public.organizations;
create policy "organization_members_can_read_organizations"
    on public.organizations
    for select
    to authenticated
    using (
        exists (
            select 1
            from public.organization_memberships membership
            where membership.organization_id = organizations.id
              and membership.user_id = auth.uid()
        )
    );

drop policy if exists "users_can_read_own_organization_memberships"
    on public.organization_memberships;
create policy "users_can_read_own_organization_memberships"
    on public.organization_memberships
    for select
    to authenticated
    using (user_id = auth.uid());

-- =============================================================================
-- 4. Privileges — clients may only read; all writes go through the RPCs below
-- =============================================================================
-- On shared Supabase projects, default privileges can grant broad table access
-- to anon/authenticated. RLS is the first line of defence (no write policies
-- exist), but these explicit revokes guarantee that direct INSERT/UPDATE/
-- DELETE is impossible even if policies or default privileges change later.
-- The security definer functions below run as the table owner and are not
-- affected by these revokes.

revoke all privileges on public.organizations from anon;
revoke all privileges on public.organization_memberships from anon;

revoke insert, update, delete, truncate, references, trigger
    on public.organizations from authenticated;
revoke insert, update, delete, truncate, references, trigger
    on public.organization_memberships from authenticated;

grant select on public.organizations to authenticated;
grant select on public.organization_memberships to authenticated;

-- =============================================================================
-- 5. Last-owner protection
-- =============================================================================
-- Ownership must be transferred before the last owner of a workspace can be
-- removed (membership deleted) or demoted (role changed to admin/member).
-- The guard also fires when auth deletes a sole owner's account through the
-- membership cascade, so account deletion requires a prior ownership transfer
-- for sole owners. Deleting the workspace itself is still allowed: when the
-- organization row is already gone (deletion cascade), memberships are
-- cleaned up without interference.

create or replace function public.enforce_last_owner_guard()
returns trigger
language plpgsql
set search_path = ''
as $$
declare
    v_organization_id uuid;
    v_owner_is_leaving boolean;
begin
    if tg_op = 'DELETE' then
        v_organization_id := old.organization_id;
        v_owner_is_leaving := old.role = 'owner';
    else
        v_organization_id := old.organization_id;
        v_owner_is_leaving := old.role = 'owner' and new.role <> 'owner';
    end if;

    if v_owner_is_leaving then
        if not exists (
            select 1
            from public.organizations organization
            where organization.id = v_organization_id
        ) then
            -- The workspace itself is being deleted; allow the cleanup.
            if tg_op = 'DELETE' then
                return old;
            end if;
            return new;
        end if;

        if not exists (
            select 1
            from public.organization_memberships remaining_owner
            where remaining_owner.organization_id = v_organization_id
              and remaining_owner.role = 'owner'
              and remaining_owner.user_id <> old.user_id
        ) then
            raise exception
                'Transfer workspace ownership before removing the last owner'
                using errcode = '42501';
        end if;
    end if;

    if tg_op = 'DELETE' then
        return old;
    end if;
    return new;
end;
$$;

drop trigger if exists organization_memberships_protect_last_owner
    on public.organization_memberships;
create trigger organization_memberships_protect_last_owner
    before delete or update of role
    on public.organization_memberships
    for each row
    execute function public.enforce_last_owner_guard();

-- =============================================================================
-- 6. Workspace creation RPC
-- =============================================================================

create or replace function public.create_organization_for_current_user(
    p_name text,
    p_slug text,
    p_website text default null,
    p_industry text default null,
    p_company_size text default null,
    p_contact_email text default null,
    p_logo_url text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_user_id uuid := auth.uid();
    v_name text := btrim(coalesce(p_name, ''));
    v_slug text := lower(btrim(coalesce(p_slug, '')));
    v_website text := nullif(btrim(coalesce(p_website, '')), '');
    v_contact_email text := nullif(btrim(coalesce(p_contact_email, '')), '');
    v_logo_url text := nullif(btrim(coalesce(p_logo_url, '')), '');
    v_organization_id uuid;
begin
    if v_user_id is null then
        raise exception 'Authentication required' using errcode = '28000';
    end if;

    -- Input validation: return clear errors instead of bare constraint
    -- violations. The table CHECK constraints remain the final authority.
    if char_length(v_name) < 2 or char_length(v_name) > 120 then
        raise exception 'Enter an organization name with 2 to 120 characters.'
            using errcode = '22023';
    end if;

    if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       or char_length(v_slug) < 3
       or char_length(v_slug) > 50 then
        raise exception
            'Workspace URL must be 3-50 lowercase letters, numbers, or single hyphens.'
            using errcode = '22023';
    end if;

    if v_website is not null
       and (char_length(v_website) > 2048
            or v_website !~ '^https?://[^[:space:]]+$') then
        raise exception
            'Website must be an http(s) URL of at most 2048 characters.'
            using errcode = '22023';
    end if;

    if v_contact_email is not null
       and (char_length(v_contact_email) > 254
            or v_contact_email
               !~ '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$') then
        raise exception 'Enter a valid contact email address.'
            using errcode = '22023';
    end if;

    if v_logo_url is not null
       and (char_length(v_logo_url) > 2048
            or v_logo_url !~ '^https?://[^[:space:]]+$') then
        raise exception
            'Logo URL must be an http(s) URL of at most 2048 characters.'
            using errcode = '22023';
    end if;

    -- Rate limiting: enforced in the database so it holds across deployments
    -- and cannot be bypassed by calling the RPC directly. One workspace per
    -- account per minute, and at most five created per account. The route
    -- maps errcode 54000 to HTTP 429.
    if exists (
        select 1
        from public.organizations recent
        where recent.created_by = v_user_id
          and recent.created_at > now() - interval '60 seconds'
    ) then
        raise exception
            'You are creating workspaces too quickly. Wait a minute and try again.'
            using errcode = '54000';
    end if;

    if (
        select count(*)
        from public.organizations owned
        where owned.created_by = v_user_id
    ) >= 5 then
        raise exception
            'This account has reached its limit of 5 workspaces. Contact support to raise it.'
            using errcode = '54000';
    end if;

    -- Friendly duplicate error; the unique constraint remains the race-safe
    -- backstop and still surfaces as 23505.
    if exists (
        select 1 from public.organizations existing
        where existing.slug = v_slug
    ) then
        raise exception 'That workspace URL is already taken.'
            using errcode = '23505';
    end if;

    insert into public.organizations (
        name,
        slug,
        website,
        industry,
        company_size,
        contact_email,
        logo_url,
        created_by
    )
    values (
        v_name,
        v_slug,
        v_website,
        nullif(btrim(coalesce(p_industry, '')), ''),
        nullif(btrim(coalesce(p_company_size, '')), ''),
        v_contact_email,
        v_logo_url,
        v_user_id
    )
    returning id into v_organization_id;

    insert into public.organization_memberships (organization_id, user_id, role)
    values (v_organization_id, v_user_id, 'owner');

    return jsonb_build_object('id', v_organization_id, 'slug', v_slug);
end;
$$;

revoke all on function public.create_organization_for_current_user(
    text, text, text, text, text, text, text
) from public, anon;
grant execute on function public.create_organization_for_current_user(
    text, text, text, text, text, text, text
) to authenticated;

-- =============================================================================
-- 7. Slug availability pre-check
-- =============================================================================
-- Called by the signup wizard for inline feedback while typing. The unique
-- constraint on organizations.slug remains the source of truth.

create or replace function public.organization_slug_available(p_slug text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
    v_slug text := lower(btrim(coalesce(p_slug, '')));
begin
    if v_slug !~ '^[a-z0-9]+(-[a-z0-9]+)*$'
       or char_length(v_slug) < 3
       or char_length(v_slug) > 50 then
        return false;
    end if;

    return not exists (
        select 1 from public.organizations existing
        where existing.slug = v_slug
    );
end;
$$;

revoke all on function public.organization_slug_available(text)
    from public, anon;
grant execute on function public.organization_slug_available(text)
    to authenticated;
