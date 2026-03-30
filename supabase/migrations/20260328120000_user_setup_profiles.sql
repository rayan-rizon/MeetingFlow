create table if not exists public.user_setup_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'Software Engineer',
  experience_level text not null default 'Mid-Level',
  company_name text not null default '',
  job_description text not null default '',
  job_post_url text not null default '',
  resume_text text not null default '',
  extra_context text not null default '',
  meeting_type text not null default 'Interview',
  interview_language text not null default 'en',
  created_at timestamptz not null default timezone('utc', now()),
  updated_at timestamptz not null default timezone('utc', now()),
  constraint user_setup_profiles_meeting_type_check
    check (
      meeting_type in (
        'Interview',
        'Business Meeting',
        'Client / Support Call',
        'Presentation / Workshop',
        'Casual Conversation',
        'Brainstorming / Ideation',
        'General'
      )
    )
);

create or replace function public.set_user_setup_profiles_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = timezone('utc', now());
  return new;
end;
$$;

drop trigger if exists user_setup_profiles_set_updated_at on public.user_setup_profiles;
create trigger user_setup_profiles_set_updated_at
before update on public.user_setup_profiles
for each row
execute function public.set_user_setup_profiles_updated_at();

alter table public.user_setup_profiles enable row level security;

drop policy if exists "Users can view own setup profile" on public.user_setup_profiles;
create policy "Users can view own setup profile"
on public.user_setup_profiles
for select
to authenticated
using (auth.uid() = user_id);

drop policy if exists "Users can insert own setup profile" on public.user_setup_profiles;
create policy "Users can insert own setup profile"
on public.user_setup_profiles
for insert
to authenticated
with check (auth.uid() = user_id);

drop policy if exists "Users can update own setup profile" on public.user_setup_profiles;
create policy "Users can update own setup profile"
on public.user_setup_profiles
for update
to authenticated
using (auth.uid() = user_id)
with check (auth.uid() = user_id);

grant select, insert, update on public.user_setup_profiles to authenticated;
