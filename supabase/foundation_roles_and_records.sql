-- SHARIKOTI MATA FOUNDATION: role-based shared RecordBook foundation
-- Phase 1: add a secure normalized record store and membership roles.
-- This migration is additive. It does NOT alter or delete the existing
-- smf_recordbook_cloud table or its data.
--
-- IMPORTANT:
-- 1) Run this file in the Supabase SQL Editor for the existing project.
-- 2) The existing Director login is promoted by the email below.
-- 3) The current app still uses its old per-account JSON sync until the
--    frontend is migrated to these tables. Do not create employee logins
--    or share the old JSON blob with employees before that migration.

begin;

create table if not exists public.smf_foundations (
  id uuid primary key default gen_random_uuid(),
  slug text not null unique,
  name text not null,
  created_at timestamptz not null default now()
);

insert into public.smf_foundations (slug, name)
values ('sharikoti-mata-foundation', 'SHARIKOTI MATA FOUNDATION')
on conflict (slug) do nothing;

create table if not exists public.smf_foundation_members (
  foundation_id uuid not null references public.smf_foundations(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('director','ceo','employee','district_rep')),
  status text not null default 'active' check (status in ('active','inactive')),
  district_code text,
  created_at timestamptz not null default now(),
  primary key (foundation_id, user_id)
);

-- Safe helper: membership checks run as the table owner, avoiding RLS recursion.
create or replace function public.smf_member_role(p_foundation_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select m.role
  from public.smf_foundation_members m
  where m.foundation_id = p_foundation_id
    and m.user_id = auth.uid()
    and m.status = 'active'
  limit 1;
$$;


create or replace function public.smf_member_district(p_foundation_id uuid)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select m.district_code
  from public.smf_foundation_members m
  where m.foundation_id = p_foundation_id
    and m.user_id = auth.uid()
    and m.status = 'active'
  limit 1;
$$;
create or replace function public.smf_is_foundation_director(p_foundation_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(public.smf_member_role(p_foundation_id) = 'director', false);
$$;

revoke all on function public.smf_member_role(uuid) from public;
revoke all on function public.smf_is_foundation_director(uuid) from public;
revoke all on function public.smf_member_district(uuid) from public;
grant execute on function public.smf_member_role(uuid) to authenticated;
grant execute on function public.smf_is_foundation_director(uuid) to authenticated;
grant execute on function public.smf_member_district(uuid) to authenticated;

create table if not exists public.smf_foundation_records (
  id uuid primary key default gen_random_uuid(),
  foundation_id uuid not null references public.smf_foundations(id) on delete cascade,
  register_key text not null,
  owner_user_id uuid not null references auth.users(id),
  district_code text,
  record_data jsonb not null default '{}'::jsonb,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists smf_foundation_records_foundation_register_idx
  on public.smf_foundation_records (foundation_id, register_key);
create index if not exists smf_foundation_records_owner_idx
  on public.smf_foundation_records (foundation_id, owner_user_id);

alter table public.smf_foundations enable row level security;
alter table public.smf_foundation_members enable row level security;
alter table public.smf_foundation_records enable row level security;

grant select on public.smf_foundations to authenticated;
grant select, insert, update, delete on public.smf_foundation_members to authenticated;
grant select, insert, update, delete on public.smf_foundation_records to authenticated;

drop policy if exists smf_foundations_member_read on public.smf_foundations;
create policy smf_foundations_member_read
on public.smf_foundations for select to authenticated
using (public.smf_member_role(id) is not null);

drop policy if exists smf_members_read_self_or_director on public.smf_foundation_members;
create policy smf_members_read_self_or_director
on public.smf_foundation_members for select to authenticated
using (
  user_id = auth.uid()
  or public.smf_is_foundation_director(foundation_id)
);

drop policy if exists smf_members_director_insert on public.smf_foundation_members;
create policy smf_members_director_insert
on public.smf_foundation_members for insert to authenticated
with check (
  public.smf_is_foundation_director(foundation_id)
  and role in ('ceo','employee','district_rep')
  and user_id <> auth.uid()
);

drop policy if exists smf_members_director_update on public.smf_foundation_members;
create policy smf_members_director_update
on public.smf_foundation_members for update to authenticated
-- The existing target row must already be a non-Director member.
-- This prevents a Director from demoting or modifying another Director row.
using (
  public.smf_is_foundation_director(foundation_id)
  and role in ('ceo','employee','district_rep')
  and user_id <> auth.uid()
)
with check (
  public.smf_is_foundation_director(foundation_id)
  and role in ('ceo','employee','district_rep')
  and user_id <> auth.uid()
);

drop policy if exists smf_members_director_delete on public.smf_foundation_members;
create policy smf_members_director_delete
on public.smf_foundation_members for delete to authenticated
using (
  public.smf_is_foundation_director(foundation_id)
  and user_id <> auth.uid()
  and role <> 'director'
);

-- Director can read every Foundation record. Other active roles can read only
-- records assigned to their own auth user id.
drop policy if exists smf_records_member_read on public.smf_foundation_records;
create policy smf_records_member_read
on public.smf_foundation_records for select to authenticated
using (
  public.smf_is_foundation_director(foundation_id)
  or (
    owner_user_id = auth.uid()
    and public.smf_member_role(foundation_id) in ('ceo','employee')
  )
  or (
    owner_user_id = auth.uid()
    and public.smf_member_role(foundation_id) = 'district_rep'
    and public.smf_member_district(foundation_id) is not null
    and district_code = public.smf_member_district(foundation_id)
  )
);

-- Non-directors may add records only for themselves. Director can add for anyone.
drop policy if exists smf_records_member_insert on public.smf_foundation_records;
create policy smf_records_member_insert
on public.smf_foundation_records for insert to authenticated
with check (
  public.smf_is_foundation_director(foundation_id)
  or (
    owner_user_id = auth.uid()
    and created_by = auth.uid()
    and public.smf_member_role(foundation_id) in ('ceo','employee')
  )
  or (
    owner_user_id = auth.uid()
    and created_by = auth.uid()
    and public.smf_member_role(foundation_id) = 'district_rep'
    and public.smf_member_district(foundation_id) is not null
    and district_code = public.smf_member_district(foundation_id)
  )
);

-- Only Director can edit or delete records. Employees/CEO/representatives
-- receive read + add access to their own assigned records.
drop policy if exists smf_records_director_update on public.smf_foundation_records;
create policy smf_records_director_update
on public.smf_foundation_records for update to authenticated
using (public.smf_is_foundation_director(foundation_id))
with check (public.smf_is_foundation_director(foundation_id));

drop policy if exists smf_records_director_delete on public.smf_foundation_records;
create policy smf_records_director_delete
on public.smf_foundation_records for delete to authenticated
using (public.smf_is_foundation_director(foundation_id));

-- Promote the existing Foundation login as the sole initial Director.
-- This is safe to re-run and does not grant Director to any other account.
insert into public.smf_foundation_members (foundation_id, user_id, role, status)
select f.id, u.id, 'director', 'active'
from public.smf_foundations f
cross join auth.users u
where f.slug = 'sharikoti-mata-foundation'
  and lower(u.email) = lower('sharikotimatafoundation@gmail.com')
on conflict (foundation_id, user_id)
do update set role = 'director', status = 'active';

-- Fail the migration if the configured Director Auth account is missing.
-- This prevents a seemingly successful setup with zero active Directors.
do $smf_director_check$
begin
  if not exists (
    select 1
    from public.smf_foundation_members m
    join public.smf_foundations f on f.id = m.foundation_id
    join auth.users u on u.id = m.user_id
    where f.slug = 'sharikoti-mata-foundation'
      and lower(u.email) = lower('sharikotimatafoundation@gmail.com')
      and m.role = 'director'
      and m.status = 'active'
  ) then
    raise exception
      'Director account not found in Supabase Auth. Create/verify the Foundation Director login before applying this migration.';
  end if;
end
$smf_director_check$;

commit;

-- Verification after running:
-- select f.name, u.email, m.role, m.status
-- from public.smf_foundation_members m
-- join public.smf_foundations f on f.id = m.foundation_id
-- join auth.users u on u.id = m.user_id
-- where f.slug = 'sharikoti-mata-foundation';
