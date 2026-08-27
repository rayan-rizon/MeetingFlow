-- Close audit-confirmed billing and query-integrity gaps without rewriting
-- already-applied migrations.

create index if not exists user_subscriptions_stripe_subscription_id_idx
  on public.user_subscriptions (stripe_subscription_id)
  where stripe_subscription_id is not null;

create index if not exists user_sessions_user_created_idx
  on public.user_sessions (user_id, created_at desc);

create or replace function public.settle_reserved_usage(
  p_user_id uuid,
  p_reserved double precision,
  p_measured double precision
)
returns table (settled double precision, delta double precision)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_period timestamptz;
  v_delta double precision;
  v_measured double precision := greatest(0.1, coalesce(p_measured, 0));
  v_plan_limit double precision := 0;
  v_currency text := 'USD';
  v_used_before double precision := 0;
  v_pack_charge double precision := 0;
begin
  v_delta := v_measured - coalesce(p_reserved, 0);
  if abs(v_delta) < 0.005 then
    return query select v_measured, 0::double precision;
    return;
  end if;
  if v_delta < 0 then
    perform public.refund_usage_credits_v2(p_user_id, -v_delta);
    return query select v_measured, v_delta;
    return;
  end if;

  select coalesce(upper(currency), 'USD') into v_currency
    from public.profiles where id = p_user_id;
  select coalesce(us.current_period_start, date_trunc('month', now())),
      case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
    into v_period, v_plan_limit
  from public.user_subscriptions us
  left join public.subscription_plans sp on sp.id = us.plan_id
  where us.user_id = p_user_id and us.status in ('active', 'trialing')
  order by us.created_at desc limit 1;
  v_period := coalesce(v_period, date_trunc('month', now()));

  insert into public.usage_summaries (user_id, period_start, total_minutes, total_requests, total_tokens_in, total_tokens_out, total_credits, updated_at)
  values (p_user_id, v_period, 0, 0, 0, 0, 0, now()) on conflict (user_id, period_start) do nothing;
  insert into public.credit_pack_balances (user_id, available_credits)
  values (p_user_id, 0) on conflict (user_id) do nothing;

  select total_credits into v_used_before from public.usage_summaries
    where user_id = p_user_id and period_start = v_period for update;
  perform 1 from public.credit_pack_balances where user_id = p_user_id for update;

  if v_plan_limit >= 0 then
    v_pack_charge := greatest(0, v_used_before + v_delta - v_plan_limit)
      - greatest(0, v_used_before - v_plan_limit);
  end if;
  if v_pack_charge > 0 then
    update public.credit_pack_balances
      set available_credits = greatest(0, available_credits - v_pack_charge), updated_at = now()
      where user_id = p_user_id;
  end if;
  update public.usage_summaries
    set total_credits = total_credits + v_delta, updated_at = now()
    where user_id = p_user_id and period_start = v_period;
  return query select v_measured, v_delta;
end;
$$;

revoke all on function public.settle_reserved_usage(uuid, double precision, double precision)
  from public, anon, authenticated;
grant execute on function public.settle_reserved_usage(uuid, double precision, double precision)
  to service_role;

-- A retry should supersede the caller's still-pending reservation instead of
-- making a valid promo look unavailable for the remainder of its TTL.
create or replace function public.reserve_promo_redemption(
  p_user_id uuid,
  p_promo_code_id uuid,
  p_plan_id text
)
returns uuid
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_promo public.promo_codes%rowtype;
  v_active_reservations integer;
  v_reservation_id uuid;
begin
  select * into v_promo from public.promo_codes where id = p_promo_code_id for update;
  if not found or coalesce(v_promo.is_active, false) = false then return null; end if;

  update public.promo_redemption_reservations
    set status = 'released', released_at = now()
    where promo_code_id = p_promo_code_id and status = 'pending' and expires_at <= now();
  update public.promo_redemption_reservations
    set status = 'released', released_at = now()
    where user_id = p_user_id and promo_code_id = p_promo_code_id and status = 'pending';

  select count(*)::integer into v_active_reservations
    from public.promo_redemption_reservations
    where promo_code_id = p_promo_code_id and status = 'pending' and expires_at > now();
  if v_promo.max_redemptions is not null and
     coalesce(v_promo.current_redemptions, 0) + v_active_reservations >= v_promo.max_redemptions then
    return null;
  end if;

  insert into public.promo_redemption_reservations (user_id, promo_code_id, plan_id)
    values (p_user_id, p_promo_code_id, p_plan_id)
    returning id into v_reservation_id;
  return v_reservation_id;
end;
$$;

revoke all on function public.reserve_promo_redemption(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.reserve_promo_redemption(uuid, uuid, text)
  to service_role;
