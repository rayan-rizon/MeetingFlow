-- Two abuse/safety gaps found in the billing security audit.
--
-- 1. `delete_own_account` removed the auth user while a Stripe subscription
--    could still be live. The database cannot cancel it, so the card kept being
--    charged for an account that no longer existed and the webhook could no
--    longer find anyone to attribute it to. Deletion now requires the
--    subscription to be cancelled (or set to end) first.
-- 2. `sync-subscription` and `create-portal` call Stripe on every request with
--    no limit of their own. Stripe's rate limit is per account, so one signed-in
--    user looping either endpoint could starve checkout for everyone else.

create or replace function public.delete_own_account()
returns void
language plpgsql
security definer
set search_path = public, pg_catalog, auth
as $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  if public.is_admin(v_user) then
    raise exception 'remove your admin role before deleting this account'
      using errcode = '42501';
  end if;

  if exists (
    select 1 from public.user_subscriptions us
    where us.user_id = v_user
      and us.plan_id <> 'free'
      and us.stripe_subscription_id is not null
      and us.status in ('active', 'trialing', 'past_due', 'unpaid')
      and not coalesce(us.cancel_at_period_end, false)
  ) then
    raise exception 'cancel your subscription before deleting this account'
      using errcode = 'P0004';
  end if;

  delete from auth.users where id = v_user;
end;
$$;

revoke all on function public.delete_own_account() from public, anon;
grant execute on function public.delete_own_account() to authenticated;

create table if not exists public.user_action_throttle (
  user_id uuid not null references auth.users(id) on delete cascade,
  action text not null,
  last_at timestamptz not null default now(),
  primary key (user_id, action)
);

alter table public.user_action_throttle enable row level security;
revoke all on public.user_action_throttle from public, anon, authenticated;
grant all on public.user_action_throttle to service_role;

/*
 * Admit one call per `p_min_interval_seconds` for this user and action.
 * Returns the seconds to wait (0 = admitted). Atomic: two concurrent calls
 * cannot both be admitted.
 */
create or replace function public.throttle_user_action(
  p_user_id uuid, p_action text, p_min_interval_seconds integer
) returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_last timestamptz;
  v_wait integer;
begin
  insert into public.user_action_throttle (user_id, action, last_at)
  values (p_user_id, p_action, now())
  on conflict (user_id, action) do nothing;
  if found then return 0; end if;

  select t.last_at into v_last from public.user_action_throttle t
  where t.user_id = p_user_id and t.action = p_action
  for update;

  v_wait := ceil(greatest(0, p_min_interval_seconds - extract(epoch from (now() - v_last))))::integer;
  if v_wait > 0 then return v_wait; end if;

  update public.user_action_throttle set last_at = now()
  where user_id = p_user_id and action = p_action;
  return 0;
end;
$$;

revoke all on function public.throttle_user_action(uuid, text, integer) from public, anon, authenticated;
grant execute on function public.throttle_user_action(uuid, text, integer) to service_role;
