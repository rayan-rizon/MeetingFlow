-- Verified-account gating, durable per-user request budgets, plan/pack re-cut,
-- and vision tiering.
--
-- Four things land together because they are one policy change: who may spend,
-- how fast they may spend it, what a plan buys, and which multimodal path each
-- plan reaches. Splitting them would leave the proxy reading half-old columns.

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Verified accounts
--
-- Nothing in the spend path checked `email_confirmed_at`, so a throwaway signup
-- was worth 200 credits of Deepgram time with no friction at all. The check has
-- to live in the database rather than the Edge Function: `auth.users` is not
-- readable from the anon/authenticated roles, and the proxy already trusts the
-- service role for every other spend decision.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.account_is_verified(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path = public, auth, pg_temp
as $$
  select coalesce(
    (select u.email_confirmed_at is not null from auth.users u where u.id = p_user_id),
    false
  );
$$;

revoke all on function public.account_is_verified(uuid) from public, anon;
grant execute on function public.account_is_verified(uuid) to authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Durable request budgets — a token bucket, not a fixed window
--
-- The proxy's previous limiter was a `Map` in Edge Function memory. It reset on
-- every cold start and was never shared between isolates, so the effective
-- ceiling was `max_rpm × concurrent isolates` — an unknown multiple. Everything
-- else (burst caps, hourly caps, cooldowns) lived in the desktop client, where
-- a modified client simply ignores it.
--
-- A fixed RPM window is the wrong shape for a live meeting anyway: three
-- questions in twenty seconds is normal conversation, and a window that permits
-- the sustained average will reject that burst. A token bucket refills
-- continuously, so a natural burst draws down headroom that silence puts back.
--
-- Priority is the other half of not hurting the meeting. Interactive traffic —
-- the answer a user is watching stream — may drain the bucket to empty.
-- Background traffic (speculative pre-answers, follow-up prefetch, alternatives)
-- must leave a reserve behind, so a runaway background loop sheds itself long
-- before it can starve the request the user is actually waiting on.
-- ─────────────────────────────────────────────────────────────────────────────

create table if not exists public.request_budgets (
  user_id uuid primary key references auth.users(id) on delete cascade,
  burst_tokens double precision not null default 0,
  burst_updated_at timestamptz not null default now(),
  hourly_tokens double precision not null default 0,
  hourly_updated_at timestamptz not null default now(),
  -- Operator visibility: how often this account is actually hitting a ceiling.
  burst_rejections bigint not null default 0,
  hourly_rejections bigint not null default 0,
  last_rejected_at timestamptz
);

alter table public.request_budgets enable row level security;
revoke all on table public.request_budgets from public, anon, authenticated;
create policy "Staff can view request budgets" on public.request_budgets
  for select to authenticated using (public.is_staff());
grant select on public.request_budgets to authenticated;
grant all on public.request_budgets to service_role;

-- Bucket shape per plan. Burst capacity is deliberately larger than the refill
-- rate: it is the number of requests a user may fire back-to-back after a quiet
-- stretch, which is exactly what a rapid-fire question sequence looks like.
alter table public.subscription_plans
  add column if not exists burst_capacity integer,
  add column if not exists burst_refill_per_min integer,
  add column if not exists hourly_capacity integer,
  add column if not exists vision_tier text;

alter table public.subscription_plans
  drop constraint if exists subscription_plans_vision_tier_check;
alter table public.subscription_plans
  add constraint subscription_plans_vision_tier_check
  check (vision_tier is null or vision_tier in ('none', 'basic', 'advanced'));

/*
 * Take one request token from a user's budget.
 *
 * Returns `allowed`, the remaining burst tokens, and `retry_after_seconds` —
 * the real time until one token exists, so the client can schedule instead of
 * poll. `shed_background` tells the caller that interactive work would still be
 * admitted but background work should stand down; the proxy surfaces it as a
 * header so the desktop can pause speculation without showing the user an error.
 */
create or replace function public.consume_request_budget(
  p_user_id uuid,
  p_priority text default 'interactive',
  p_cost double precision default 1.0
)
returns table (
  allowed boolean,
  scope text,
  burst_remaining double precision,
  hourly_remaining double precision,
  retry_after_seconds integer,
  shed_background boolean
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_plan text := 'free';
  v_burst_cap double precision;
  v_burst_refill double precision;   -- tokens per second
  v_hourly_cap double precision;
  v_row public.request_budgets%rowtype;
  v_now timestamptz := now();
  v_burst double precision;
  v_hourly double precision;
  -- Background traffic may only consume the top 60% of the bucket. The bottom
  -- 40% is held for whatever the user is actively waiting on.
  v_background_floor double precision;
  v_is_background boolean := (p_priority = 'background');
  v_cost double precision := greatest(0.1, coalesce(p_cost, 1.0));
begin
  select us.plan_id into v_plan
  from public.user_subscriptions us
  where us.user_id = p_user_id and us.status in ('active', 'trialing')
  order by us.created_at desc
  limit 1;
  v_plan := coalesce(v_plan, 'free');

  select
    coalesce(sp.burst_capacity, greatest(sp.max_rpm, 8)),
    coalesce(sp.burst_refill_per_min, greatest(sp.max_rpm, 8)) / 60.0,
    coalesce(sp.hourly_capacity, greatest(sp.max_rpm, 8) * 10)
  into v_burst_cap, v_burst_refill, v_hourly_cap
  from public.subscription_plans sp
  where sp.id = v_plan;

  -- Unknown plan id: fall back to the free-tier shape rather than to no limit.
  v_burst_cap    := coalesce(v_burst_cap, 12);
  v_burst_refill := coalesce(v_burst_refill, 10.0 / 60.0);
  v_hourly_cap   := coalesce(v_hourly_cap, 120);
  v_background_floor := v_burst_cap * 0.4;

  insert into public.request_budgets (user_id, burst_tokens, hourly_tokens)
  values (p_user_id, v_burst_cap, v_hourly_cap)
  on conflict (user_id) do nothing;

  select * into v_row from public.request_budgets
  where user_id = p_user_id for update;

  -- Continuous refill. Clamping to capacity is what makes a long quiet stretch
  -- restore full burst headroom rather than banking unlimited credit.
  --
  -- The coalesces matter: a null anywhere in this arithmetic propagates through
  -- every comparison below as null, every branch reads false, and the request
  -- sails through unlimited. Starting a missing row at full capacity is the
  -- correct failure — it admits one burst, then meters normally.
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

  if v_is_background and (v_burst - v_cost) < v_background_floor then
    -- Not an error state. Interactive work still has room; this request is the
    -- kind that can simply not happen.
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
    (v_burst - v_cost) < v_background_floor;
end;
$$;

revoke all on function public.consume_request_budget(uuid, text, double precision)
  from public, anon, authenticated;
grant execute on function public.consume_request_budget(uuid, text, double precision)
  to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Plan re-cut
--
-- Prices are unchanged — every Stripe price id stays valid. What changes is
-- what the money buys, because the audit found Premium promising "back-to-back
-- weeks" while delivering 5.4 hours.
--
-- `usage_limit_minutes` was carrying numbers unrelated to the credit allowance
-- (free said 20 minutes against a 200-credit budget worth 11). It is now derived
-- from credits so it cannot drift again.
--
-- Free is deliberately untouched at 200 credits.
-- ─────────────────────────────────────────────────────────────────────────────

update public.subscription_plans set
  credit_limit = case id
    when 'free' then 200
    when 'starter' then 1600
    when 'pro' then 4200
    when 'unlimited' then 9000
    else credit_limit end,
  credit_limit_bdt = case id
    when 'free' then 200
    when 'starter' then 650
    when 'pro' then 1600
    when 'unlimited' then 4200
    else credit_limit_bdt end,
  -- Burst capacity is what a user may fire back-to-back; refill is the
  -- sustained rate. Both sit far above the ~1.25 requests/minute a real
  -- meeting produces, so they only ever catch loops.
  burst_capacity = case id
    when 'free' then 12 when 'starter' then 24
    when 'pro' then 45 when 'unlimited' then 70 else 12 end,
  burst_refill_per_min = case id
    when 'free' then 10 when 'starter' then 20
    when 'pro' then 40 when 'unlimited' then 60 else 10 end,
  hourly_capacity = case id
    when 'free' then 120 when 'starter' then 300
    when 'pro' then 700 when 'unlimited' then 1200 else 120 end,
  -- Free has no multimodal access at all. Starter reaches the cheap Gemini
  -- vision path; Pro and Premium reach the advanced model as well.
  vision_tier = case id
    when 'free' then 'none' when 'starter' then 'basic'
    when 'pro' then 'advanced' when 'unlimited' then 'advanced' else 'none' end,
  max_rpm = case id
    when 'free' then 10 when 'starter' then 20
    when 'pro' then 40 when 'unlimited' then 60 else max_rpm end
where id in ('free', 'starter', 'pro', 'unlimited');

-- One assisted minute is two Deepgram Flux lanes plus amortized model work.
-- Keep this derivation in one place; the apps read the column, never a literal.
update public.subscription_plans
set usage_limit_minutes = greatest(1, floor(credit_limit / 17.0))::integer
where credit_limit >= 0;

alter table public.subscription_plans
  alter column burst_capacity set not null,
  alter column burst_refill_per_min set not null,
  alter column hourly_capacity set not null,
  alter column vision_tier set not null;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. Credit packs — compress the top-up tax
--
-- The entry pack was 3.4× the per-credit rate of the subscription it tops up.
-- A top-up should always be worse value than upgrading, or nobody upgrades —
-- but 3.4× reads as a penalty for running out mid-interview, which is the worst
-- possible moment to feel punished. These land at roughly 1.7–2×.
-- ─────────────────────────────────────────────────────────────────────────────

update public.credit_packs set
  credits = case id when 'boost' then 1100 when 'plus' then 2400 when 'power' then 5200 else credits end,
  credits_bdt = case id when 'boost' then 350 when 'plus' then 750 when 'power' then 1400 else credits_bdt end,
  updated_at = now()
where id in ('boost', 'plus', 'power');

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. Spend path now requires a verified account
--
-- Reservation is the single choke point every billable action passes through —
-- the AI proxy and the Flux relay both land here — so the check belongs here
-- rather than in each caller.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.reserve_usage_credits_v2(
  p_user_id uuid, p_credits_cost double precision
) returns table (allowed boolean, credits_used double precision, credit_limit integer, plan_id text)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_period_start timestamptz;
  v_plan_id text := 'free';
  v_credit_limit integer := 200;
  v_current double precision := 0;
  v_pack_available double precision := 0;
  v_pack_needed double precision := 0;
  v_currency text := 'USD';
begin
  if p_credits_cost is null or p_credits_cost <= 0 then
    raise exception 'p_credits_cost must be positive';
  end if;

  -- Fail closed on an unverified account. Raising rather than returning
  -- `allowed = false` keeps this distinguishable from "out of credits", which
  -- the client has to explain very differently.
  if not public.account_is_verified(p_user_id) then
    raise exception 'account email is not verified' using errcode = 'P0002';
  end if;

  select coalesce(upper(currency), 'USD') into v_currency from public.profiles where id = p_user_id;
  select us.plan_id, us.current_period_start into v_plan_id, v_period_start
  from public.user_subscriptions us where us.user_id = p_user_id and us.status in ('active','trialing')
  order by us.created_at desc limit 1;
  v_plan_id := coalesce(v_plan_id, 'free');
  v_period_start := coalesce(v_period_start, date_trunc('month', now()));
  select case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
    into v_credit_limit from public.subscription_plans sp where sp.id = v_plan_id;
  v_credit_limit := coalesce(v_credit_limit, 200);

  insert into public.usage_summaries (user_id, period_start, total_minutes, total_requests, total_tokens_in, total_tokens_out, total_credits, updated_at)
  values (p_user_id, v_period_start, 0, 0, 0, 0, 0, now()) on conflict (user_id, period_start) do nothing;
  insert into public.credit_pack_balances (user_id, available_credits) values (p_user_id, 0) on conflict do nothing;
  select total_credits into v_current from public.usage_summaries
    where user_id = p_user_id and period_start = v_period_start for update;
  select available_credits into v_pack_available from public.credit_pack_balances
    where user_id = p_user_id for update;

  if v_credit_limit >= 0 then
    v_pack_needed := greatest(0, (v_current + p_credits_cost) - v_credit_limit);
    if v_pack_needed > v_pack_available then
      return query select false, v_current, v_credit_limit, v_plan_id; return;
    end if;
    if v_pack_needed > 0 then
      update public.credit_pack_balances set available_credits = available_credits - v_pack_needed, updated_at = now()
      where user_id = p_user_id;
    end if;
  end if;
  update public.usage_summaries set total_credits = total_credits + p_credits_cost, updated_at = now()
    where user_id = p_user_id and period_start = v_period_start returning total_credits into v_current;
  return query select true, v_current, v_credit_limit, v_plan_id;
end;
$$;

revoke all on function public.reserve_usage_credits_v2(uuid, double precision) from public, anon, authenticated;
grant execute on function public.reserve_usage_credits_v2(uuid, double precision) to service_role;

-- `check_usage_limit_v2` gains the plan's vision tier and verification state so
-- the proxy can decide multimodal access and account standing in one round trip
-- instead of three.
create or replace function public.check_usage_limit_v2(p_user_id uuid)
returns table (
  allowed boolean, plan_id text, max_rpm integer, allowed_models jsonb,
  credits_used double precision, credit_limit integer,
  vision_tier text, is_verified boolean
)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_plan text := 'free'; v_period timestamptz; v_used double precision := 0;
  v_limit integer := 200; v_rpm integer := 8; v_models text[];
  v_pack double precision := 0; v_currency text := 'USD'; v_vision text := 'none';
begin
  select coalesce(upper(currency), 'USD') into v_currency from public.profiles where id = p_user_id;
  select us.plan_id, us.current_period_start into v_plan, v_period from public.user_subscriptions us
    where us.user_id = p_user_id and us.status in ('active','trialing') order by us.created_at desc limit 1;
  v_plan := coalesce(v_plan, 'free'); v_period := coalesce(v_period, date_trunc('month', now()));
  select sp.max_rpm, sp.allowed_models, coalesce(sp.vision_tier, 'none'),
    case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
  into v_rpm, v_models, v_vision, v_limit from public.subscription_plans sp where sp.id = v_plan;
  select coalesce(sum(total_credits), 0) into v_used from public.usage_summaries where user_id = p_user_id and period_start >= v_period;
  select coalesce(available_credits, 0) into v_pack from public.credit_pack_balances where user_id = p_user_id;
  return query select (v_limit < 0 or v_used < v_limit or v_pack > 0), v_plan, coalesce(v_rpm, 8),
    coalesce(array_to_json(v_models)::jsonb, '["gemini-2.5-flash-lite"]'::jsonb), v_used, coalesce(v_limit, 200),
    coalesce(v_vision, 'none'), public.account_is_verified(p_user_id);
end;
$$;

revoke all on function public.check_usage_limit_v2(uuid) from public, anon, authenticated;
grant execute on function public.check_usage_limit_v2(uuid) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 6. Settle a reservation to measured cost, in either direction
--
-- The proxy could only ever refund: `min(reserved, measured)`. An
-- under-estimate was therefore free for the user and invisible to us, and the
-- input estimate under-counts badly on non-Latin scripts — precisely the
-- Bangladesh market. This settles the difference either way, atomically, and
-- reports which direction it went so the proxy can log it.
--
-- An upward settlement is allowed to push a user past their limit for the
-- request already served; it is never allowed to create a negative pack
-- balance. The next reservation is what stops them.
-- ─────────────────────────────────────────────────────────────────────────────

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

  select coalesce(us.current_period_start, date_trunc('month', now())) into v_period
  from public.user_subscriptions us
  where us.user_id = p_user_id and us.status in ('active', 'trialing')
  order by us.created_at desc limit 1;
  v_period := coalesce(v_period, date_trunc('month', now()));

  insert into public.usage_summaries (user_id, period_start, total_minutes, total_requests, total_tokens_in, total_tokens_out, total_credits, updated_at)
  values (p_user_id, v_period, 0, 0, 0, 0, 0, now()) on conflict (user_id, period_start) do nothing;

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

-- ─────────────────────────────────────────────────────────────────────────────
-- 7. Flux lease: shorter duplicate guard so idle-lane suspension can resume
--
-- The desktop now closes a Flux lane after a stretch of local-VAD silence and
-- reopens it on the next speech onset, which is where the real STT saving is —
-- Deepgram bills connected stream-minutes, not spoken minutes.
--
-- The 85-second duplicate guard predates that and would reject a resume as a
-- second device. Suspension never resumes sooner than the client's idle
-- threshold, so a 10-second guard still blocks a genuine two-device race while
-- letting a resume through. Beyond it the existing branch finalizes the old
-- lease from server time before admitting the new one, so no path creates
-- unbilled concurrent usage.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.start_flux_usage_lease(
    p_user_id uuid, p_model text, p_lane_count integer, p_lane text
)
returns table (
    allowed boolean, lease_id uuid, reserved_credits double precision,
    expires_at timestamptz, credits_used double precision, credit_limit integer
)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_existing public.flux_usage_leases%rowtype;
    v_model text;
    v_lane_count integer;
    v_lane text;
    v_reserved_seconds constant integer := 120;
    v_credits_per_stream_minute double precision;
    v_reserved_credits double precision;
    v_reservation record;
    v_lease_id uuid;
    v_expires_at timestamptz := now() + interval '130 seconds';
begin
    if p_user_id is null then raise exception 'user is required'; end if;

    v_model := case when p_model = 'flux-general-multi' then 'flux-general-multi' else 'flux-general-en' end;
    v_lane_count := greatest(1, least(coalesce(p_lane_count, 1), 2));
    v_lane := case when p_lane = 'system-audio' then 'system-audio' else 'microphone' end;

    perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_lane, 0));

    select * into v_existing
    from public.flux_usage_leases
    where user_id = p_user_id and lane = v_lane and status = 'active'
    for update;

    if found and v_existing.expires_at > now()
       and v_existing.started_at > now() - interval '10 seconds' then
        raise exception using
            errcode = 'P0001',
            message = 'A Flux stream is already active for this account';
    elsif found and v_existing.expires_at > now() then
        perform public.finalize_flux_usage_lease(p_user_id, v_existing.id);
    elsif found then
        update public.flux_usage_leases
        set status = 'expired', billed_seconds = v_existing.reserved_seconds,
            billed_credits = v_existing.reserved_credits, finalized_at = now()
        where id = v_existing.id;
        perform public.record_reserved_usage_v2(
            p_user_id, 'deepgram_flux', v_existing.model, 0, 0,
            v_existing.reserved_seconds, v_existing.reserved_credits
        );
    end if;

    -- One display credit is $0.001 of buffered provider cost. Deepgram PAYG
    -- plus the 20% reserve: English 7.8 cr/stream-minute, multilingual 9.36.
    v_credits_per_stream_minute := case
        when v_model = 'flux-general-multi' then 9.36 else 7.8 end;
    v_reserved_credits := round(
        (v_credits_per_stream_minute * v_lane_count * v_reserved_seconds / 60.0)::numeric, 1
    )::double precision;

    select * into v_reservation
    from public.reserve_usage_credits_v2(p_user_id, v_reserved_credits);

    if not coalesce(v_reservation.allowed, false) then
        return query select false, null::uuid, v_reserved_credits, null::timestamptz,
            coalesce(v_reservation.credits_used, 0)::double precision,
            coalesce(v_reservation.credit_limit, 0)::integer;
        return;
    end if;

    insert into public.flux_usage_leases (
        user_id, lane, model, lane_count, reserved_seconds, reserved_credits, expires_at
    ) values (
        p_user_id, v_lane, v_model, v_lane_count, v_reserved_seconds, v_reserved_credits, v_expires_at
    ) returning id into v_lease_id;

    return query select true, v_lease_id, v_reserved_credits, v_expires_at,
        v_reservation.credits_used::double precision,
        v_reservation.credit_limit::integer;
end;
$$;

revoke all on function public.start_flux_usage_lease(uuid, text, integer, text) from public, anon, authenticated;
grant execute on function public.start_flux_usage_lease(uuid, text, integer, text) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 8. Correct the admin cost estimate
--
-- DeepSeek V4 Flash 0731 was priced at $0.08/$0.252 per 1M tokens against
-- OpenRouter's actual $0.065/$0.18, so the operator dashboard overstated real
-- spend on the default answer model by roughly 1.3×.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.admin_ai_usage_breakdown(p_days integer default 30)
returns table (provider text, model text, requests bigint, tokens_in bigint, tokens_out bigint, audio_minutes numeric, credits numeric, estimated_cost_usd numeric)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  return query select
    case when l.request_type = 'deepgram_flux' then 'Deepgram'
         when l.request_type = 'openrouter_stt' then 'OpenRouter'
         when l.ai_model like 'deepseek/%' then 'OpenRouter'
         when l.ai_model like 'gemini-%' then 'Google' else 'OpenAI' end,
    coalesce(l.ai_model, 'unknown'), count(*), coalesce(sum(l.tokens_in),0), coalesce(sum(l.tokens_out),0),
    round((sum(case when l.request_type in ('deepgram_flux','openrouter_stt','openai_stt') then l.duration_seconds else 0 end)/60)::numeric,2),
    round(coalesce(sum(l.credit_cost),0)::numeric,2),
    round(sum(case
      when l.request_type = 'deepgram_flux' then l.duration_seconds/60 * case when l.ai_model='flux-general-multi' then 0.0078 else 0.0065 end
      when l.request_type = 'openrouter_stt' then l.duration_seconds/60 * 0.0043 * 1.055
      when l.ai_model = 'deepseek/deepseek-v4-flash-0731' then (l.tokens_in*0.065 + l.tokens_out*0.18)/1000000 * 1.055
      when l.ai_model = 'gemini-2.5-flash-lite' then (l.tokens_in*0.10 + l.tokens_out*0.40)/1000000
      when l.ai_model = 'gemini-2.5-flash' then (l.tokens_in*0.30 + l.tokens_out*2.50)/1000000
      when l.ai_model = 'gemini-2.5-pro' then (l.tokens_in*1.25 + l.tokens_out*10.0)/1000000
      when lower(coalesce(l.ai_model, '')) like '%luna%' then (l.tokens_in*0.20 + l.tokens_out*1.20)/1000000
      else coalesce(l.credit_cost,0)*0.000833 end)::numeric,6)
  from public.usage_logs l where l.created_at >= now() - make_interval(days => least(greatest(p_days,1),365))
  group by 1,2 order by 8 desc;
end;
$$;

revoke all on function public.admin_ai_usage_breakdown(integer) from public;
grant execute on function public.admin_ai_usage_breakdown(integer) to authenticated, service_role;
