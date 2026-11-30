-- SHARIKOTI MATA FOUNDATION RecordBook secure foundation
-- Run in Supabase SQL Editor only after downloading a database backup.
-- This creates NEW tables; it does not delete or alter existing RecordBook data.

create extension if not exists pgcrypto;

create table if not exists public.smf_user_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  mobile text not null unique,
  role text not null default 'employee' check (role in ('director','employee')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.smf_foundation_records (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references auth.users(id) on delete restrict,
  register_id text not null,
  record_data jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists smf_foundation_records_owner_idx
  on public.smf_foundation_records(owner_id);
create index if not exists smf_foundation_records_register_idx
  on public.smf_foundation_records(register_id);

create or replace function public.smf_is_active_director()
returns boolean language sql stable security definer
set search_path = public, auth
as $$
  select exists (
    select 1 from public.smf_user_profiles p
    where p.user_id = auth.uid() and p.role = 'director' and p.is_active = true
  );
$$;

alter table public.smf_user_profiles enable row level security;
alter table public.smf_foundation_records enable row level security;

drop policy if exists "profile read self or director" on public.smf_user_profiles;
create policy "profile read self or director"
on public.smf_user_profiles for select to authenticated
using (user_id = auth.uid() or public.smf_is_active_director());

drop policy if exists "records read own or director" on public.smf_foundation_records;
create policy "records read own or director"
on public.smf_foundation_records for select to authenticated
using (owner_id = auth.uid() or public.smf_is_active_director());

drop policy if exists "employees insert own records" on public.smf_foundation_records;
create policy "employees insert own records"
on public.smf_foundation_records for insert to authenticated
with check (owner_id = auth.uid() and exists (
  select 1 from public.smf_user_profiles p
  where p.user_id = auth.uid() and p.is_active = true
));

drop policy if exists "employees update own records or director" on public.smf_foundation_records;
create policy "employees update own records or director"
on public.smf_foundation_records for update to authenticated
using (owner_id = auth.uid() or public.smf_is_active_director())
with check (owner_id = auth.uid() or public.smf_is_active_director());

drop policy if exists "employees delete own records or director" on public.smf_foundation_records;
create policy "employees delete own records or director"
on public.smf_foundation_records for delete to authenticated
using (owner_id = auth.uid() or public.smf_is_active_director());

-- IMPORTANT: Do not insert a Director profile using a guessed user ID.
-- After confirming the Director's Auth user UUID, bootstrap it using:
-- insert into public.smf_user_profiles(user_id, full_name, mobile, role)
-- values ('AUTH-USER-UUID', 'Director', 'DIRECTOR-MOBILE', 'director');
--
-- New employee profiles are created by the Edge Function using the service role.
-- Never expose the service-role key in browser JavaScript.
