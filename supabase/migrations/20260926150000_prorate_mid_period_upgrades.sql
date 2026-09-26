-- Prorate the allowance of a mid-period upgrade the way Stripe prorates its
-- price.
--
-- Stripe charges an upgrade for the unused part of the period only, but the
-- allowance used to jump to the new plan's full monthly figure the moment the
-- plan changed. Upgrading Starter → Premium on the last day of a period cost
-- about 1/30 of the difference and bought 7,400 fresh credits; downgrading
-- again the next day made that repeatable every month. Downgrades are now
-- scheduled for the period end in the portal; this closes the upgrade half.
--
-- The window's limit becomes the old plan's allowance plus the new plan's
-- extra allowance for the share of the window that remained at the change.

alter table public.user_subscriptions
  add column if not exists previous_plan_id text,
  add column if not exists plan_changed_at timestamptz;

create or replace function public.apply_stripe_subscription_event(
  p_event_id text,
  p_event_type text,
  p_event_created bigint,
  p_object_id text,
  p_user_id uuid,
  p_plan_id text,
  p_status text,
  p_stripe_customer_id text,
  p_stripe_subscription_id text,
  p_current_period_start timestamptz,
  p_current_period_end timestamptz,
  p_cancel_at_period_end boolean
)
returns boolean
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_inserted integer;
  v_applied integer;
begin
  if coalesce(p_event_id, '') = '' or coalesce(p_event_type, '') = '' then
    raise exception using errcode = '22023', message = 'Stripe event cursor is required';
  end if;

  insert into public.stripe_webhook_events (event_id, event_type, object_id, event_created)
  values (p_event_id, p_event_type, p_object_id, p_event_created)
  on conflict (event_id) do nothing;

  get diagnostics v_inserted = row_count;
  if v_inserted = 0 then
    return false;
  end if;

  insert into public.user_subscriptions (
    user_id, plan_id, status, stripe_customer_id, stripe_subscription_id,
    current_period_start, current_period_end, cancel_at_period_end,
    stripe_event_created, stripe_event_id, updated_at
  ) values (
    p_user_id, p_plan_id, p_status, p_stripe_customer_id, p_stripe_subscription_id,
    p_current_period_start, p_current_period_end, p_cancel_at_period_end,
    p_event_created, p_event_id, to_timestamp(p_event_created)
  )
  on conflict (user_id) do update set
    -- `public.user_subscriptions.*` is the row before this event.
    previous_plan_id = case
      when public.user_subscriptions.plan_id is distinct from excluded.plan_id
        then public.user_subscriptions.plan_id
      else public.user_subscriptions.previous_plan_id end,
    plan_changed_at = case
      when public.user_subscriptions.plan_id is distinct from excluded.plan_id
        then to_timestamp(excluded.stripe_event_created)
      else public.user_subscriptions.plan_changed_at end,
    plan_id = excluded.plan_id,
    status = excluded.status,
    stripe_customer_id = excluded.stripe_customer_id,
    stripe_subscription_id = excluded.stripe_subscription_id,
    current_period_start = excluded.current_period_start,
    current_period_end = excluded.current_period_end,
    cancel_at_period_end = excluded.cancel_at_period_end,
    stripe_event_created = excluded.stripe_event_created,
    stripe_event_id = excluded.stripe_event_id,
    updated_at = excluded.updated_at
  where
    public.user_subscriptions.stripe_event_created is null
    or excluded.stripe_event_created > public.user_subscriptions.stripe_event_created
    or (
      excluded.stripe_event_created = public.user_subscriptions.stripe_event_created
      and excluded.stripe_event_id > coalesce(public.user_subscriptions.stripe_event_id, '')
    );

  get diagnostics v_applied = row_count;
  return v_applied = 1;
end;
$$;

revoke all on function public.apply_stripe_subscription_event(
  text, text, bigint, text, uuid, text, text, text, text, timestamptz, timestamptz, boolean
) from public, anon, authenticated;
grant execute on function public.apply_stripe_subscription_event(
  text, text, bigint, text, uuid, text, text, text, text, timestamptz, timestamptz, boolean
) to service_role;

create or replace function public.billing_entitlement(p_user_id uuid)
returns table (
  plan_id text,
  subscription_status text,
  in_payment_grace boolean,
  grace_ends_at timestamptz,
  period_start timestamptz,
  period_end timestamptz,
  credit_limit integer,
  overdraft_limit double precision
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  c_payment_grace constant interval := interval '7 days';
  v_currency text;
  v_sub record;
  v_has_sub boolean := false;
  v_entitled boolean := false;
  v_grace boolean := false;
  v_grace_ends timestamptz;
  v_plan text := 'free';
  v_anchor timestamptz;
  v_months integer;
  v_start timestamptz;
  v_end timestamptz;
  v_limit integer;
  v_prev_limit integer;
  v_remaining_share double precision;
begin
  select coalesce(upper(p.currency), 'USD') into v_currency
  from public.profiles p where p.id = p_user_id;
  v_currency := coalesce(v_currency, 'USD');

  select us.plan_id, us.status, us.current_period_start, us.current_period_end, us.updated_at,
         us.previous_plan_id, us.plan_changed_at
    into v_sub
  from public.user_subscriptions us
  where us.user_id = p_user_id
  order by us.created_at desc
  limit 1;
  v_has_sub := found;

  if v_has_sub then
    if v_sub.status in ('active', 'trialing') then
      v_entitled := true;
    elsif v_sub.status = 'past_due' then
      v_grace_ends := coalesce(v_sub.current_period_start, v_sub.updated_at) + c_payment_grace;
      v_grace := now() < v_grace_ends;
      v_entitled := v_grace;
    end if;
  end if;
  if v_entitled then v_plan := coalesce(v_sub.plan_id, 'free'); end if;

  v_anchor := case when v_entitled and v_plan <> 'free' then v_sub.current_period_start end;
  if v_anchor is not null and v_anchor <= now() then
    v_months := (extract(year from age(now(), v_anchor)) * 12
      + extract(month from age(now(), v_anchor)))::integer;
    while v_anchor + make_interval(months => v_months + 1) <= now() loop
      v_months := v_months + 1;
    end loop;
    while v_months > 0 and v_anchor + make_interval(months => v_months) > now() loop
      v_months := v_months - 1;
    end loop;
    v_start := v_anchor + make_interval(months => v_months);
    v_end := v_anchor + make_interval(months => v_months + 1);
    if v_sub.current_period_end is not null
       and v_sub.current_period_end > now()
       and v_sub.current_period_end < v_end then
      v_end := v_sub.current_period_end;
    end if;
  else
    v_start := date_trunc('month', now());
    v_end := v_start + interval '1 month';
  end if;

  select case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
    into v_limit
  from public.subscription_plans sp where sp.id = v_plan;
  v_limit := coalesce(v_limit, 200);

  -- Mid-window upgrade between two metered plans: only the remaining share of
  -- the window earns the new plan's extra allowance.
  if v_entitled and v_limit >= 0
     and v_sub.previous_plan_id is not null
     and v_sub.plan_changed_at > v_start and v_sub.plan_changed_at < v_end then
    select case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
      into v_prev_limit
    from public.subscription_plans sp where sp.id = v_sub.previous_plan_id;
    if v_prev_limit is not null and v_prev_limit >= 0 and v_prev_limit < v_limit then
      v_remaining_share := extract(epoch from (v_end - v_sub.plan_changed_at))
        / nullif(extract(epoch from (v_end - v_start)), 0);
      v_limit := (v_prev_limit + (v_limit - v_prev_limit) * least(1, greatest(0, coalesce(v_remaining_share, 1))))::integer;
    end if;
  end if;

  return query select
    v_plan,
    case when v_has_sub then v_sub.status else null end,
    v_grace,
    v_grace_ends,
    v_start,
    v_end,
    v_limit,
    case when v_limit < 0 then 0::double precision
         else least(250, greatest(40, v_limit * 0.10))::double precision end;
end;
$$;

revoke all on function public.billing_entitlement(uuid) from public, anon, authenticated;
grant execute on function public.billing_entitlement(uuid) to service_role;
