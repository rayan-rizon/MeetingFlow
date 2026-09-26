-- One definition of "which plan, which window, how much", plus the
-- out-of-credits policy.
--
-- Before this migration every spend function re-derived the plan and the
-- allowance window on its own, and they disagreed in ways that cost money:
--
-- 1. `reserve_usage_credits_v2` charged credit packs for the *cumulative*
--    overage on every request (`current + cost - limit`) instead of the
--    marginal overage. Once the monthly allowance ran out, each request drained
--    the pack by everything spent past the limit so far — quadratically.
--    `settle_reserved_usage` and `refund_usage_credits_v2` were already
--    marginal, so reserve and refund did not even cancel out.
-- 2. The allowance window was `current_period_start`. For an annual plan that
--    is the start of the *year*, so an annual subscriber got one month of
--    credits for twelve months. Allowances are monthly on every plan; annual is
--    a billing interval, not a bigger bucket.
-- 3. `past_due` fell straight to Free. Stripe retries a failed renewal for days;
--    locking a paying customer out on the first decline (usually an expired
--    card) is the opposite of the industry-standard dunning grace period.
-- 4. Running out mid-meeting cut transcription off at the next 2-minute lease
--    renewal — the worst possible moment for an interview assistant. A live
--    meeting may now finish on a small, bounded overdraft that the next credit
--    pack repays first. A *new* meeting still cannot start without credits.

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Entitlement
-- ─────────────────────────────────────────────────────────────────────────────

alter table public.usage_summaries
  add column if not exists overdraft_credits double precision not null default 0;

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
  -- How long a failed renewal keeps the paid plan while Stripe retries.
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
begin
  select coalesce(upper(p.currency), 'USD') into v_currency
  from public.profiles p where p.id = p_user_id;
  v_currency := coalesce(v_currency, 'USD');

  select us.plan_id, us.status, us.current_period_start, us.current_period_end, us.updated_at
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
      -- Stripe advances the period when it attempts the renewal, so the new
      -- period start is when the payment first failed. Rows written before
      -- period dates were captured fall back to the last status change.
      v_grace_ends := coalesce(v_sub.current_period_start, v_sub.updated_at) + c_payment_grace;
      v_grace := now() < v_grace_ends;
      v_entitled := v_grace;
    end if;
  end if;
  if v_entitled then v_plan := coalesce(v_sub.plan_id, 'free'); end if;

  -- Monthly allowance windows anchored on the billing date. A monthly plan
  -- yields exactly its Stripe period; an annual plan yields twelve monthly
  -- windows inside its year. Free (and anything without a billing anchor)
  -- keeps the calendar month, which is where its existing usage rows live.
  v_anchor := case when v_entitled and v_plan <> 'free' then v_sub.current_period_start end;
  if v_anchor is not null and v_anchor <= now() then
    v_months := (extract(year from age(now(), v_anchor)) * 12
      + extract(month from age(now(), v_anchor)))::integer;
    -- `age` and interval addition disagree at month ends (Jan 31 + 1 month is
    -- Feb 28). Nudge until the window really contains now.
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

  return query select
    v_plan,
    case when v_has_sub then v_sub.status else null end,
    v_grace,
    v_grace_ends,
    v_start,
    v_end,
    v_limit,
    -- Enough to finish a meeting (~15 credits per two-lane minute), never
    -- enough to be a free tier: 10% of the allowance, 40–250 credits.
    case when v_limit < 0 then 0::double precision
         else least(250, greatest(40, v_limit * 0.10))::double precision end;
end;
$$;

revoke all on function public.billing_entitlement(uuid) from public, anon, authenticated;
grant execute on function public.billing_entitlement(uuid) to service_role;

-- A live meeting is one with an unexpired transcription lease on either lane.
create or replace function public.has_live_meeting(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.deepgram_stream_usage_leases l
    where l.user_id = p_user_id and l.status = 'active' and l.expires_at > now()
  );
$$;

revoke all on function public.has_live_meeting(uuid) from public, anon, authenticated;
grant execute on function public.has_live_meeting(uuid) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Reservation — marginal pack charge, optional meeting overdraft
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.reserve_usage_credits_v3(
  p_user_id uuid, p_credits_cost double precision, p_allow_overdraft boolean
) returns table (allowed boolean, credits_used double precision, credit_limit integer, plan_id text)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_ent record;
  v_current double precision := 0;
  v_overdraft double precision := 0;
  v_pack_available double precision := 0;
  v_over_before double precision;
  v_over_needed double precision;
  v_from_pack double precision;
  v_from_overdraft double precision;
begin
  if p_credits_cost is null or p_credits_cost <= 0 then
    raise exception 'p_credits_cost must be positive';
  end if;
  if not public.account_is_verified(p_user_id) then
    raise exception 'account email is not verified' using errcode = 'P0002';
  end if;

  select * into v_ent from public.billing_entitlement(p_user_id);

  insert into public.usage_summaries (user_id, period_start, total_minutes, total_requests, total_tokens_in, total_tokens_out, total_credits, updated_at)
  values (p_user_id, v_ent.period_start, 0, 0, 0, 0, 0, now()) on conflict (user_id, period_start) do nothing;
  insert into public.credit_pack_balances (user_id, available_credits) values (p_user_id, 0) on conflict do nothing;
  select us.total_credits, us.overdraft_credits into v_current, v_overdraft from public.usage_summaries us
    where us.user_id = p_user_id and us.period_start = v_ent.period_start for update;
  select b.available_credits into v_pack_available from public.credit_pack_balances b
    where b.user_id = p_user_id for update;

  if v_ent.credit_limit >= 0 then
    -- Only the part of *this* request that lands past the allowance is paid
    -- from elsewhere; what was already past it was paid for already.
    v_over_before := greatest(0, v_current - v_ent.credit_limit);
    v_over_needed := greatest(0, v_current + p_credits_cost - v_ent.credit_limit) - v_over_before;
    v_from_pack := least(v_over_needed, v_pack_available);
    v_from_overdraft := v_over_needed - v_from_pack;

    if v_from_overdraft > 0 and not (
      coalesce(p_allow_overdraft, false)
      and v_overdraft + v_from_overdraft <= v_ent.overdraft_limit
    ) then
      return query select false, v_current, v_ent.credit_limit, v_ent.plan_id; return;
    end if;

    if v_from_pack > 0 then
      update public.credit_pack_balances set available_credits = available_credits - v_from_pack, updated_at = now()
      where user_id = p_user_id;
    end if;
    if v_from_overdraft > 0 then
      update public.usage_summaries set overdraft_credits = overdraft_credits + v_from_overdraft
      where user_id = p_user_id and period_start = v_ent.period_start;
    end if;
  end if;

  update public.usage_summaries us set total_credits = us.total_credits + p_credits_cost, updated_at = now()
    where us.user_id = p_user_id and us.period_start = v_ent.period_start returning us.total_credits into v_current;
  return query select true, v_current, v_ent.credit_limit, v_ent.plan_id;
end;
$$;

revoke all on function public.reserve_usage_credits_v3(uuid, double precision, boolean) from public, anon, authenticated;
grant execute on function public.reserve_usage_credits_v3(uuid, double precision, boolean) to service_role;

-- The proxy's entry point. Answers during a live meeting may use the meeting
-- overdraft, so the transcript and the answers run out together, not apart.
create or replace function public.reserve_usage_credits_v2(
  p_user_id uuid, p_credits_cost double precision
) returns table (allowed boolean, credits_used double precision, credit_limit integer, plan_id text)
language sql security definer set search_path = public, pg_temp as $$
  select * from public.reserve_usage_credits_v3(
    p_user_id, p_credits_cost, public.has_live_meeting(p_user_id)
  );
$$;

revoke all on function public.reserve_usage_credits_v2(uuid, double precision) from public, anon, authenticated;
grant execute on function public.reserve_usage_credits_v2(uuid, double precision) to service_role;

-- Refund in reverse order of funding: overdraft first, then pack, then allowance.
create or replace function public.refund_usage_credits_v2(p_user_id uuid, p_credits_cost double precision)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_ent record;
  v_current double precision;
  v_overdraft double precision;
  v_over_refund double precision := 0;
  v_overdraft_refund double precision := 0;
  v_pack_refund double precision := 0;
begin
  if p_credits_cost is null or p_credits_cost <= 0 then return; end if;
  select * into v_ent from public.billing_entitlement(p_user_id);
  select us.total_credits, us.overdraft_credits into v_current, v_overdraft from public.usage_summaries us
    where us.user_id = p_user_id and us.period_start = v_ent.period_start for update;
  if not found then return; end if;

  if v_ent.credit_limit >= 0 then
    v_over_refund := least(p_credits_cost, greatest(0, v_current - v_ent.credit_limit));
    v_overdraft_refund := least(v_over_refund, v_overdraft);
    v_pack_refund := v_over_refund - v_overdraft_refund;
  end if;

  update public.usage_summaries us set
    total_credits = greatest(0, us.total_credits - p_credits_cost),
    overdraft_credits = greatest(0, us.overdraft_credits - v_overdraft_refund),
    updated_at = now()
  where us.user_id = p_user_id and us.period_start = v_ent.period_start;

  if v_pack_refund > 0 then
    insert into public.credit_pack_balances(user_id, available_credits) values (p_user_id, v_pack_refund)
    on conflict (user_id) do update set available_credits = public.credit_pack_balances.available_credits + excluded.available_credits, updated_at = now();
  end if;
end;
$$;

revoke all on function public.refund_usage_credits_v2(uuid, double precision) from public, anon, authenticated;
grant execute on function public.refund_usage_credits_v2(uuid, double precision) to service_role;

-- Measured cost above the reservation. The request already happened, so it is
-- never refused: past the allowance it comes from the pack, and whatever the
-- pack cannot cover is recorded as overdraft instead of silently forgiven.
create or replace function public.settle_reserved_usage(
  p_user_id uuid, p_reserved double precision, p_measured double precision
) returns table (settled double precision, delta double precision)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_ent record;
  v_delta double precision;
  v_measured double precision := greatest(0.1, coalesce(p_measured, 0));
  v_used_before double precision := 0;
  v_pack double precision := 0;
  v_over_needed double precision := 0;
  v_from_pack double precision := 0;
begin
  v_delta := v_measured - coalesce(p_reserved, 0);
  if abs(v_delta) < 0.005 then
    return query select v_measured, 0::double precision; return;
  end if;
  if v_delta < 0 then
    perform public.refund_usage_credits_v2(p_user_id, -v_delta);
    return query select v_measured, v_delta; return;
  end if;

  select * into v_ent from public.billing_entitlement(p_user_id);
  insert into public.usage_summaries (user_id, period_start, total_minutes, total_requests, total_tokens_in, total_tokens_out, total_credits, updated_at)
  values (p_user_id, v_ent.period_start, 0, 0, 0, 0, 0, now()) on conflict (user_id, period_start) do nothing;
  insert into public.credit_pack_balances (user_id, available_credits) values (p_user_id, 0) on conflict (user_id) do nothing;

  select us.total_credits into v_used_before from public.usage_summaries us
    where us.user_id = p_user_id and us.period_start = v_ent.period_start for update;
  select b.available_credits into v_pack from public.credit_pack_balances b where b.user_id = p_user_id for update;

  if v_ent.credit_limit >= 0 then
    v_over_needed := greatest(0, v_used_before + v_delta - v_ent.credit_limit)
      - greatest(0, v_used_before - v_ent.credit_limit);
    v_from_pack := least(v_over_needed, v_pack);
  end if;
  if v_from_pack > 0 then
    update public.credit_pack_balances set available_credits = available_credits - v_from_pack, updated_at = now()
    where user_id = p_user_id;
  end if;
  update public.usage_summaries us set
    total_credits = us.total_credits + v_delta,
    overdraft_credits = us.overdraft_credits + (v_over_needed - v_from_pack),
    updated_at = now()
  where us.user_id = p_user_id and us.period_start = v_ent.period_start;
  return query select v_measured, v_delta;
end;
$$;

revoke all on function public.settle_reserved_usage(uuid, double precision, double precision) from public, anon, authenticated;
grant execute on function public.settle_reserved_usage(uuid, double precision, double precision) to service_role;

-- Logs a reservation that was already charged. A new summary row here means
-- the window rolled over between reserve and record; the credits belong to the
-- window that reserved them, so the new row starts at zero.
create or replace function public.record_reserved_usage_v2(
  p_user_id uuid, p_request_type text, p_model text, p_tokens_in bigint, p_tokens_out bigint,
  p_duration_seconds double precision, p_credits_cost double precision, p_idempotency_key uuid
) returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_period_start timestamptz;
  v_minutes double precision := greatest(coalesce(p_duration_seconds, 0), 0) / 60.0;
begin
  if p_idempotency_key is null then raise exception 'idempotency key is required'; end if;
  select e.period_start into v_period_start from public.billing_entitlement(p_user_id) e;

  insert into public.usage_logs (user_id, request_type, ai_model, tokens_in, tokens_out, duration_seconds, credit_cost, idempotency_key)
  values (p_user_id, p_request_type, p_model, coalesce(p_tokens_in, 0), coalesce(p_tokens_out, 0),
    greatest(coalesce(p_duration_seconds, 0), 0), p_credits_cost, p_idempotency_key)
  on conflict (idempotency_key) where idempotency_key is not null do nothing;
  if not found then return; end if;

  insert into public.usage_summaries (user_id, period_start, total_minutes, total_requests, total_tokens_in, total_tokens_out, total_credits, updated_at)
  values (p_user_id, v_period_start, v_minutes, 1, coalesce(p_tokens_in, 0), coalesce(p_tokens_out, 0), 0, now())
  on conflict (user_id, period_start) do update set
    total_minutes = public.usage_summaries.total_minutes + excluded.total_minutes,
    total_requests = public.usage_summaries.total_requests + 1,
    total_tokens_in = public.usage_summaries.total_tokens_in + excluded.total_tokens_in,
    total_tokens_out = public.usage_summaries.total_tokens_out + excluded.total_tokens_out,
    updated_at = now();
end;
$$;

revoke all on function public.record_reserved_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision, uuid) from public, anon, authenticated;
grant execute on function public.record_reserved_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision, uuid) to service_role;

create or replace function public.check_usage_limit_v2(p_user_id uuid)
returns table (
  allowed boolean, plan_id text, max_rpm integer, allowed_models jsonb,
  credits_used double precision, credit_limit integer,
  vision_tier text, is_verified boolean
)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_ent record;
  v_used double precision := 0;
  v_overdraft double precision := 0;
  v_pack double precision := 0;
  v_rpm integer; v_models text[]; v_vision text;
begin
  select * into v_ent from public.billing_entitlement(p_user_id);
  select sp.max_rpm, sp.allowed_models, coalesce(sp.vision_tier, 'none')
    into v_rpm, v_models, v_vision from public.subscription_plans sp where sp.id = v_ent.plan_id;
  select coalesce(sum(us.total_credits), 0), coalesce(sum(us.overdraft_credits), 0) into v_used, v_overdraft
    from public.usage_summaries us
    where us.user_id = p_user_id and us.period_start >= v_ent.period_start and us.period_start < v_ent.period_end;
  select coalesce(b.available_credits, 0) into v_pack from public.credit_pack_balances b where b.user_id = p_user_id;
  return query select
    (v_ent.credit_limit < 0 or v_used < v_ent.credit_limit or coalesce(v_pack, 0) > 0
      or (v_overdraft < v_ent.overdraft_limit and public.has_live_meeting(p_user_id))),
    v_ent.plan_id, coalesce(v_rpm, 8),
    array_to_json(v_models)::jsonb, v_used, v_ent.credit_limit,
    coalesce(v_vision, 'none'), public.account_is_verified(p_user_id);
end;
$$;

revoke all on function public.check_usage_limit_v2(uuid) from public, anon, authenticated;
grant execute on function public.check_usage_limit_v2(uuid) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Transcription leases — renewals of a running meeting may overdraw
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.start_deepgram_stream_usage_lease(
  p_user_id uuid, p_model text, p_lane_count integer, p_lane text
) returns table (allowed boolean, lease_id uuid, reserved_credits double precision, expires_at timestamptz, credits_used double precision, credit_limit integer)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_existing public.deepgram_stream_usage_leases%rowtype;
  v_model text;
  v_lane_count integer;
  v_lane text;
  v_reserved_seconds constant integer := 120;
  v_credits_per_stream_minute double precision;
  v_reserved_credits double precision;
  v_reservation record;
  v_lease_id uuid;
  v_expires_at timestamptz := now() + interval '130 seconds';
  v_meeting_in_progress boolean;
begin
  if p_user_id is null then raise exception 'user is required'; end if;

  v_model := case
    when p_model = 'nova-3' then 'nova-3'
    when p_model = 'flux-general-multi' then 'flux-general-multi'
    else 'flux-general-en'
  end;
  v_lane_count := greatest(1, least(coalesce(p_lane_count, 1), 2));
  v_lane := case when p_lane = 'system-audio' then 'system-audio' else 'microphone' end;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_lane, 0));

  -- Decided before the existing lease is finalized below, which would hide it.
  -- A lease that lapsed moments ago is still the same meeting reconnecting.
  v_meeting_in_progress := exists (
    select 1 from public.deepgram_stream_usage_leases l
    where l.user_id = p_user_id and l.status = 'active'
      and l.expires_at > now() - interval '30 seconds'
  );

  select * into v_existing
  from public.deepgram_stream_usage_leases l
  where l.user_id = p_user_id and l.lane = v_lane and l.status = 'active'
  for update;

  if found and v_existing.expires_at > now()
     and v_existing.started_at > now() - interval '85 seconds' then
    raise exception using errcode = 'P0001', message = 'A Deepgram stream is already active for this account';
  elsif found and v_existing.expires_at > now() then
    perform public.finalize_deepgram_stream_usage_lease(p_user_id, v_existing.id);
  elsif found then
    update public.deepgram_stream_usage_leases
    set status = 'expired', billed_seconds = v_existing.reserved_seconds,
        billed_credits = v_existing.reserved_credits, finalized_at = now()
    where id = v_existing.id;
    perform public.record_reserved_usage_v2(
      p_user_id,
      case when v_existing.model = 'nova-3' then 'deepgram_nova' else 'deepgram_flux' end,
      v_existing.model, 0, 0, v_existing.reserved_seconds, v_existing.reserved_credits, v_existing.id
    );
  end if;

  v_credits_per_stream_minute := case
    when v_model = 'nova-3' then 5.76
    when v_model = 'flux-general-multi' then 9.36
    else 7.8
  end;
  v_reserved_credits := round((v_credits_per_stream_minute * v_lane_count * v_reserved_seconds / 60.0)::numeric, 1)::double precision;

  select * into v_reservation
  from public.reserve_usage_credits_v3(p_user_id, v_reserved_credits, v_meeting_in_progress);

  if not coalesce(v_reservation.allowed, false) then
    return query select false, null::uuid, v_reserved_credits, null::timestamptz,
      coalesce(v_reservation.credits_used, 0)::double precision,
      coalesce(v_reservation.credit_limit, 0)::integer;
    return;
  end if;

  insert into public.deepgram_stream_usage_leases (user_id, lane, model, lane_count, reserved_seconds, reserved_credits, expires_at)
  values (p_user_id, v_lane, v_model, v_lane_count, v_reserved_seconds, v_reserved_credits, v_expires_at)
  returning id into v_lease_id;

  return query select true, v_lease_id, v_reserved_credits, v_expires_at,
    v_reservation.credits_used::double precision, v_reservation.credit_limit::integer;
end;
$$;

revoke all on function public.start_deepgram_stream_usage_lease(uuid, text, integer, text) from public, anon, authenticated;
grant execute on function public.start_deepgram_stream_usage_lease(uuid, text, integer, text) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. Credit packs repay the meeting overdraft first
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.fulfill_credit_pack_purchase(
  p_user_id uuid, p_pack_id text, p_checkout_session_id text,
  p_payment_intent_id text, p_currency text, p_amount_cents integer
) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_pack public.credit_packs%rowtype;
  v_credits integer;
  v_period timestamptz;
  v_repay double precision := 0;
begin
  select * into strict v_pack from public.credit_packs where id = p_pack_id and is_active;
  v_credits := case when upper(p_currency) = 'BDT' then v_pack.credits_bdt else v_pack.credits end;
  insert into public.credit_pack_purchases (
    user_id, pack_id, stripe_checkout_session_id, stripe_payment_intent_id,
    currency, amount_cents, credits_granted
  ) values (
    p_user_id, v_pack.id, p_checkout_session_id, nullif(p_payment_intent_id, ''),
    upper(p_currency), p_amount_cents, v_credits
  ) on conflict (stripe_checkout_session_id) do nothing;
  if not found then return false; end if;

  select e.period_start into v_period from public.billing_entitlement(p_user_id) e;
  select least(v_credits, us.overdraft_credits) into v_repay from public.usage_summaries us
    where us.user_id = p_user_id and us.period_start = v_period for update;
  v_repay := greatest(0, coalesce(v_repay, 0));
  if v_repay > 0 then
    update public.usage_summaries us
      set overdraft_credits = us.overdraft_credits - v_repay, updated_at = now()
    where us.user_id = p_user_id and us.period_start = v_period;
  end if;

  insert into public.credit_pack_balances (user_id, available_credits)
  values (p_user_id, v_credits - v_repay)
  on conflict (user_id) do update set
    available_credits = public.credit_pack_balances.available_credits + excluded.available_credits,
    updated_at = now();
  return true;
end;
$$;

revoke all on function public.fulfill_credit_pack_purchase(uuid, text, text, text, text, integer) from public, anon, authenticated;
grant execute on function public.fulfill_credit_pack_purchase(uuid, text, text, text, text, integer) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. Plan reads elsewhere honour the payment grace period
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.consume_request_budget(
  p_user_id uuid, p_priority text default 'interactive', p_cost double precision default 1.0
) returns table (allowed boolean, scope text, burst_remaining double precision, hourly_remaining double precision, retry_after_seconds integer, shed_background boolean)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_plan text := 'free';
  v_burst_cap double precision;
  v_burst_refill double precision;
  v_hourly_cap double precision;
  v_row public.request_budgets%rowtype;
  v_now timestamptz := now();
  v_burst double precision;
  v_hourly double precision;
  v_background_floor double precision;
  v_hourly_background_floor double precision;
  v_is_background boolean := (p_priority = 'background');
  v_cost double precision := greatest(0.1, coalesce(p_cost, 1.0));
begin
  select e.plan_id into v_plan from public.billing_entitlement(p_user_id) e;
  v_plan := coalesce(v_plan, 'free');

  select
    coalesce(sp.burst_capacity, greatest(sp.max_rpm, 8)),
    coalesce(sp.burst_refill_per_min, greatest(sp.max_rpm, 8)) / 60.0,
    coalesce(sp.hourly_capacity, greatest(sp.max_rpm, 8) * 10)
  into v_burst_cap, v_burst_refill, v_hourly_cap
  from public.subscription_plans sp
  where sp.id = v_plan;

  v_burst_cap    := coalesce(v_burst_cap, 12);
  v_burst_refill := coalesce(v_burst_refill, 10.0 / 60.0);
  v_hourly_cap   := coalesce(v_hourly_cap, 120);
  v_background_floor := v_burst_cap * 0.4;
  v_hourly_background_floor := v_hourly_cap * 0.25;

  insert into public.request_budgets (user_id, burst_tokens, hourly_tokens)
  values (p_user_id, v_burst_cap, v_hourly_cap)
  on conflict (user_id) do nothing;

  select * into v_row from public.request_budgets
  where user_id = p_user_id for update;

  v_burst := least(
    v_burst_cap,
    coalesce(v_row.burst_tokens, v_burst_cap)
      + extract(epoch from (v_now - coalesce(v_row.burst_updated_at, v_now))) * v_burst_refill
  );
  v_hourly := least(
    v_hourly_cap,
    coalesce(v_row.hourly_tokens, v_hourly_cap)
      + extract(epoch from (v_now - coalesce(v_row.hourly_updated_at, v_now))) * (v_hourly_cap / 3600.0)
  );

  if v_hourly < v_cost then
    update public.request_budgets set
      burst_tokens = v_burst, burst_updated_at = v_now,
      hourly_tokens = v_hourly, hourly_updated_at = v_now,
      hourly_rejections = hourly_rejections + 1, last_rejected_at = v_now
    where user_id = p_user_id;
    return query select false, 'hourly', v_burst, v_hourly,
      ceil((v_cost - v_hourly) / (v_hourly_cap / 3600.0))::integer, true;
    return;
  end if;

  if v_is_background and (v_hourly - v_cost) < v_hourly_background_floor then
    update public.request_budgets set
      burst_tokens = v_burst, burst_updated_at = v_now,
      hourly_tokens = v_hourly, hourly_updated_at = v_now
    where user_id = p_user_id;
    return query select false, 'background_shed', v_burst, v_hourly,
      ceil((v_hourly_background_floor + v_cost - v_hourly) / (v_hourly_cap / 3600.0))::integer, true;
    return;
  end if;

  if v_is_background and (v_burst - v_cost) < v_background_floor then
    update public.request_budgets set
      burst_tokens = v_burst, burst_updated_at = v_now,
      hourly_tokens = v_hourly, hourly_updated_at = v_now
    where user_id = p_user_id;
    return query select false, 'background_shed', v_burst, v_hourly,
      ceil((v_background_floor + v_cost - v_burst) / v_burst_refill)::integer, true;
    return;
  end if;

  if v_burst < v_cost then
    update public.request_budgets set
      burst_tokens = v_burst, burst_updated_at = v_now,
      hourly_tokens = v_hourly, hourly_updated_at = v_now,
      burst_rejections = burst_rejections + 1, last_rejected_at = v_now
    where user_id = p_user_id;
    return query select false, 'burst', v_burst, v_hourly,
      greatest(1, ceil((v_cost - v_burst) / v_burst_refill)::integer), true;
    return;
  end if;

  update public.request_budgets set
    burst_tokens = v_burst - v_cost, burst_updated_at = v_now,
    hourly_tokens = v_hourly - v_cost, hourly_updated_at = v_now
  where user_id = p_user_id;

  return query select true, 'ok', v_burst - v_cost, v_hourly - v_cost, 0,
    ((v_burst - v_cost) < v_background_floor)
      or ((v_hourly - v_cost) < v_hourly_background_floor);
end;
$$;

revoke all on function public.consume_request_budget(uuid, text, double precision) from public, anon, authenticated;
grant execute on function public.consume_request_budget(uuid, text, double precision) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 6. What every client shows — one call, the server's own numbers
--
-- The web dashboard read "the newest usage row" (last month's, after a reset)
-- and the plan off the subscription row (Pro limits for a lapsed Pro account),
-- so it could show credits the server would refuse. Clients now ask the
-- server what it will enforce.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.get_my_credit_status()
returns table (
  plan_id text,
  subscription_status text,
  in_payment_grace boolean,
  grace_ends_at timestamptz,
  period_start timestamptz,
  resets_at timestamptz,
  credit_limit integer,
  credits_used double precision,
  allowance_remaining double precision,
  pack_credits double precision,
  overdraft_credits double precision,
  overdraft_limit double precision,
  total_available double precision,
  is_exhausted boolean
)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_user uuid := auth.uid();
  v_ent record;
  v_used double precision := 0;
  v_overdraft double precision := 0;
  v_pack double precision := 0;
  v_remaining double precision;
begin
  if v_user is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_ent from public.billing_entitlement(v_user);
  select coalesce(sum(us.total_credits), 0), coalesce(sum(us.overdraft_credits), 0) into v_used, v_overdraft
    from public.usage_summaries us
    where us.user_id = v_user and us.period_start >= v_ent.period_start and us.period_start < v_ent.period_end;
  select coalesce(b.available_credits, 0) into v_pack from public.credit_pack_balances b where b.user_id = v_user;
  v_pack := coalesce(v_pack, 0);
  v_remaining := case when v_ent.credit_limit < 0 then null
                      else greatest(0, v_ent.credit_limit - v_used) end;
  return query select
    v_ent.plan_id, v_ent.subscription_status, v_ent.in_payment_grace, v_ent.grace_ends_at,
    v_ent.period_start, v_ent.period_end, v_ent.credit_limit, v_used, v_remaining,
    v_pack, v_overdraft, v_ent.overdraft_limit,
    case when v_ent.credit_limit < 0 then null else v_remaining + v_pack end,
    v_ent.credit_limit >= 0 and v_remaining + v_pack <= 0;
end;
$$;

revoke all on function public.get_my_credit_status() from public, anon;
grant execute on function public.get_my_credit_status() to authenticated, service_role;
