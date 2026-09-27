-- Subscription lifecycle hardening, from a Stripe test-clock walk through
-- renewal, decline, dunning, upgrade and cancellation.
--
-- 1. Dunning grace no longer hands over a whole unpaid month. A failed renewal
--    rolls the period forward in Stripe before any money arrives, and the
--    7-day grace used to open that new window's full allowance — so a card
--    left to decline bought a free month of credits. During grace the window
--    is capped at the grace share of the allowance (7 days of a 30-day window
--    ≈ 23%); paying restores the rest immediately.
-- 2. A paid row whose period ended days ago with no renewal stops entitling.
--    Cancellation reaches us only as a webhook; if that delivery is ever lost,
--    the account used to keep the paid plan forever. Stripe renews within
--    about an hour of the period end, so three days of silence means the
--    subscription is gone. Admin grants carry no period and are unaffected.
-- 3. The saved-profile limit follows the same entitlement as credits, instead
--    of re-deriving the plan from the raw status.
-- 4. Refunded or disputed credit packs take their credits back.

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
  c_renewal_silence constant interval := interval '3 days';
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
  v_grace_share double precision;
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
      v_entitled := v_sub.current_period_end is null
        or now() < v_sub.current_period_end + c_renewal_silence;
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

  -- Unpaid renewal: the grace days, not the whole unpaid window.
  if v_grace and v_limit >= 0 then
    v_grace_share := extract(epoch from c_payment_grace)
      / nullif(extract(epoch from (v_end - v_start)), 0);
    v_limit := ceil(v_limit * least(1, greatest(0, coalesce(v_grace_share, 1))))::integer;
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

create or replace function public.enforce_saved_profile_limit()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_plan_id text;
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

  select e.plan_id into v_plan_id from public.billing_entitlement(new.user_id) e;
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

alter table public.credit_pack_purchases
  add column if not exists credits_revoked integer not null default 0,
  add column if not exists revoked_at timestamptz;

create index if not exists credit_pack_purchases_payment_intent_idx
  on public.credit_pack_purchases (stripe_payment_intent_id)
  where stripe_payment_intent_id is not null;

-- Takes back the credits of a refunded or disputed pack, in proportion to the
-- share of the payment returned. Cumulative and idempotent: a second refund
-- event for the same charge revokes only what the new total adds. Credits
-- already spent are gone; the balance never goes below zero.
create or replace function public.revoke_credit_pack_purchase(
  p_payment_intent_id text,
  p_refunded_share double precision
)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_purchase public.credit_pack_purchases%rowtype;
  v_target integer;
  v_delta integer;
begin
  if coalesce(p_payment_intent_id, '') = '' then return 0; end if;

  select * into v_purchase from public.credit_pack_purchases
  where stripe_payment_intent_id = p_payment_intent_id
  for update;
  if not found then return 0; end if;

  v_target := ceil(v_purchase.credits_granted * least(1, greatest(0, coalesce(p_refunded_share, 0))))::integer;
  v_delta := v_target - v_purchase.credits_revoked;
  if v_delta <= 0 then return 0; end if;

  update public.credit_pack_purchases
    set credits_revoked = v_target, revoked_at = now()
  where id = v_purchase.id;

  update public.credit_pack_balances
    set available_credits = greatest(0, available_credits - v_delta), updated_at = now()
  where user_id = v_purchase.user_id;

  return v_delta;
end;
$$;

revoke all on function public.revoke_credit_pack_purchase(text, double precision) from public, anon, authenticated;
grant execute on function public.revoke_credit_pack_purchase(text, double precision) to service_role;
