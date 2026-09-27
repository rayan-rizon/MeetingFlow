-- Re-base plan minute estimates on the default setup.
--
-- `usage_limit_minutes` was credit_limit / 17: two Deepgram Flux lanes (15.6
-- credits a minute) plus AI. The default is now Smart Saver with the
-- interviewer lane on Soniox (2.4 credits per lane-minute, suspended when
-- idle) and the microphone on-device, plus ~1.7 credits of AI work a minute.
-- 4.5 rounds that up to leave room for retries and screen analysis. Cloud
-- Quality on two Flux lanes still burns ~17 a minute; the estimate is the
-- default, and the Terms say so.
--
-- The rate lives in one function so the plan editor and this backfill cannot
-- disagree, and the clients mirror it (AppConfig.estimatedMixedCreditsPerMinute
-- on macOS and Windows).

create or replace function public.plan_minutes_estimate(p_credit_limit integer)
returns integer
language sql
immutable
set search_path to ''
as $$
  select case
    when p_credit_limit < 0 then -1
    else greatest(1, floor(p_credit_limit / 4.5))::integer
  end;
$$;

update public.subscription_plans
set usage_limit_minutes = public.plan_minutes_estimate(credit_limit);

create or replace function public.admin_update_plan(p_id text, p_name text, p_price_usd_cents integer, p_price_bdt_cents integer, p_credit_limit integer, p_credit_limit_bdt integer, p_max_rpm integer, p_burst_capacity integer, p_burst_refill_per_min integer, p_hourly_capacity integer, p_vision_tier text, p_sort_order integer, p_is_active boolean)
 returns boolean
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;

  if p_credit_limit < -1 or p_credit_limit_bdt < -1 then
    raise exception 'Credit limits must be -1 (unlimited) or a positive number';
  end if;
  if p_price_usd_cents < 0 or p_price_bdt_cents < 0 then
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
    price_bdt_cents = p_price_bdt_cents,
    credit_limit = p_credit_limit,
    credit_limit_bdt = p_credit_limit_bdt,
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
