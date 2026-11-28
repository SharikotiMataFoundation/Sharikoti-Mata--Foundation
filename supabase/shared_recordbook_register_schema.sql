-- SHARIKOTI MATA FOUNDATION: shared register definitions and safe import tracking
-- Additive extension for the role-based shared RecordBook.
-- This file does not modify or delete smf_recordbook_cloud or existing records.
-- Apply only after foundation_roles_and_records.sql has been reviewed and approved.

begin;

create table if not exists public.smf_foundation_registers (
  id uuid primary key default gen_random_uuid(),
  foundation_id uuid not null references public.smf_foundations(id) on delete cascade,
  register_key text not null,
  register_name text not null,
  columns_data jsonb not null default '[]'::jsonb,
  sort_order integer not null default 0,
  created_by uuid not null default auth.uid() references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (foundation_id, register_key),
  check (jsonb_typeof(columns_data) = 'array')
);

create index if not exists smf_foundation_registers_order_idx
  on public.smf_foundation_registers (foundation_id, sort_order, register_key);

alter table public.smf_foundation_registers enable row level security;
grant select, insert, update, delete on public.smf_foundation_registers to authenticated;

drop policy if exists smf_registers_member_read on public.smf_foundation_registers;
create policy smf_registers_member_read
on public.smf_foundation_registers for select to authenticated
using (public.smf_member_role(foundation_id) is not null);

drop policy if exists smf_registers_director_insert on public.smf_foundation_registers;
create policy smf_registers_director_insert
on public.smf_foundation_registers for insert to authenticated
with check (public.smf_is_foundation_director(foundation_id));

drop policy if exists smf_registers_director_update on public.smf_foundation_registers;
create policy smf_registers_director_update
on public.smf_foundation_registers for update to authenticated
using (public.smf_is_foundation_director(foundation_id))
with check (public.smf_is_foundation_director(foundation_id));

drop policy if exists smf_registers_director_delete on public.smf_foundation_registers;
create policy smf_registers_director_delete
on public.smf_foundation_registers for delete to authenticated
using (public.smf_is_foundation_director(foundation_id));

-- A one-time import marker prevents a browser retry from duplicating legacy
-- JSON rows. One source owner + source table may be imported once per foundation.
create table if not exists public.smf_foundation_imports (
  foundation_id uuid not null references public.smf_foundations(id) on delete cascade,
  source_table text not null,
  source_owner_user_id uuid not null references auth.users(id),
  imported_by uuid not null default auth.uid() references auth.users(id),
  imported_at timestamptz not null default now(),
  imported_registers integer not null default 0,
  imported_records integer not null default 0,
  primary key (foundation_id, source_table, source_owner_user_id)
);

alter table public.smf_foundation_imports enable row level security;
grant select, insert on public.smf_foundation_imports to authenticated;

drop policy if exists smf_imports_director_read on public.smf_foundation_imports;
create policy smf_imports_director_read
on public.smf_foundation_imports for select to authenticated
using (public.smf_is_foundation_director(foundation_id));

drop policy if exists smf_imports_director_insert on public.smf_foundation_imports;
create policy smf_imports_director_insert
on public.smf_foundation_imports for insert to authenticated
with check (
  public.smf_is_foundation_director(foundation_id)
  and imported_by = auth.uid()
);

commit;

-- Verification:
-- select r.register_key, r.register_name, jsonb_array_length(r.columns_data) as column_count
-- from public.smf_foundation_registers r
-- join public.smf_foundations f on f.id = r.foundation_id
-- where f.slug = 'sharikoti-mata-foundation'
-- order by r.sort_order, r.register_key;
--
-- select * from public.smf_foundation_imports;
