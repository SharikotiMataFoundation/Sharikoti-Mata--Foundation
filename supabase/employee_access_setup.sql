-- SHARIKOTI MATA FOUNDATION: employee access foundation
-- Additive migration only. Does not modify or delete smf_recordbook_cloud or its 84 existing records.
-- Run only after reviewing. Bootstrap the Director profile using the verified Auth user UUID.

create table if not exists public.smf_user_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  foundation_owner_id uuid not null references auth.users(id) on delete cascade,
  role text not null check (role in ('director','employee')),
  employee_code text,
  full_name text not null,
  mobile text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint smf_employee_code_required check (role <> 'employee' or employee_code is not null)
);

create unique index if not exists smf_employee_code_per_foundation
  on public.smf_user_profiles(foundation_owner_id, employee_code)
  where role = 'employee';
create unique index if not exists smf_employee_mobile_per_foundation
  on public.smf_user_profiles(foundation_owner_id, mobile)
  where role = 'employee' and mobile is not null;

create table if not exists public.smf_foundation_records (
  id uuid primary key default gen_random_uuid(),
  foundation_owner_id uuid not null references auth.users(id) on delete cascade,
  employee_user_id uuid references auth.users(id) on delete set null,
  register_key text not null,
  record_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists smf_foundation_records_foundation_idx
  on public.smf_foundation_records(foundation_owner_id);
create index if not exists smf_foundation_records_employee_idx
  on public.smf_foundation_records(employee_user_id);

create or replace function public.smf_is_director(p_foundation_owner_id uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.smf_user_profiles p
    where p.user_id = auth.uid()
      and p.foundation_owner_id = p_foundation_owner_id
      and p.role = 'director'
      and p.is_active = true
  );
$$;

create or replace function public.smf_is_active_employee(p_foundation_owner_id uuid)
returns boolean
language sql stable security definer
set search_path = public
as $$
  select exists (
    select 1 from public.smf_user_profiles p
    where p.user_id = auth.uid()
      and p.foundation_owner_id = p_foundation_owner_id
      and p.role = 'employee'
      and p.is_active = true
  );
$$;

alter table public.smf_user_profiles enable row level security;
alter table public.smf_foundation_records enable row level security;

revoke all on public.smf_user_profiles from anon, authenticated;
grant select on public.smf_user_profiles to authenticated;
grant all on public.smf_user_profiles to service_role;

drop policy if exists smf_profiles_read_self on public.smf_user_profiles;
create policy smf_profiles_read_self on public.smf_user_profiles
  for select to authenticated using (user_id = auth.uid());

drop policy if exists smf_profiles_director_read_team on public.smf_user_profiles;
create policy smf_profiles_director_read_team on public.smf_user_profiles
  for select to authenticated using (public.smf_is_director(foundation_owner_id));

revoke all on public.smf_foundation_records from anon, authenticated;
grant select, insert, update, delete on public.smf_foundation_records to authenticated;

drop policy if exists smf_records_read_scope on public.smf_foundation_records;
create policy smf_records_read_scope on public.smf_foundation_records
  for select to authenticated
  using (
    public.smf_is_director(foundation_owner_id)
    or (employee_user_id = auth.uid() and public.smf_is_active_employee(foundation_owner_id))
  );

drop policy if exists smf_records_employee_insert_own on public.smf_foundation_records;
create policy smf_records_employee_insert_own on public.smf_foundation_records
  for insert to authenticated
  with check (
    employee_user_id = auth.uid()
    and public.smf_is_active_employee(foundation_owner_id)
  );

drop policy if exists smf_records_director_insert on public.smf_foundation_records;
create policy smf_records_director_insert on public.smf_foundation_records
  for insert to authenticated
  with check (public.smf_is_director(foundation_owner_id));

drop policy if exists smf_records_director_update on public.smf_foundation_records;
create policy smf_records_director_update on public.smf_foundation_records
  for update to authenticated
  using (public.smf_is_director(foundation_owner_id))
  with check (public.smf_is_director(foundation_owner_id));

drop policy if exists smf_records_director_delete on public.smf_foundation_records;
create policy smf_records_director_delete on public.smf_foundation_records
  for delete to authenticated
  using (public.smf_is_director(foundation_owner_id));

grant execute on function public.smf_is_director(uuid) to authenticated;
grant execute on function public.smf_is_active_employee(uuid) to authenticated;

-- IMPORTANT: Bootstrap the verified Director profile before deploying employee account creation.
-- INSERT INTO public.smf_user_profiles(user_id, foundation_owner_id, role, full_name)
-- VALUES ('VERIFIED_DIRECTOR_AUTH_UUID', 'VERIFIED_DIRECTOR_AUTH_UUID', 'director', 'SHARIKOTI MATA FOUNDATION');
--
-- Employee accounts are created only by the Edge Function using the service-role secret.
-- Do not put the service-role key in index.html or any browser code.
notify pgrst, 'reload schema';
