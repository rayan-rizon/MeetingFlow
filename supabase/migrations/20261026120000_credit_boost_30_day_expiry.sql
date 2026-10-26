-- Credit Boost packs become a subscriber's emergency top-up, not a cheaper
-- substitute for a plan.
--
-- 1. Smaller packs at unchanged prices: 250 / 550 / 1200 credits. Every pack is
--    now worse value per credit than the Starter plan (1000 for $9.99).
-- 2. Credits bought from now on expire 30 days after purchase. Credits bought
--    before this migration keep the "never expire" promise they were sold with.
-- 3. Only an entitled paid plan (including the dunning grace) may buy a pack.
--    Already-bought credits stay usable after a downgrade until they expire.
-- 4. Pack credits are spent soonest-expiring first; never-expiring credits last.
--
-- Subscription plans, prices and allowances are not touched.
--
-- `credit_pack_balances.available_credits` stays the one balance every spend,
-- refund, settle and reversal function already reads and writes. Lots are a
-- breakdown of it kept in step by a trigger, so none of those functions change.
-- Expiry removes a lot's remainder from the balance on a schedule.
begin;

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Pack sizes (prices unchanged)
-- ─────────────────────────────────────────────────────────────────────────────

update public.credit_packs set credits = case id
    when 'boost' then 250
    when 'plus' then 550
    when 'power' then 1200
    else credits
  end,
  updated_at = now()
where id in ('boost', 'plus', 'power');
update public.credit_packs set credits_bdt = credits;

-- How long a new order's credits last. Orders prepared before this migration
-- were offered never-expiring credits and keep them (NULL).
alter table public.credit_pack_orders add column credits_valid_for interval;
alter table public.credit_pack_orders alter column credits_valid_for set default interval '30 days';

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Lots
-- ─────────────────────────────────────────────────────────────────────────────

create table public.credit_pack_lots (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  payment_intent_id text,
  granted_credits double precision not null check (granted_credits >= 0),
  remaining_credits double precision not null check (remaining_credits >= 0),
  -- NULL never expires: balances from before the 30-day policy.
  expires_at timestamptz,
  expired_at timestamptz,
  expired_credits double precision not null default 0 check (expired_credits >= 0),
  created_at timestamptz not null default now()
);
create unique index credit_pack_lots_payment_idx on public.credit_pack_lots(payment_intent_id)
  where payment_intent_id is not null;
create index credit_pack_lots_spend_idx on public.credit_pack_lots(user_id, expires_at, id)
  where remaining_credits > 0;
create index credit_pack_lots_due_idx on public.credit_pack_lots(expires_at)
  where remaining_credits > 0 and expires_at is not null;

-- Opening balances keep their original promise.
insert into public.credit_pack_lots(user_id, granted_credits, remaining_credits, expires_at)
select user_id, available_credits, available_credits, null
from public.credit_pack_balances where available_credits > 0;

-- Keeps the lots summing to the balance. Runs after the debt-repayment trigger,
-- so a purchase's lot holds only what was left after repaying debt.
create function public.credit_pack_sync_lots() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_delta float8;
  v_reason text := coalesce(nullif(current_setting('meeting_flow.credit_reason', true), ''), 'usage_or_adjustment');
  v_payment text := nullif(current_setting('meeting_flow.credit_payment', true), '');
  v_valid interval;
  v_lot public.credit_pack_lots;
  v_take float8;
begin
  v_delta := new.available_credits - case when tg_op = 'INSERT' then 0 else old.available_credits end;
  -- The expiry sweep updates its own lot.
  if v_delta = 0 or v_reason = 'expiry' then return null; end if;

  if v_delta < 0 then
    -- A refunded or disputed purchase loses its own credits first. Otherwise
    -- soonest-expiring first; expired-but-unswept lots sort first of all.
    for v_lot in select * from public.credit_pack_lots
      where user_id = new.user_id and remaining_credits > 0
      order by coalesce(payment_intent_id = v_payment, false) desc, expires_at asc nulls last, id for update
    loop
      v_take := least(-v_delta, v_lot.remaining_credits);
      update public.credit_pack_lots set remaining_credits = remaining_credits - v_take where id = v_lot.id;
      v_delta := v_delta + v_take;
      exit when v_delta >= 0;
    end loop;
    return null;
  end if;

  if v_reason = 'purchase' and v_payment is not null then
    -- Checkout and quick top-up record their order; a purchase without one
    -- came through the frozen legacy catalogue and was sold as never-expiring.
    select o.credits_valid_for into v_valid from public.credit_pack_orders o where o.payment_intent_id = v_payment;
    insert into public.credit_pack_lots(user_id, payment_intent_id, granted_credits, remaining_credits, expires_at)
    values (new.user_id, v_payment, v_delta, v_delta, now() + v_valid);
    return null;
  end if;

  -- A restored dispute returns credits to the purchase they came from. If that
  -- lot has already expired, the next sweep removes them again.
  if v_payment is not null then
    update public.credit_pack_lots set remaining_credits = remaining_credits + v_delta
    where user_id = new.user_id and payment_intent_id = v_payment;
    if found then return null; end if;
  end if;

  -- A usage refund returns to the soonest-expiring live lot: the one the
  -- reservation was drawn from. It must never turn into never-expiring credit.
  select * into v_lot from public.credit_pack_lots
  where user_id = new.user_id and (expires_at is null or expires_at > now())
  order by expires_at asc nulls last, id limit 1 for update;
  if not found then
    -- Everything it could have come from has expired: the sweep takes it back.
    select * into v_lot from public.credit_pack_lots where user_id = new.user_id
    order by expires_at desc nulls first, id desc limit 1 for update;
  end if;
  if found then
    update public.credit_pack_lots set remaining_credits = remaining_credits + v_delta where id = v_lot.id;
  else
    insert into public.credit_pack_lots(user_id, granted_credits, remaining_credits, expires_at)
    values (new.user_id, v_delta, v_delta, null);
  end if;
  return null;
end $$;

create trigger credit_pack_sync_lots after insert or update on public.credit_pack_balances
for each row execute function public.credit_pack_sync_lots();

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Expiry
-- ─────────────────────────────────────────────────────────────────────────────

-- Wallet before lot, the same lock order as every spend path.
create function public.expire_credit_pack_lots(p_user_id uuid default null) returns integer
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_due record;
  v_lot public.credit_pack_lots;
  v_available float8;
  v_count integer := 0;
begin
  for v_due in select id, user_id from public.credit_pack_lots
    where remaining_credits > 0 and expires_at <= now() and (p_user_id is null or user_id = p_user_id)
    order by expires_at, id limit 1000
  loop
    select available_credits into v_available from public.credit_pack_balances where user_id = v_due.user_id for update;
    select * into v_lot from public.credit_pack_lots where id = v_due.id for update;
    if v_lot.remaining_credits <= 0 then continue; end if;
    perform set_config('meeting_flow.credit_reason', 'expiry', true);
    perform set_config('meeting_flow.credit_payment', coalesce(v_lot.payment_intent_id, ''), true);
    update public.credit_pack_balances
      set available_credits = greatest(0, available_credits - v_lot.remaining_credits), updated_at = now()
    where user_id = v_lot.user_id;
    perform set_config('meeting_flow.credit_reason', '', true);
    perform set_config('meeting_flow.credit_payment', '', true);
    update public.credit_pack_lots set
      expired_credits = expired_credits + least(remaining_credits, coalesce(v_available, 0)),
      remaining_credits = 0, expired_at = now()
    where id = v_lot.id;
    v_count := v_count + 1;
  end loop;
  return v_count;
end $$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. Subscriber-only purchase
-- ─────────────────────────────────────────────────────────────────────────────

create function public.can_buy_credit_packs(p_user_id uuid) returns boolean
language sql stable security definer set search_path = public, pg_temp as $$
  select coalesce((select e.plan_id <> 'free' from public.billing_entitlement(p_user_id) e), false);
$$;

-- Unchanged apart from refusing a new order without a paid plan. A replayed
-- order keeps the contract it was prepared under.
create or replace function public.prepare_credit_pack_order(p_user_id uuid,p_order_id uuid,p_pack_id text,p_source text,
 p_expected_amount integer,p_expected_credits integer,p_customer_id text default null,
 p_payment_method_id text default null,p_card_brand text default null,p_card_last4 text default null)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare o public.credit_pack_orders; p public.credit_packs;
begin
 if p_source not in ('checkout','quick_top_up') or p_source is null or p_order_id is null or p_user_id is null then raise exception 'Invalid purchase'; end if;
 perform pg_advisory_xact_lock(hashtextextended('pack-order:'||p_order_id,0));
 select * into o from public.credit_pack_orders where id=p_order_id;
 if found then
  if o.user_id<>p_user_id or o.pack_id<>p_pack_id or o.source<>p_source then raise exception 'Purchase ownership mismatch'; end if;
  return to_jsonb(o);
 end if;
 if not public.can_buy_credit_packs(p_user_id) then
  raise exception 'Credit Boost packs are available on paid plans.' using errcode='MF402';
 end if;
 select * into strict p from public.credit_packs where id=p_pack_id and is_active for share;
 if p_expected_amount is null or p_expected_credits is null or p.price_usd_cents<>p_expected_amount or p.credits<>p_expected_credits then raise exception 'Credit pack changed. Review the new offer.' using errcode='22023'; end if;
 if p_source='quick_top_up' and (coalesce(p_customer_id,'')='' or coalesce(p_payment_method_id,'')='' or coalesce(p_card_last4,'')='') then raise exception 'Missing saved card'; end if;
 insert into public.credit_pack_orders(id,user_id,pack_id,source,pack_name,credits,amount_cents,customer_id,payment_method_id,card_brand,card_last4)
 values(p_order_id,p_user_id,p_pack_id,p_source,p.name,p.credits,p.price_usd_cents,p_customer_id,p_payment_method_id,p_card_brand,p_card_last4) returning * into o;
 return to_jsonb(o);
end $$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. Client status: usable pack credits, next expiry, and whether packs are on sale
-- ─────────────────────────────────────────────────────────────────────────────

drop function if exists public.get_my_credit_status();
create function public.get_my_credit_status()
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
  is_exhausted boolean,
  pack_next_expiry timestamptz,
  pack_next_expiry_credits double precision,
  can_buy_packs boolean
)
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_user uuid := auth.uid();
  v_ent record;
  v_used double precision := 0;
  v_overdraft double precision := 0;
  v_pack double precision := 0;
  v_unswept double precision := 0;
  v_remaining double precision;
  v_next_expiry timestamptz;
  v_next_credits double precision;
begin
  if v_user is null then raise exception 'not authenticated' using errcode = '42501'; end if;
  select * into v_ent from public.billing_entitlement(v_user);
  select coalesce(sum(us.total_credits), 0), coalesce(sum(us.overdraft_credits), 0) into v_used, v_overdraft
    from public.usage_summaries us
    where us.user_id = v_user and us.period_start >= v_ent.period_start and us.period_start < v_ent.period_end;
  select coalesce(b.available_credits, 0) into v_pack from public.credit_pack_balances b where b.user_id = v_user;
  -- Expired lots the sweep has not reached yet are already gone to the user.
  select coalesce(sum(l.remaining_credits), 0) into v_unswept from public.credit_pack_lots l
    where l.user_id = v_user and l.remaining_credits > 0 and l.expires_at <= now();
  v_pack := greatest(0, coalesce(v_pack, 0) - v_unswept);
  select min(l.expires_at) into v_next_expiry from public.credit_pack_lots l
    where l.user_id = v_user and l.remaining_credits > 0 and l.expires_at > now();
  select sum(l.remaining_credits) into v_next_credits from public.credit_pack_lots l
    where l.user_id = v_user and l.remaining_credits > 0 and l.expires_at = v_next_expiry;
  v_remaining := case when v_ent.credit_limit < 0 then null
                      else greatest(0, v_ent.credit_limit - v_used) end;
  return query select
    v_ent.plan_id, v_ent.subscription_status, v_ent.in_payment_grace, v_ent.grace_ends_at,
    v_ent.period_start, v_ent.period_end, v_ent.credit_limit, v_used, v_remaining,
    v_pack, v_overdraft, v_ent.overdraft_limit,
    case when v_ent.credit_limit < 0 then null else v_remaining + v_pack end,
    v_ent.credit_limit >= 0 and v_remaining + v_pack <= 0,
    v_next_expiry, v_next_credits, v_ent.plan_id <> 'free';
end;
$$;

revoke all on function public.get_my_credit_status() from public, anon;
grant execute on function public.get_my_credit_status() to authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 6. Admin: which packs an account holds, newest first
-- ─────────────────────────────────────────────────────────────────────────────

-- Status is what support needs to answer "where did my credits go": still
-- usable, spent, expired, or taken back by a refund or dispute.
create function public.admin_user_credit_packs(p_user uuid)
returns table (
  lot_id bigint,
  pack_id text,
  pack_name text,
  amount_cents integer,
  purchased_at timestamptz,
  granted_credits double precision,
  remaining_credits double precision,
  expired_credits double precision,
  revoked_credits integer,
  expires_at timestamptz,
  status text
)
language plpgsql stable security definer set search_path = public, pg_temp as $$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  return query
  select l.id, p.pack_id, coalesce(cp.name, case when l.payment_intent_id is null then 'Earlier balance' else p.pack_id end),
    p.amount_cents, coalesce(p.created_at, l.created_at), l.granted_credits, l.remaining_credits,
    l.expired_credits, coalesce(p.credits_revoked, 0), l.expires_at,
    case
      when coalesce(p.credits_revoked, 0) > 0 and l.remaining_credits <= 0 then 'refunded'
      when l.expired_at is not null or (l.expires_at <= now() and l.remaining_credits > 0) then 'expired'
      when l.remaining_credits <= 0 then 'used'
      else 'active'
    end
  from public.credit_pack_lots l
  left join public.credit_pack_purchases p on p.stripe_payment_intent_id = l.payment_intent_id
  left join public.credit_packs cp on cp.id = p.pack_id
  where l.user_id = p_user
  order by l.id desc;
end $$;

-- ─────────────────────────────────────────────────────────────────────────────
-- 7. Permissions and schedule
-- ─────────────────────────────────────────────────────────────────────────────

alter table public.credit_pack_lots enable row level security;
revoke all on public.credit_pack_lots from public, anon, authenticated;
grant select, insert, update on public.credit_pack_lots to service_role;
grant usage on sequence public.credit_pack_lots_id_seq to service_role;

revoke all on function public.credit_pack_sync_lots() from public, anon, authenticated;
revoke all on function public.expire_credit_pack_lots(uuid) from public, anon, authenticated;
grant execute on function public.expire_credit_pack_lots(uuid) to service_role;
revoke all on function public.admin_user_credit_packs(uuid) from public, anon;
grant execute on function public.admin_user_credit_packs(uuid) to authenticated, service_role;
revoke all on function public.can_buy_credit_packs(uuid) from public, anon, authenticated;
grant execute on function public.can_buy_credit_packs(uuid) to service_role;
revoke all on function public.prepare_credit_pack_order(uuid,uuid,text,text,integer,integer,text,text,text,text) from public, anon, authenticated;
grant execute on function public.prepare_credit_pack_order(uuid,uuid,text,text,integer,integer,text,text,text,text) to service_role;

do $$ begin
  if exists(select 1 from pg_namespace where nspname = 'cron') then
    perform cron.schedule('meeting-flow-expire-credit-packs', '*/5 * * * *', 'select public.expire_credit_pack_lots()');
  end if;
end $$;

commit;
