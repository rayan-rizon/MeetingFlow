-- Global USD pricing only, and a 40% cut to every credit allowance.
--
-- BDT (Bangladesh) pricing and local payment are retired. The BDT columns are
-- kept, not dropped: desktop builds already in users' hands select them, and a
-- missing column would break their plan screens. They are mirrored to the USD
-- values instead, so any code path that still branches on currency — in this
-- database or in an old client — reaches the same answer.
--
-- The one live BDT subscription is grandfathered: its Stripe price id stays on
-- subscription_plans.stripe_price_id_bdt*, which the webhook still maps to the
-- plan, and its allowance becomes the global one.

-- 1. Credits (-40%). Plans: 200/1600/4200/9000 -> 120/1000/2500/5500.
update public.subscription_plans set credit_limit = case id
    when 'free' then 120
    when 'starter' then 1000
    when 'pro' then 2500
    when 'unlimited' then 5500
    else credit_limit
  end;
update public.subscription_plans set
  credit_limit_bdt = credit_limit,
  usage_limit_minutes = public.plan_minutes_estimate(credit_limit);

-- Packs: 1100/2400/5200 -> 660/1440/3120.
update public.credit_packs set credits = case id
    when 'boost' then 660
    when 'plus' then 1440
    when 'power' then 3120
    else credits
  end,
  updated_at = now();
update public.credit_packs set credits_bdt = credits;

-- 2. Every account is priced in USD, and stays that way. The trigger is named
--    to sort before profiles_lock_billing_region, so an old client or old code
--    writing BDT is coerced before the lock compares old and new.
update public.profiles set currency = 'USD' where currency is distinct from 'USD';

create or replace function public.force_usd_profile_currency()
returns trigger
language plpgsql
set search_path to ''
as $$
begin
  new.currency := 'USD';
  return new;
end;
$$;

drop trigger if exists aa_profiles_force_usd on public.profiles;
create trigger aa_profiles_force_usd
  before insert or update on public.profiles
  for each row execute function public.force_usd_profile_currency();

-- 3. The admin editors no longer send BDT values; keep the signatures (older
--    admin builds still call them) but mirror USD into the BDT columns.
create or replace function public.admin_update_plan(p_id text, p_name text, p_price_usd_cents integer, p_price_bdt_cents integer, p_credit_limit integer, p_credit_limit_bdt integer, p_max_rpm integer, p_burst_capacity integer, p_burst_refill_per_min integer, p_hourly_capacity integer, p_vision_tier text, p_sort_order integer, p_is_active boolean)
 returns boolean
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;

  if p_credit_limit < -1 then
    raise exception 'Credit limits must be -1 (unlimited) or a positive number';
  end if;
  if p_price_usd_cents < 0 then
    raise exception 'Prices cannot be negative';
  end if;
  if p_vision_tier is not null and p_vision_tier not in ('none', 'basic', 'advanced') then
    raise exception 'Vision tier must be none, basic or advanced';
  end if;
  if p_burst_capacity is not null and p_burst_capacity < 1 then
    raise exception 'Burst capacity must be at least 1';
  end if;
  if p_burst_capacity is not null and p_burst_refill_per_min is not null
     and p_burst_refill_per_min > p_burst_capacity then
    raise exception 'Refill rate cannot exceed burst capacity';
  end if;

  update public.subscription_plans set
    name = coalesce(nullif(trim(p_name), ''), name),
    price_usd_cents = p_price_usd_cents,
    credit_limit = p_credit_limit,
    -- BDT retired: mirror USD so any currency branch agrees.
    credit_limit_bdt = p_credit_limit,
    max_rpm = coalesce(p_max_rpm, max_rpm),
    burst_capacity = coalesce(p_burst_capacity, burst_capacity),
    burst_refill_per_min = coalesce(p_burst_refill_per_min, burst_refill_per_min),
    hourly_capacity = coalesce(p_hourly_capacity, hourly_capacity),
    vision_tier = coalesce(p_vision_tier, vision_tier),
    sort_order = coalesce(p_sort_order, sort_order),
    is_active = coalesce(p_is_active, is_active),
    usage_limit_minutes = public.plan_minutes_estimate(p_credit_limit)
  where id = p_id;
  return found;
end;
$function$;

create or replace function public.admin_update_credit_pack(p_id text, p_name text, p_credits integer, p_credits_bdt integer, p_price_usd_cents integer, p_price_bdt_cents integer, p_is_active boolean, p_sort_order integer)
 returns boolean
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_credits <= 0 then
    raise exception 'Credit grants must be positive';
  end if;
  if p_price_usd_cents <= 0 then
    raise exception 'Prices must be positive';
  end if;

  update public.credit_packs set
    name = coalesce(nullif(trim(p_name), ''), name),
    credits = p_credits,
    -- BDT retired: mirror USD so any currency branch agrees.
    credits_bdt = p_credits,
    price_usd_cents = p_price_usd_cents,
    is_active = coalesce(p_is_active, is_active),
    sort_order = coalesce(p_sort_order, sort_order),
    updated_at = now()
  where id = p_id;
  return found;
end;
$function$;
