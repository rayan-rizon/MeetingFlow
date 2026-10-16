-- Exact charge amounts are catalogue data. No user subscription is modified.
alter table public.subscription_plans
  add column price_usd_annual_cents integer,
  add column pricing_revision bigint not null default 0;
update public.subscription_plans set price_usd_annual_cents = case
  when id = 'free' then 0 when id = 'starter' then 9999
  when id = 'pro' then 14999 when id = 'unlimited' then 19999
  else price_usd_cents * 12 end;
alter table public.subscription_plans alter column price_usd_annual_cents set not null;
alter table public.subscription_plans add constraint subscription_annual_nonnegative check (price_usd_annual_cents >= 0);

-- Retain every historical price: renewals must still map to the right tier.
create table public.subscription_plan_prices (
  stripe_price_id text primary key check (stripe_price_id ~ '^price_[A-Za-z0-9]+$'),
  plan_id text not null references public.subscription_plans(id),
  created_at timestamptz not null default now()
);
alter table public.subscription_plan_prices enable row level security;
revoke all on public.subscription_plan_prices from public, anon, authenticated;
grant select, insert on public.subscription_plan_prices to service_role;
insert into public.subscription_plan_prices(stripe_price_id,plan_id)
select price_id,p.id from public.subscription_plans p
cross join lateral unnest(array[p.stripe_price_id_usd,p.stripe_price_id_usd_annual,
  p.stripe_price_id_bdt,p.stripe_price_id_bdt_annual]) price_id
where price_id is not null on conflict do nothing;

create function public.retain_plan_price_history()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  -- Old clients/RPCs must not publish a display-only price change.
  if auth.role() = 'authenticated' and
    (new.price_usd_cents is distinct from old.price_usd_cents
     or new.price_usd_annual_cents is distinct from old.price_usd_annual_cents
     or new.stripe_price_id_usd is distinct from old.stripe_price_id_usd
     or new.stripe_price_id_usd_annual is distinct from old.stripe_price_id_usd_annual) then
    raise exception 'Publish price changes through the billing catalogue' using errcode='42501';
  end if;
  insert into public.subscription_plan_prices(stripe_price_id,plan_id)
    select v,old.id from unnest(array[old.stripe_price_id_usd,old.stripe_price_id_usd_annual,
      old.stripe_price_id_bdt,old.stripe_price_id_bdt_annual,
      new.stripe_price_id_usd,new.stripe_price_id_usd_annual]) v
    where v is not null on conflict do nothing;
  new.pricing_revision := old.pricing_revision + 1;
  return new;
end;
$$;
revoke all on function public.retain_plan_price_history() from public,anon,authenticated;
create trigger retain_plan_price_history before update on public.subscription_plans
for each row execute function public.retain_plan_price_history();

-- Called only after Stripe has accepted both exact amounts. CAS prevents a
-- slow publisher from overwriting a newer catalogue; abandoned Stripe Prices
-- are harmless, since no checkout references them.
create function public.publish_billing_plan(p_admin uuid,p_expected_revision bigint,p_patch jsonb)
returns boolean language plpgsql security definer set search_path = '' as $$
declare
  v public.subscription_plans%rowtype;
  v_month integer := (p_patch->>'price_usd_cents')::integer;
  v_year integer := (p_patch->>'price_usd_annual_cents')::integer;
  v_credits integer := (p_patch->>'credit_limit')::integer;
begin
  if not exists(select 1 from public.user_roles where user_id=p_admin and role='admin') then
    raise exception 'forbidden' using errcode='42501';
  end if;
  select * into v from public.subscription_plans where id=p_patch->>'id' for update;
  if not found then raise exception 'Unknown plan' using errcode='22023'; end if;
  if p_expected_revision is null or v.pricing_revision <> p_expected_revision then
    raise exception 'Plan changed. Reload before saving.' using errcode='40001';
  end if;
  if v_month is null or v_year is null or v_credits is null or v_month<0 or v_year<0 or v_credits < -1
    or (v.id='free' and (v_month<>0 or v_year<>0))
    or (v.id<>'free' and (v_month=0 or v_year=0))
    or nullif(trim(p_patch->>'name'),'') is null
    or coalesce(p_patch->>'vision_tier','') not in ('none','basic','advanced')
    or coalesce((p_patch->>'burst_capacity')::integer,0)<1
    or coalesce((p_patch->>'burst_refill_per_min')::integer,0)<1
    or (p_patch->>'burst_refill_per_min')::integer > (p_patch->>'burst_capacity')::integer
    or coalesce((p_patch->>'hourly_capacity')::integer,0)<1
    or (v.id<>'free' and (coalesce(p_patch->>'stripe_price_id_usd','') !~ '^price_[A-Za-z0-9]+$'
      or coalesce(p_patch->>'stripe_price_id_usd_annual','') !~ '^price_[A-Za-z0-9]+$')) then
    raise exception 'Invalid catalogue values' using errcode='22023';
  end if;
  update public.subscription_plans set
    name=trim(p_patch->>'name'), price_usd_cents=v_month, price_usd_annual_cents=v_year,
    stripe_price_id_usd=p_patch->>'stripe_price_id_usd',
    stripe_price_id_usd_annual=p_patch->>'stripe_price_id_usd_annual',
    credit_limit=v_credits, credit_limit_bdt=v_credits,
    usage_limit_minutes=public.plan_minutes_estimate(v_credits),
    max_rpm=(p_patch->>'max_rpm')::integer,
    burst_capacity=(p_patch->>'burst_capacity')::integer,
    burst_refill_per_min=(p_patch->>'burst_refill_per_min')::integer,
    hourly_capacity=(p_patch->>'hourly_capacity')::integer,
    vision_tier=p_patch->>'vision_tier',sort_order=(p_patch->>'sort_order')::integer,
    is_active=(p_patch->>'is_active')::boolean
  where id=v.id;
  return true;
end;
$$;
revoke all on function public.publish_billing_plan(uuid,bigint,jsonb) from public,anon,authenticated;
grant execute on function public.publish_billing_plan(uuid,bigint,jsonb) to service_role;

-- Selected-plan validation is shared by updated clients. Older native clients
-- retain their existing RPC and still receive final enforcement at checkout.
create function public.validate_signup_promo(p_code text,p_user_id uuid,p_plan_id text default null)
returns table(is_valid boolean,discount_percent integer,error_message text)
language plpgsql security definer set search_path = '' as $$
declare v public.promo_codes%rowtype;
begin
  if auth.uid() is null or p_user_id is distinct from auth.uid() then
    return query select false,null::integer,'Sign in to check this code.'::text; return;
  end if;
  select * into v from public.promo_codes where code=upper(trim(p_code)) and is_active;
  if not found then return query select false,null::integer,'Invalid promo code.'::text;
  elsif exists(select 1 from public.user_subscriptions where user_id=p_user_id
    and stripe_subscription_id is not null and status in ('active','trialing','past_due','unpaid')) then
    return query select false,null::integer,'Promo codes apply to new subscriptions only.'::text;
  elsif v.valid_from>now() then return query select false,null::integer,'Promo code is not active yet.'::text;
  elsif v.valid_until<now() then return query select false,null::integer,'Promo code has expired.'::text;
  elsif coalesce(v.discount_percent,0) not between 1 and 100 then
    return query select false,null::integer,'Promo code has no valid discount.'::text;
  elsif v.max_redemptions is not null and coalesce(v.current_redemptions,0)
    +(select count(*) from public.promo_redemption_reservations where promo_code_id=v.id and status='pending')>=v.max_redemptions then
    return query select false,null::integer,'Promo code is no longer available.'::text;
  elsif exists(select 1 from public.promo_redemptions where user_id=p_user_id and promo_code_id=v.id) then
    return query select false,null::integer,'You have already used this code.'::text;
  elsif p_plan_id is not null and cardinality(v.applicable_plans)>0 and not(p_plan_id=any(v.applicable_plans)) then
    return query select false,null::integer,'Promo code does not apply to this plan.'::text;
  else return query select true,v.discount_percent,null::text;
  end if;
end;
$$;
revoke all on function public.validate_signup_promo(text,uuid,text) from public,anon;
grant execute on function public.validate_signup_promo(text,uuid,text) to authenticated;
