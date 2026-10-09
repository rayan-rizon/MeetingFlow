-- Security scan remediation: trusted audio metering and durable financial admission.
-- Apply before deploying the corresponding Edge Functions. No live state is mutated here.
begin;
create table public.credit_pack_reversals (
  payment_intent_id text primary key,
  refunded_share double precision not null check (refunded_share >= 0 and refunded_share <= 1),
  updated_at timestamptz not null default now()
);
alter table public.credit_pack_reversals enable row level security;
revoke all on public.credit_pack_reversals from public, anon, authenticated;
grant all on public.credit_pack_reversals to service_role;
create or replace function public.finalize_deepgram_stream_usage_lease(p_user_id uuid, p_lease_id uuid, p_audio_seconds double precision)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
    v_lease public.deepgram_stream_usage_leases%rowtype;
    v_elapsed integer;
    v_actual double precision;
    v_refund double precision;
begin
    select * into v_lease
    from public.deepgram_stream_usage_leases
    where id = p_lease_id and user_id = p_user_id
    for update;
    if not found or v_lease.status <> 'active' then return; end if;

    -- Audio seconds can only raise the bill (never below wall time) and are
    -- clamped to the reservation. Raising here instead would leave the lease
    -- active, and an expired active lease bills its whole reservation.
    if p_audio_seconds is not null and (p_audio_seconds < 0 or p_audio_seconds = 'NaN'::double precision) then
      p_audio_seconds := null;
    end if;
    v_elapsed := greatest(1, least(
        v_lease.reserved_seconds,
        greatest(ceil(extract(epoch from (now() - v_lease.started_at)))::integer,
                 ceil(least(coalesce(p_audio_seconds, 0), v_lease.reserved_seconds))::integer)
    ));
    v_actual := round((v_lease.reserved_credits * v_elapsed / v_lease.reserved_seconds)::numeric, 1)::double precision;
    v_actual := greatest(0.1, least(v_lease.reserved_credits, v_actual));
    v_refund := greatest(0, v_lease.reserved_credits - v_actual);

    update public.deepgram_stream_usage_leases
    set status = case when now() >= expires_at then 'expired' else 'finalized' end,
        billed_seconds = v_elapsed, billed_credits = v_actual, finalized_at = now()
    where id = v_lease.id;

    perform public.refund_usage_credits_v2(p_user_id, v_refund);
    perform public.record_reserved_usage_v2(
        p_user_id,
        public.stream_lease_request_type(v_lease.model),
        v_lease.model, 0, 0, v_elapsed, v_actual, v_lease.id
    );
end;
$function$;


revoke all on function public.finalize_deepgram_stream_usage_lease(uuid, uuid, double precision) from public, anon, authenticated;
grant execute on function public.finalize_deepgram_stream_usage_lease(uuid, uuid, double precision) to service_role;
create or replace function public.finalize_deepgram_stream_usage_lease(p_user_id uuid, p_lease_id uuid)
returns void language sql security definer set search_path = '' as $$
 select public.finalize_deepgram_stream_usage_lease(p_user_id, p_lease_id, null::double precision);
$$;
revoke all on function public.finalize_deepgram_stream_usage_lease(uuid, uuid) from public,anon,authenticated;
grant execute on function public.finalize_deepgram_stream_usage_lease(uuid, uuid) to service_role;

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
  v_revoked integer := 0;
  v_share double precision := 0;
begin
  if coalesce(p_payment_intent_id, '') <> '' then
    perform pg_advisory_xact_lock(hashtextextended('pack-payment:' || p_payment_intent_id, 0));
    if exists (select 1 from public.credit_pack_purchases where stripe_payment_intent_id = p_payment_intent_id) then
      return false;
    end if;
    select refunded_share into v_share from public.credit_pack_reversals where payment_intent_id = p_payment_intent_id;
  end if;
  select * into strict v_pack from public.credit_packs where id = p_pack_id and is_active;
  v_credits := case when upper(p_currency) = 'BDT' then v_pack.credits_bdt else v_pack.credits end;
  v_revoked := ceil(v_credits * coalesce(v_share, 0))::integer;
  insert into public.credit_pack_purchases (
    user_id, pack_id, stripe_checkout_session_id, stripe_payment_intent_id,
    currency, amount_cents, credits_granted, credits_revoked, revoked_at
  ) values (
    p_user_id, v_pack.id, p_checkout_session_id, nullif(p_payment_intent_id, ''),
    upper(p_currency), p_amount_cents, v_credits, v_revoked, case when v_revoked > 0 then now() end
  ) on conflict (stripe_checkout_session_id) do nothing;
  if not found then return false; end if;

  v_credits := v_credits - v_revoked;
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

  if p_refunded_share is null or p_refunded_share < 0 or p_refunded_share > 1 or p_refunded_share = 'NaN'::double precision then
    raise exception 'Invalid refund share' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('pack-payment:' || p_payment_intent_id, 0));
  insert into public.credit_pack_reversals(payment_intent_id, refunded_share)
  values (p_payment_intent_id, p_refunded_share)
  on conflict (payment_intent_id) do update set
    refunded_share = greatest(public.credit_pack_reversals.refunded_share, excluded.refunded_share), updated_at = now();

  select * into v_purchase from public.credit_pack_purchases
  where stripe_payment_intent_id = p_payment_intent_id
  for update;
  if not found then return 0; end if;

  v_target := ceil(v_purchase.credits_granted * least(1, greatest(0, (select refunded_share from public.credit_pack_reversals where payment_intent_id = p_payment_intent_id))))::integer;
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

-- Saved-card cap counts charge admission, including unresolved Stripe outcomes.
create table public.quick_top_up_attempts (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  pack_id text not null,
  amount_cents integer not null check (amount_cents > 0),
  customer_id text not null,
  payment_method_id text not null,
  state text not null default 'pending' check (state in ('pending','succeeded','canceled')),
  payment_intent_id text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, request_id)
);
alter table public.quick_top_up_attempts enable row level security;
revoke all on public.quick_top_up_attempts from public, anon, authenticated;
grant all on public.quick_top_up_attempts to service_role;
create index quick_top_up_attempts_user_created_idx on public.quick_top_up_attempts(user_id, created_at);

create function public.admit_quick_top_up(
  p_user_id uuid, p_request_id uuid, p_pack_id text, p_amount_cents integer,
  p_customer_id text, p_payment_method_id text
) returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_attempt public.quick_top_up_attempts%rowtype;
  v_count integer;
begin
  if p_user_id is null or p_request_id is null or p_amount_cents is null or p_amount_cents <= 0
     or coalesce(p_pack_id, '') = '' or coalesce(p_customer_id, '') = ''
     or coalesce(p_payment_method_id, '') = '' then
    raise exception 'Invalid top-up admission' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':quick-top-up', 0));
  select * into v_attempt from public.quick_top_up_attempts
    where user_id = p_user_id and request_id = p_request_id for update;
  if found then
    if v_attempt.pack_id <> p_pack_id or v_attempt.amount_cents <> p_amount_cents
       or v_attempt.customer_id <> p_customer_id or v_attempt.payment_method_id <> p_payment_method_id then
      raise exception 'Top-up request parameters changed' using errcode = '22023';
    end if;
    -- Stripe may prune idempotency keys after 24h. Never dispatch an old key.
    if v_attempt.created_at < now() - interval '23 hours' or v_attempt.state = 'canceled' then
      return jsonb_build_object('allowed', false, 'reason', 'request_expired');
    end if;
    return jsonb_build_object('allowed', true, 'state', v_attempt.state);
  end if;
  select count(*) into v_count from (
    select a.request_id::text as identity from public.quick_top_up_attempts a
    where a.user_id = p_user_id and
      (a.state = 'pending' or (a.state = 'succeeded' and a.created_at >= now() - interval '24 hours'))
    union all
    -- Include saved-card purchases predating this ledger, without double count.
    select p.stripe_payment_intent_id from public.credit_pack_purchases p
    where p.user_id = p_user_id and p.stripe_checkout_session_id like 'pi_%'
      and p.created_at >= now() - interval '24 hours'
      and not exists (select 1 from public.quick_top_up_attempts a
        where a.user_id = p.user_id and a.payment_intent_id = p.stripe_payment_intent_id)
  ) counted;
  if v_count >= 5 then return jsonb_build_object('allowed', false, 'reason', 'daily_limit'); end if;
  insert into public.quick_top_up_attempts(user_id, request_id, pack_id, amount_cents, customer_id, payment_method_id)
    values(p_user_id, p_request_id, p_pack_id, p_amount_cents, p_customer_id, p_payment_method_id);
  return jsonb_build_object('allowed', true, 'state', 'pending');
end;
$$;

create function public.resolve_quick_top_up(p_user_id uuid, p_request_id uuid, p_payment_intent_id text, p_state text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if p_state not in ('pending','succeeded','canceled') then raise exception 'Invalid top-up state'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':quick-top-up', 0));
  update public.quick_top_up_attempts set
    payment_intent_id = coalesce(payment_intent_id, nullif(p_payment_intent_id,'')),
    state = case when state = 'succeeded' then state else p_state end,
    updated_at = now()
  where user_id = p_user_id and request_id = p_request_id
    and (payment_intent_id is null or payment_intent_id = p_payment_intent_id);
  if not found then raise exception 'Top-up attempt missing or payment mismatch'; end if;
end;
$$;
revoke all on function public.admit_quick_top_up(uuid,uuid,text,integer,text,text) from public, anon, authenticated;
revoke all on function public.resolve_quick_top_up(uuid,uuid,text,text) from public, anon, authenticated;
grant execute on function public.admit_quick_top_up(uuid,uuid,text,integer,text,text) to service_role;
grant execute on function public.resolve_quick_top_up(uuid,uuid,text,text) to service_role;

create or replace function public.claim_checkout_intent(
  p_user_id uuid,
  p_request_id uuid,
  p_intent_fingerprint text
)
returns table (
  allowed boolean,
  replay boolean,
  reason text,
  retry_after_seconds integer,
  checkout_url text,
  stripe_session_id text,
  promo_reservation_id uuid
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_existing public.checkout_intents%rowtype;
  v_retry integer;
begin
  if p_user_id is null or p_request_id is null
     or p_intent_fingerprint !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'Invalid checkout intent';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':checkout', 0));

  select * into v_existing
  from public.checkout_intents
  where user_id = p_user_id and request_id = p_request_id
  for update;

  if found then
    if v_existing.intent_fingerprint <> p_intent_fingerprint then
      raise exception using errcode = '22023', message = 'Idempotency key reused with different checkout parameters';
    end if;
    if v_existing.status = 'completed' and v_existing.checkout_url is not null then
      return query select false, true, 'completed'::text, 0,
        v_existing.checkout_url, v_existing.stripe_session_id,
        v_existing.promo_reservation_id;
      return;
    end if;
    if v_existing.status = 'pending'
       and v_existing.updated_at >= now() - interval '30 seconds' then
      v_retry := greatest(1, ceil(extract(epoch from (
        v_existing.updated_at + interval '30 seconds' - now()
      )))::integer);
      return query select false, false, 'in_progress'::text, v_retry,
        null::text, null::text, v_existing.promo_reservation_id;
      return;
    end if;
    -- Never replay a possibly dispatched key beyond Stripe's 24h retention.
    if v_existing.created_at < now() - interval '23 hours' then
      return query select false, false, 'request_expired'::text, 0,
        null::text, null::text, v_existing.promo_reservation_id;
      return;
    end if;
    update public.checkout_intents
    set status = 'pending', updated_at = now()
    where user_id = p_user_id and request_id = p_request_id;
    return query select true, false, 'retry'::text, 0,
      null::text, null::text, v_existing.promo_reservation_id;
    return;
  end if;

  if exists (
    select 1 from public.checkout_intents
    where user_id = p_user_id and status = 'pending'
      and updated_at >= now() - interval '30 seconds'
  ) then
    select greatest(1, ceil(extract(epoch from (
      max(updated_at) + interval '30 seconds' - now()
    )))::integer) into v_retry
    from public.checkout_intents
    where user_id = p_user_id and status = 'pending';
    return query select false, false, 'in_progress'::text, v_retry,
      null::text, null::text, null::uuid;
    return;
  end if;

  update public.checkout_intents
  set status = 'failed', updated_at = now()
  where user_id = p_user_id and status = 'pending';

  if (select count(*) from public.checkout_intents
      where user_id = p_user_id and created_at >= now() - interval '10 minutes') >= 8 then
    return query select false, false, 'rate_limited'::text, 600,
      null::text, null::text, null::uuid;
    return;
  end if;

  insert into public.checkout_intents (user_id, request_id, intent_fingerprint)
  values (p_user_id, p_request_id, p_intent_fingerprint);
  return query select true, false, 'created'::text, 0,
    null::text, null::text, null::uuid;
end;
$$;

-- Paid-session lifetime, not local elapsed time, owns promo capacity.
alter table public.promo_redemption_reservations alter column expires_at set default 'infinity'::timestamptz;
-- Preserve historical timestamps for provider reconciliation. Expiry alone
-- cannot prove an unbound reservation has no payable Stripe session.
alter table public.promo_redemptions add column if not exists checkout_session_id text;
-- Restore the validation invariants that were unintentionally omitted when
-- this function was optimized for reservation-index use. The service-role-only
-- checkout path remains the authoritative caller.
create or replace function public.reserve_promo_redemption(
  p_user_id uuid,
  p_promo_code_id uuid,
  p_plan_id text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_promo public.promo_codes%rowtype;
  v_active_reservations integer;
  v_reservation_id uuid;
begin
  if p_plan_id is null or length(trim(p_plan_id)) = 0 then
    return null;
  end if;

  select * into v_promo
  from public.promo_codes
  where id = p_promo_code_id
  for update;

  if not found
      or coalesce(v_promo.is_active, false) = false
      or (v_promo.valid_from is not null and v_promo.valid_from > now())
      or (v_promo.valid_until is not null and v_promo.valid_until < now())
      or coalesce(v_promo.discount_percent, 0) not between 1 and 100
      or (v_promo.applicable_plans is not null
          and cardinality(v_promo.applicable_plans) > 0
          and not (p_plan_id = any(v_promo.applicable_plans))) then
    return null;
  end if;

  if exists (
    select 1
    from public.promo_redemptions
    where user_id = p_user_id and promo_code_id = p_promo_code_id
  ) then
    return null;
  end if;

  -- A reservation owns capacity until Stripe confirms expiry/failure or
  -- completion. Time and a second local checkout cannot revoke a payable URL.
  if exists (select 1 from public.promo_redemption_reservations
      where user_id = p_user_id and promo_code_id = p_promo_code_id and status = 'pending') then
    return null;
  end if;
  select count(*)::integer into v_active_reservations
    from public.promo_redemption_reservations
    where promo_code_id = p_promo_code_id and status = 'pending';

  if v_promo.max_redemptions is not null
      and coalesce(v_promo.current_redemptions, 0) + v_active_reservations
          >= v_promo.max_redemptions then
    return null;
  end if;

  insert into public.promo_redemption_reservations (user_id, promo_code_id, plan_id)
  values (p_user_id, p_promo_code_id, p_plan_id)
  returning id into v_reservation_id;

  return v_reservation_id;
exception
  when unique_violation then
    return null;
end;
$$;

revoke all on function public.reserve_promo_redemption(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.reserve_promo_redemption(uuid, uuid, text)
  to service_role;
create or replace function public.finalize_promo_redemption(
  p_user_id uuid,
  p_promo_code_id uuid,
  p_plan_id text,
  p_reservation_id uuid,
  p_checkout_session_id text
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_promo public.promo_codes%rowtype;
  v_reservation public.promo_redemption_reservations%rowtype;
begin
  select * into v_promo
  from public.promo_codes
  where id = p_promo_code_id
  for update;

  if not found then
    raise exception 'Promo code not found';
  end if;

  if exists (select 1 from public.promo_redemptions
      where user_id = p_user_id and promo_code_id = p_promo_code_id) then
    return exists (select 1 from public.promo_redemptions
      where user_id = p_user_id and promo_code_id = p_promo_code_id
        and checkout_session_id = p_checkout_session_id)
      and (p_reservation_id is null or exists (
        select 1 from public.promo_redemption_reservations
        where id = p_reservation_id and user_id = p_user_id and promo_code_id = p_promo_code_id
          and plan_id = p_plan_id and status = 'completed' and checkout_session_id = p_checkout_session_id));
  end if;

  -- Legacy sessions do not have a reservation id. Keep their final write
  -- inside the same plan/cap boundary, without granting a new reservation.
  if p_reservation_id is null then
    if p_plan_id is null or length(trim(p_plan_id)) = 0
        or coalesce(v_promo.is_active, false) = false
        or (v_promo.valid_from is not null and v_promo.valid_from > now())
        or (v_promo.valid_until is not null and v_promo.valid_until < now())
        or coalesce(v_promo.discount_percent, 0) not between 1 and 100
        or (v_promo.applicable_plans is not null
            and cardinality(v_promo.applicable_plans) > 0
            and not (p_plan_id = any(v_promo.applicable_plans)))
        or (v_promo.max_redemptions is not null
            and coalesce(v_promo.current_redemptions, 0) +
                (select count(*) from public.promo_redemption_reservations where promo_code_id=p_promo_code_id and status='pending')
                >= v_promo.max_redemptions) then
      return false;
    end if;

    insert into public.promo_redemptions (user_id, promo_code_id, checkout_session_id)
    values (p_user_id, p_promo_code_id, p_checkout_session_id);

    update public.promo_codes
    set current_redemptions = coalesce(current_redemptions, 0) + 1
    where id = p_promo_code_id;

    return true;
  end if;

  select * into v_reservation
  from public.promo_redemption_reservations
  where id = p_reservation_id
    and user_id = p_user_id
    and promo_code_id = p_promo_code_id
  for update;

  if not found or v_reservation.status <> 'pending' then
    raise exception 'Promo redemption reservation is missing or already finalized';
  end if;
  if v_reservation.checkout_session_id is not null and v_reservation.checkout_session_id <> p_checkout_session_id then
    raise exception 'Promo reservation session mismatch';
  end if;
  if v_reservation.plan_id is distinct from p_plan_id then
    raise exception 'Promo redemption plan mismatch';
  end if;
  if p_checkout_session_id is null or length(trim(p_checkout_session_id)) = 0 then
    raise exception 'Promo redemption is missing the checkout session';
  end if;
  if v_promo.max_redemptions is not null
      and coalesce(v_promo.current_redemptions, 0) >= v_promo.max_redemptions then
    raise exception 'Promo code has been fully redeemed';
  end if;

  insert into public.promo_redemptions (user_id, promo_code_id, checkout_session_id)
  values (p_user_id, p_promo_code_id, p_checkout_session_id);

  update public.promo_codes
  set current_redemptions = coalesce(current_redemptions, 0) + 1
  where id = p_promo_code_id;

  update public.promo_redemption_reservations
  set status = 'completed', completed_at = now(), checkout_session_id = p_checkout_session_id
  where id = p_reservation_id;

  return true;
end;
$$;

revoke all on function public.finalize_promo_redemption(uuid, uuid, text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.finalize_promo_redemption(uuid, uuid, text, uuid, text)
  to service_role;
create or replace function public.complete_checkout_intent(
  p_user_id uuid,
  p_request_id uuid,
  p_intent_fingerprint text,
  p_stripe_session_id text,
  p_checkout_url text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare v_intent public.checkout_intents%rowtype;
begin
  if p_checkout_url is null or char_length(p_checkout_url) > 4096
     or p_stripe_session_id is null or char_length(p_stripe_session_id) > 255 then
    raise exception using errcode = '22023', message = 'Invalid checkout completion';
  end if;

  select * into v_intent from public.checkout_intents
    where user_id=p_user_id and request_id=p_request_id and intent_fingerprint=p_intent_fingerprint for update;
  if not found then return false; end if;

  update public.promo_redemption_reservations r
  set checkout_session_id = p_stripe_session_id
  from public.checkout_intents i
  where i.user_id = p_user_id and i.request_id = p_request_id and i.intent_fingerprint = p_intent_fingerprint
    and r.id = i.promo_reservation_id and r.user_id = p_user_id
    and r.status = 'pending' and (r.checkout_session_id is null or r.checkout_session_id = p_stripe_session_id);

  update public.checkout_intents
  set status = 'completed', stripe_session_id = p_stripe_session_id,
      checkout_url = p_checkout_url, updated_at = now()
  where user_id = p_user_id and request_id = p_request_id
    and intent_fingerprint = p_intent_fingerprint;
  return found;
end;
$$;

-- Called only after a definitive Stripe validation rejection, before any
-- session exists. Clear the binding so the same request can safely retry.
create function public.release_uncreated_checkout_promo(p_user_id uuid, p_request_id uuid, p_intent_fingerprint text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_reservation uuid;
begin
  select promo_reservation_id into v_reservation from public.checkout_intents
    where user_id=p_user_id and request_id=p_request_id and intent_fingerprint=p_intent_fingerprint
      and status in ('pending','failed') and stripe_session_id is null for update;
  if not found or v_reservation is null then return false; end if;
  update public.promo_redemption_reservations set status='released', released_at=now()
    where id=v_reservation and user_id=p_user_id and status='pending' and checkout_session_id is null;
  if not found then return false; end if;
  update public.checkout_intents set promo_reservation_id=null,status='failed',updated_at=now()
    where user_id=p_user_id and request_id=p_request_id;
  return true;
end;
$$;
revoke all on function public.release_uncreated_checkout_promo(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.release_uncreated_checkout_promo(uuid,uuid,text) to service_role;

create table public.free_mailbox_grants (
  mailbox_hash text not null, period_start date not null, user_id uuid not null,
  primary key (mailbox_hash, period_start)
);
-- No user FK: account deletion must not reset this verified-mailbox grant.
create index free_mailbox_grants_user_period_idx on public.free_mailbox_grants(user_id, period_start);
alter table public.free_mailbox_grants enable row level security;
revoke all on public.free_mailbox_grants from public, anon, authenticated;
grant all on public.free_mailbox_grants to service_role;
alter table public.free_usage_admissions add column if not exists admin_override boolean not null default false;
create or replace function public.admit_free_usage(p_user_id uuid, p_device_id text)
returns text
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  c_accounts_per_device constant integer := 1;
  v_plan text;
  v_period date := date_trunc('month', now())::date;
  v_hash text;
  v_verdict text;
  v_email text;
  v_created timestamptz;
  v_others integer;
  v_mailbox_hash text;
  v_mailbox_owner uuid;
begin
  select e.plan_id into v_plan from public.billing_entitlement(p_user_id) e;
  if coalesce(v_plan, 'free') <> 'free' then
    return null;
  end if;

  -- Optional client identifier is an abuse signal, not attested identity.
  v_hash := encode(extensions.digest('meetingflow-device:' || coalesce(nullif(btrim(p_device_id), ''), p_user_id::text), 'sha256'), 'hex');

  if exists (select 1 from public.free_usage_admissions where user_id = p_user_id
      and period_start = v_period and admin_override) then return null; end if;

  -- Already admitted on this device this month, under the mailbox rule: done.
  -- Without this every Free request re-scanned auth.users. Refusals are not
  -- cached, so verifying an email or an admin override takes effect at once.
  if exists (select 1 from public.free_usage_admissions a
             where a.user_id = p_user_id and a.period_start = v_period
               and a.device_hash = v_hash and a.verdict is null)
     and exists (select 1 from public.free_mailbox_grants g
                 where g.user_id = p_user_id and g.period_start = v_period) then
    return null;
  end if;

  -- First Free use of this device this month: decide once, serialized per
  -- device so two accounts starting together cannot both take the slot.
  perform pg_advisory_xact_lock(hashtextextended('free-device:' || v_hash, 0));

  select lower(u.email), u.created_at into v_email, v_created
  from auth.users u where u.id = p_user_id and u.email_confirmed_at is not null;

  if v_email is null then
    v_verdict := 'email_required';
  elsif exists (
    select 1 from public.blocked_email_domains d
    where d.domain = split_part(v_email, '@', 2)
  ) then
    v_verdict := 'disposable_email';
  elsif exists (
    select 1 from auth.users u
    where u.id <> p_user_id
      and u.email_confirmed_at is not null
      and u.created_at < v_created
      and public.normalized_email(u.email) = public.normalized_email(v_email)
  ) then
    v_verdict := 'duplicate_email';
  else
    v_mailbox_hash := encode(extensions.digest('meetingflow-mailbox:' || public.normalized_email(v_email), 'sha256'), 'hex');
    perform pg_advisory_xact_lock(hashtextextended('free-mailbox:' || v_mailbox_hash, 0));
    select user_id into v_mailbox_owner from public.free_mailbox_grants
      where mailbox_hash = v_mailbox_hash and period_start = v_period;
    if found and v_mailbox_owner <> p_user_id then return 'duplicate_email'; end if;
    insert into public.free_mailbox_grants(mailbox_hash, period_start, user_id)
      values(v_mailbox_hash, v_period, p_user_id) on conflict do nothing;
    select count(distinct a.user_id) into v_others
    from public.free_usage_admissions a
    where a.device_hash = v_hash
      and a.period_start = v_period
      and a.user_id <> p_user_id
      and a.verdict is null;
    if v_others >= c_accounts_per_device then
      v_verdict := 'free_device_limit';
    end if;
  end if;

  insert into public.free_usage_admissions (user_id, period_start, device_hash, verdict)
  values (p_user_id, v_period, v_hash, v_verdict)
  on conflict do nothing;

  return v_verdict;
end;
$$;

revoke all on function public.admit_free_usage(uuid, text) from public, anon, authenticated;
grant execute on function public.admit_free_usage(uuid, text) to service_role;
revoke all on function public.normalized_email(text) from public, anon, authenticated;
grant execute on function public.normalized_email(text) to service_role;


create or replace function public.admin_clear_free_refusal(p_user uuid)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_count integer;
begin
  if not public.is_admin() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- Turning the refusal into an admission, rather than deleting it, keeps the
  -- next request from re-running the same checks and refusing again.
  update public.free_usage_admissions
  set verdict = null, admin_override = true
  where user_id = p_user
    and period_start = date_trunc('month', now())::date
    and verdict is not null;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.admin_clear_free_refusal(uuid) from public, anon;
grant execute on function public.admin_clear_free_refusal(uuid) to authenticated, service_role;


commit;
