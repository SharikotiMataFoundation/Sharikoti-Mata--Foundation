-- SHARIKOTI MATA FOUNDATION RecordBook cloud sync
-- Run this script in the Supabase SQL Editor for project paqyodrcaodxyjuxeoln.
-- This creates the single per-account JSONB row expected by index.html.
-- Existing application tables and their data are not modified.

create table if not exists public.smf_recordbook_cloud (
  owner_id uuid primary key references auth.users(id) on delete cascade,
  record_data jsonb not null default '[]'::jsonb,
  updated_at timestamptz not null default now()
);

alter table public.smf_recordbook_cloud enable row level security;

grant select, insert, update on public.smf_recordbook_cloud to authenticated;

drop policy if exists "Users can read their own RecordBook" on public.smf_recordbook_cloud;
create policy "Users can read their own RecordBook"
  on public.smf_recordbook_cloud
  for select
  to authenticated
  using (auth.uid() = owner_id);

drop policy if exists "Users can insert their own RecordBook" on public.smf_recordbook_cloud;
create policy "Users can insert their own RecordBook"
  on public.smf_recordbook_cloud
  for insert
  to authenticated
  with check (auth.uid() = owner_id);

drop policy if exists "Users can update their own RecordBook" on public.smf_recordbook_cloud;
create policy "Users can update their own RecordBook"
  on public.smf_recordbook_cloud
  for update
  to authenticated
  using (auth.uid() = owner_id)
  with check (auth.uid() = owner_id);

-- Enable Supabase Realtime for this table, without failing if already enabled.
do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'smf_recordbook_cloud'
  ) then
    alter publication supabase_realtime add table public.smf_recordbook_cloud;
  end if;
end
$$;
