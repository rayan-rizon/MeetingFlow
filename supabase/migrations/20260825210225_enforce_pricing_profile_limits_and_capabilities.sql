-- Feature-led plan recut and server-owned saved-profile limits.
--
-- Profile contents remain on the user's Mac. The database stores only opaque
-- UUID slots, which is enough to enforce 1/3/10/unlimited without uploading a
-- resume, job description, or custom instructions.

alter table public.subscription_plans
  add column if not exists max_profiles integer,
  add column if not exists ai_insights_enabled boolean;

update public.subscription_plans
set
  max_profiles = case id
    when 'free' then 1
    when 'starter' then 3
    when 'pro' then 10
    when 'unlimited' then -1
    else 1
  end,
  ai_insights_enabled = id in ('pro', 'unlimited'),
  allowed_models = case id
    when 'free' then array['gemini-2.5-flash-lite']::text[]
    when 'starter' then array[
      'deepseek/deepseek-v4-flash-0731',
      'gemini-2.5-flash-lite'
    ]::text[]
    when 'pro' then array[
      'deepseek/deepseek-v4-flash-0731',
      'gemini-2.5-flash-lite',
      'gemini-2.5-flash',
      'gemini-3.0-flash'
    ]::text[]
    when 'unlimited' then array[
      'deepseek/deepseek-v4-flash-0731',
      'gemini-2.5-flash-lite',
      'gemini-2.5-flash',
      'gemini-2.5-pro',
      'gemini-3.0-flash',
      'gemini-3.0-pro'
    ]::text[]
    else allowed_models
  end
where id in ('free', 'starter', 'pro', 'unlimited');

alter table public.subscription_plans
  alter column max_profiles set default 1,
  alter column max_profiles set not null,
  alter column ai_insights_enabled set default false,
  alter column ai_insights_enabled set not null;

alter table public.subscription_plans
  drop constraint if exists subscription_plans_max_profiles_check;
alter table public.subscription_plans
  add constraint subscription_plans_max_profiles_check
  check (max_profiles = -1 or max_profiles >= 1);

create table if not exists public.saved_profile_slots (
  user_id uuid not null references auth.users(id) on delete cascade,
  profile_id uuid not null,
  created_at timestamptz not null default now(),
  primary key (user_id, profile_id)
);

alter table public.saved_profile_slots enable row level security;

revoke all on table public.saved_profile_slots from public, anon, authenticated;
grant select, insert, delete on table public.saved_profile_slots to authenticated;
grant all on table public.saved_profile_slots to service_role;

drop policy if exists "Users can view own saved profile slots" on public.saved_profile_slots;
create policy "Users can view own saved profile slots"
  on public.saved_profile_slots for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "Users can claim own saved profile slots" on public.saved_profile_slots;
create policy "Users can claim own saved profile slots"
  on public.saved_profile_slots for insert to authenticated
  with check ((select auth.uid()) = user_id);

drop policy if exists "Users can release own saved profile slots" on public.saved_profile_slots;
create policy "Users can release own saved profile slots"
  on public.saved_profile_slots for delete to authenticated
  using ((select auth.uid()) = user_id);

create or replace function public.enforce_saved_profile_limit()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_plan_id text := 'free';
  v_limit integer := 1;
  v_count integer := 0;
begin
  -- Serialize claims per account so concurrent inserts cannot both observe a
  -- free slot and exceed the plan limit.
  perform pg_advisory_xact_lock(hashtextextended(new.user_id::text, 0));

  if exists (
    select 1 from public.saved_profile_slots s
    where s.user_id = new.user_id and s.profile_id = new.profile_id
  ) then
    return new;
  end if;

  select us.plan_id into v_plan_id
  from public.user_subscriptions us
  where us.user_id = new.user_id and us.status in ('active', 'trialing')
  order by us.created_at desc
  limit 1;

  v_plan_id := coalesce(v_plan_id, 'free');
  select sp.max_profiles into v_limit
  from public.subscription_plans sp
  where sp.id = v_plan_id;
  v_limit := coalesce(v_limit, 1);

  if v_limit >= 0 then
    select count(*) into v_count
    from public.saved_profile_slots s
    where s.user_id = new.user_id;

    if v_count >= v_limit then
      raise exception 'saved profile limit reached for plan %', v_plan_id
        using errcode = 'P0003';
    end if;
  end if;

  return new;
end;
$$;

revoke all on function public.enforce_saved_profile_limit() from public, anon, authenticated;
grant execute on function public.enforce_saved_profile_limit() to service_role;

drop trigger if exists enforce_saved_profile_limit_trigger on public.saved_profile_slots;
create trigger enforce_saved_profile_limit_trigger
before insert on public.saved_profile_slots
for each row execute function public.enforce_saved_profile_limit();

-- This older setup table is account-private. Remove broad default grants that
-- predated the tighter Data API posture; RLS remains the second boundary.
revoke all on table public.user_setup_profiles from anon;
revoke all on table public.user_setup_profiles from authenticated;
grant select, insert, update on table public.user_setup_profiles to authenticated;
grant all on table public.user_setup_profiles to service_role;
