create table if not exists public.user_sessions (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  meeting_type text not null default 'General',
  question_count integer not null default 0 check (question_count >= 0),
  duration_minutes integer not null default 0 check (duration_minutes >= 0),
  started_at timestamptz,
  ended_at timestamptz not null default timezone('utc', now()),
  summary text not null default '',
  created_at timestamptz not null default timezone('utc', now())
);

create index if not exists user_sessions_user_ended_idx
  on public.user_sessions (user_id, ended_at desc);

alter table public.user_sessions enable row level security;

drop policy if exists "Users can view own sessions" on public.user_sessions;
create policy "Users can view own sessions"
on public.user_sessions
for select
using (auth.uid() = user_id);

drop policy if exists "Users can insert own sessions" on public.user_sessions;
create policy "Users can insert own sessions"
on public.user_sessions
for insert
to authenticated
with check (auth.uid() = user_id);

grant select, insert on public.user_sessions to authenticated;
