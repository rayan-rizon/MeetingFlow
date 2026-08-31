-- Keep admin financial and allowance metrics in their authoritative currency.
-- USD cents and BDT poisha must never be added together or compared as if
-- they were the same unit.

create or replace function public.admin_revenue_by_currency(p_days integer default 30)
returns table (
  currency text,
  subscribers bigint,
  recurring_mrr_cents bigint,
  pack_cents bigint,
  pack_prev_cents bigint,
  pack_orders bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
  v_from timestamptz := now() - make_interval(days => v_days);
  v_prev timestamptz := now() - make_interval(days => v_days * 2);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with subscription_revenue as (
    select
      upper(coalesce(nullif(pr.currency, ''), 'USD')) as currency,
      count(*)::bigint as subscribers,
      coalesce(sum(
        case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
          then pl.price_bdt_cents else pl.price_usd_cents end
      ), 0)::bigint as recurring_mrr_cents
    from public.user_subscriptions s
    join public.subscription_plans pl on pl.id = s.plan_id
    left join public.profiles pr on pr.id = s.user_id
    where s.status in ('active', 'trialing')
      and case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
        then pl.price_bdt_cents else pl.price_usd_cents end > 0
    group by 1
  ), pack_revenue as (
    select
      upper(coalesce(nullif(p.currency, ''), 'USD')) as currency,
      coalesce(sum(p.amount_cents) filter (where p.created_at >= v_from), 0)::bigint as pack_cents,
      coalesce(sum(p.amount_cents) filter (
        where p.created_at >= v_prev and p.created_at < v_from
      ), 0)::bigint as pack_prev_cents,
      count(*) filter (where p.created_at >= v_from)::bigint as pack_orders
    from public.credit_pack_purchases p
    where p.created_at >= v_prev
    group by 1
  ), currencies as (
    select sr.currency from subscription_revenue sr
    union
    select pr.currency from pack_revenue pr
  )
  select
    c.currency,
    coalesce(sr.subscribers, 0),
    coalesce(sr.recurring_mrr_cents, 0),
    coalesce(pr.pack_cents, 0),
    coalesce(pr.pack_prev_cents, 0),
    coalesce(pr.pack_orders, 0)
  from currencies c
  left join subscription_revenue sr on sr.currency = c.currency
  left join pack_revenue pr on pr.currency = c.currency
  order by c.currency;
end;
$$;

create or replace function public.admin_effective_user_limits(p_users uuid[])
returns table (
  user_id uuid,
  currency text,
  plan_cents integer,
  credit_limit integer
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if coalesce(cardinality(p_users), 0) > 200 then
    raise exception 'too_many_users' using errcode = '22023';
  end if;

  return query
  select
    u.id,
    upper(coalesce(nullif(pr.currency, ''), 'USD')),
    case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
      then coalesce(pl.price_bdt_cents, 0) else coalesce(pl.price_usd_cents, 0) end,
    case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
      then coalesce(pl.credit_limit_bdt, pl.credit_limit, 0)
      else coalesce(pl.credit_limit, 0) end
  from auth.users u
  left join public.profiles pr on pr.id = u.id
  left join public.user_subscriptions s on s.user_id = u.id
  left join public.subscription_plans pl on pl.id = s.plan_id
  where u.id = any(coalesce(p_users, array[]::uuid[]));
end;
$$;

create or replace function public.admin_near_credit_limit_count()
returns bigint
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_count bigint;
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select count(*) into v_count
  from public.user_subscriptions s
  join public.subscription_plans pl on pl.id = s.plan_id
  left join public.profiles pr on pr.id = s.user_id
  join public.usage_summaries u
    on u.user_id = s.user_id
   and u.period_start = date_trunc('month', now())::date
  where s.status in ('active', 'trialing')
    and case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
      then coalesce(pl.credit_limit_bdt, pl.credit_limit)
      else pl.credit_limit end > 0
    and u.total_credits >= 0.8 * case
      when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
        then coalesce(pl.credit_limit_bdt, pl.credit_limit)
      else pl.credit_limit end;

  return v_count;
end;
$$;

create or replace function public.admin_geo_breakdown()
returns table (
  country_code text,
  currency text,
  users bigint,
  paying bigint,
  mrr_cents bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    coalesce(nullif(pr.country_code, ''), 'Unknown'),
    upper(coalesce(nullif(pr.currency, ''), 'USD')),
    count(*)::bigint,
    count(*) filter (
      where s.status in ('active', 'trialing')
        and case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
          then pl.price_bdt_cents else pl.price_usd_cents end > 0
    )::bigint,
    coalesce(sum(
      case when s.status in ('active', 'trialing') then
        case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
          then pl.price_bdt_cents else pl.price_usd_cents end
      else 0 end
    ), 0)::bigint
  from public.profiles pr
  left join public.user_subscriptions s on s.user_id = pr.id
  left join public.subscription_plans pl on pl.id = s.plan_id
  group by 1, 2
  order by 3 desc;
end;
$$;

revoke all on function public.admin_revenue_by_currency(integer) from public, anon;
revoke all on function public.admin_effective_user_limits(uuid[]) from public, anon;
revoke all on function public.admin_near_credit_limit_count() from public, anon;
revoke all on function public.admin_geo_breakdown() from public, anon;
grant execute on function public.admin_revenue_by_currency(integer) to authenticated, service_role;
grant execute on function public.admin_effective_user_limits(uuid[]) to authenticated, service_role;
grant execute on function public.admin_near_credit_limit_count() to authenticated, service_role;
grant execute on function public.admin_geo_breakdown() to authenticated, service_role;
