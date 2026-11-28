-- SHARIKOTI MATA FOUNDATION: register-level member permissions
-- Additive migration. Apply only after:
--   1) foundation_roles_and_records.sql
--   2) shared_recordbook_register_schema.sql
-- This migration does not modify or delete the legacy smf_recordbook_cloud data.
--
-- Director assigns each non-director member the registers they may use.
-- A member can read/add only their own rows in assigned registers.
-- Only Director can update/delete any shared record.

begin;

-- Every shared record must point to a register definition belonging to the
-- same Foundation. RESTRICT prevents deleting a register that still has data.
-- Fail clearly rather than silently orphaning or deleting existing records.
do $smf_fk$
begin
  if not exists (
    select 1
    from pg_constraint
    where conname = 'smf_records_foundation_register_fk'
      and conrelid = 'public.smf_foundation_records'::regclass
  ) then
    if exists (
      select 1
      from public.smf_foundation_records rec
      left join public.smf_foundation_registers reg
        on reg.foundation_id = rec.foundation_id
       and reg.register_key = rec.register_key
      where reg.foundation_id is null
    ) then
      raise exception
        'Cannot add register foreign key: one or more records reference a missing Foundation register definition. Resolve those rows before retrying.';
    end if;

    alter table public.smf_foundation_records
      add constraint smf_records_foundation_register_fk
      foreign key (foundation_id, register_key)
      references public.smf_foundation_registers (foundation_id, register_key)
      on delete restrict;
  end if;
end
$smf_fk$;

create table if not exists public.smf_foundation_register_permissions (
  foundation_id uuid not null,
  user_id uuid not null,
  register_key text not null,
  can_read boolean not null default true,
  can_add boolean not null default true,
  granted_by uuid not null default auth.uid() references auth.users(id),
  granted_at timestamptz not null default now(),
  primary key (foundation_id, user_id, register_key),
  foreign key (foundation_id, user_id)
    references public.smf_foundation_members(foundation_id, user_id)
    on delete cascade,
  foreign key (foundation_id, register_key)
    references public.smf_foundation_registers(foundation_id, register_key)
    on delete cascade,
  check (not can_add or can_read)
);

create index if not exists smf_foundation_register_permissions_user_idx
  on public.smf_foundation_register_permissions (foundation_id, user_id);

-- Preserve the original grant audit metadata on permission updates/upserts.
-- A later Director may change can_read/can_add, but cannot rewrite who
-- originally granted the permission or when it was first granted.
create or replace function public.smf_preserve_register_permission_grant_metadata()
returns trigger
language plpgsql
set search_path = pg_catalog, public
as $smf_grant_audit$
begin
  new.granted_by := old.granted_by;
  new.granted_at := old.granted_at;
  return new;
end;
$smf_grant_audit$;

revoke all on function public.smf_preserve_register_permission_grant_metadata()
  from public, anon, authenticated;

drop trigger if exists smf_preserve_register_permission_grant_metadata
  on public.smf_foundation_register_permissions;
create trigger smf_preserve_register_permission_grant_metadata
before update on public.smf_foundation_register_permissions
for each row
execute function public.smf_preserve_register_permission_grant_metadata();

alter table public.smf_foundation_register_permissions enable row level security;
grant select, insert, update, delete
  on public.smf_foundation_register_permissions to authenticated;

drop policy if exists smf_register_permissions_self_or_director_read
  on public.smf_foundation_register_permissions;
create policy smf_register_permissions_self_or_director_read
on public.smf_foundation_register_permissions for select to authenticated
using (
  (
    user_id = auth.uid()
    and public.smf_member_role(foundation_id) is not null
  )
  or public.smf_is_foundation_director(foundation_id)
);

drop policy if exists smf_register_permissions_director_insert
  on public.smf_foundation_register_permissions;
create policy smf_register_permissions_director_insert
on public.smf_foundation_register_permissions for insert to authenticated
with check (
  public.smf_is_foundation_director(foundation_id)
  and granted_by = auth.uid()
  and exists (
    select 1
    from public.smf_foundation_members m
    where m.foundation_id = smf_foundation_register_permissions.foundation_id
      and m.user_id = smf_foundation_register_permissions.user_id
      and m.status = 'active'
      and m.role in ('ceo','employee','district_rep')
  )
);

drop policy if exists smf_register_permissions_director_update
  on public.smf_foundation_register_permissions;
create policy smf_register_permissions_director_update
on public.smf_foundation_register_permissions for update to authenticated
using (public.smf_is_foundation_director(foundation_id))
with check (
  public.smf_is_foundation_director(foundation_id)
  and exists (
    select 1
    from public.smf_foundation_members m
    where m.foundation_id = smf_foundation_register_permissions.foundation_id
      and m.user_id = smf_foundation_register_permissions.user_id
      and m.status = 'active'
      and m.role in ('ceo','employee','district_rep')
  )
);

drop policy if exists smf_register_permissions_director_delete
  on public.smf_foundation_register_permissions;
create policy smf_register_permissions_director_delete
on public.smf_foundation_register_permissions for delete to authenticated
using (public.smf_is_foundation_director(foundation_id));

-- Register definitions are visible only to the Director or members assigned
-- that register. This prevents register names/columns from leaking by default.
drop policy if exists smf_registers_member_read on public.smf_foundation_registers;
create policy smf_registers_member_read
on public.smf_foundation_registers for select to authenticated
using (
  public.smf_is_foundation_director(foundation_id)
  or exists (
    select 1
    from public.smf_foundation_register_permissions p
    where p.foundation_id = smf_foundation_registers.foundation_id
      and p.register_key = smf_foundation_registers.register_key
      and p.user_id = auth.uid()
      and p.can_read
      and public.smf_member_role(smf_foundation_registers.foundation_id) is not null
  )
);

-- Replace the broad role-only record read rule with register-level permission.
drop policy if exists smf_records_member_read on public.smf_foundation_records;
create policy smf_records_member_read
on public.smf_foundation_records for select to authenticated
using (
  public.smf_is_foundation_director(foundation_id)
  or (
    owner_user_id = auth.uid()
    and public.smf_member_role(foundation_id) in ('ceo','employee')
    and exists (
      select 1
      from public.smf_foundation_register_permissions p
      where p.foundation_id = smf_foundation_records.foundation_id
        and p.register_key = smf_foundation_records.register_key
        and p.user_id = auth.uid()
        and p.can_read
    )
  )
  or (
    owner_user_id = auth.uid()
    and public.smf_member_role(foundation_id) = 'district_rep'
    and public.smf_member_district(foundation_id) is not null
    and district_code = public.smf_member_district(foundation_id)
    and exists (
      select 1
      from public.smf_foundation_register_permissions p
      where p.foundation_id = smf_foundation_records.foundation_id
        and p.register_key = smf_foundation_records.register_key
        and p.user_id = auth.uid()
        and p.can_read
    )
  )
);

-- Adding requires Director or an explicit can_add grant for this register.
drop policy if exists smf_records_member_insert on public.smf_foundation_records;
create policy smf_records_member_insert
on public.smf_foundation_records for insert to authenticated
with check (
  public.smf_is_foundation_director(foundation_id)
  or (
    owner_user_id = auth.uid()
    and created_by = auth.uid()
    and public.smf_member_role(foundation_id) in ('ceo','employee')
    and exists (
      select 1
      from public.smf_foundation_register_permissions p
      where p.foundation_id = smf_foundation_records.foundation_id
        and p.register_key = smf_foundation_records.register_key
        and p.user_id = auth.uid()
        and p.can_read
        and p.can_add
    )
  )
  or (
    owner_user_id = auth.uid()
    and created_by = auth.uid()
    and public.smf_member_role(foundation_id) = 'district_rep'
    and public.smf_member_district(foundation_id) is not null
    and district_code = public.smf_member_district(foundation_id)
    and exists (
      select 1
      from public.smf_foundation_register_permissions p
      where p.foundation_id = smf_foundation_records.foundation_id
        and p.register_key = smf_foundation_records.register_key
        and p.user_id = auth.uid()
        and p.can_read
        and p.can_add
    )
  )
);

commit;

-- Verification (run after applying):
-- select f.name, u.email, m.role, r.register_name, p.can_read, p.can_add
-- from public.smf_foundation_register_permissions p
-- join public.smf_foundation_members m
--   on m.foundation_id = p.foundation_id and m.user_id = p.user_id
-- join public.smf_foundation_registers r
--   on r.foundation_id = p.foundation_id and r.register_key = p.register_key
-- join public.smf_foundations f on f.id = p.foundation_id
-- join auth.users u on u.id = p.user_id
-- where f.slug = 'sharikoti-mata-foundation'
-- order by u.email, r.sort_order, r.register_name;
