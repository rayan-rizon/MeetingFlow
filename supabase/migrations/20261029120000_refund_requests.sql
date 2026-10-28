-- Refund requests, checked automatically against the published refund policy
-- (web/app/(site)/refunds/page.tsx) and refunded by an admin in one click.
--
-- A customer files a request from Dashboard → Billing, or an admin opens one
-- for any confirmed payment. `refund_eligibility()` turns every number in the
-- policy (48 hours, 7 days, 14 days, 5%, once per customer) into a check, so
-- the admin sees a verdict and the evidence for it instead of rebuilding it
-- from the usage log. Money only moves when an admin approves: the
-- `admin-refund` edge function claims the request here, refunds through
-- Stripe, and records the outcome. Stripe stays the source of truth: refunds
-- made in the Stripe dashboard reach `confirmed_purchases` through the webhook.
begin;

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. What each confirmed payment has had back, and what it was discounted
-- ─────────────────────────────────────────────────────────────────────────────

alter table public.confirmed_purchases
  add column if not exists discount_cents bigint not null default 0 check (discount_cents >= 0),
  add column if not exists refunded_cents bigint not null default 0 check (refunded_cents >= 0),
  add column if not exists refunded_at timestamptz;

-- The customer's own purchase list and the duplicate-charge check both read
-- one account's payments newest first.
create index if not exists confirmed_purchases_user_occurred_idx
  on public.confirmed_purchases (user_id, occurred_at desc);

-- Invoices now carry their discount, so "paid with a promo code" is a fact on
-- the payment rather than a guess from the redemption time. Otherwise the
-- function is unchanged.
create or replace function public.record_confirmed_purchase(p_purchase jsonb) returns void
language plpgsql security invoker set search_path=public,pg_catalog as $$
declare pref public.purchase_tracking_preferences; inserted integer;
begin
 insert into public.confirmed_purchases(transaction_id,user_id,product_id,purchase_type,amount_cents,currency,occurred_at,discount_cents)
 values(p_purchase->>'transaction_id',(p_purchase->>'user_id')::uuid,p_purchase->>'product_id',p_purchase->>'purchase_type',
 (p_purchase->>'amount_cents')::bigint,p_purchase->>'currency',(p_purchase->>'occurred_at')::timestamptz,
 greatest(0,coalesce((p_purchase->>'discount_cents')::bigint,0)))
 on conflict(transaction_id) do nothing;
 get diagnostics inserted = row_count;
 if inserted=0 then return; end if;
 select * into pref from public.purchase_tracking_preferences where user_id=(p_purchase->>'user_id')::uuid;
 -- Opting in later never exports historical purchases.
 if pref.updated_at > (p_purchase->>'occurred_at')::timestamptz then return; end if;
 if pref.analytics and pref.ga_client_id is not null then
 insert into public.purchase_event_outbox(transaction_id,destination,identifiers,consent_at)
 values(p_purchase->>'transaction_id','ga4',jsonb_build_object('client_id',pref.ga_client_id,'session_id',pref.ga_session_id),pref.updated_at);
 end if;
 if pref.marketing and pref.fbp is not null then
 insert into public.purchase_event_outbox(transaction_id,destination,identifiers,consent_at)
 values(p_purchase->>'transaction_id','meta',jsonb_build_object('fbp',pref.fbp,'fbc',pref.fbc),pref.updated_at);
 end if;
end $$;
revoke all on function public.record_confirmed_purchase(jsonb) from public,anon,authenticated;
grant execute on function public.record_confirmed_purchase(jsonb) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Requests
-- ─────────────────────────────────────────────────────────────────────────────

create table public.refund_requests (
  id uuid primary key default gen_random_uuid(),
  transaction_id text not null references public.confirmed_purchases(transaction_id),
  user_id uuid references auth.users(id) on delete set null,
  source text not null check (source in ('customer', 'admin')),
  category text not null check (category in ('changed_mind', 'not_working', 'duplicate', 'unauthorized', 'other')),
  reason text check (char_length(reason) <= 1000),
  status text not null default 'pending'
    check (status in ('pending', 'processing', 'refunded', 'declined', 'failed')),
  -- The policy rule and verdict when the request was filed. The queue
  -- re-runs the check live for open requests, because usage keeps moving.
  rule text not null,
  verdict text not null check (verdict in ('eligible', 'review', 'ineligible')),
  eligibility jsonb not null,
  amount_cents bigint check (amount_cents > 0),
  stripe_refund_id text unique,
  subscription_canceled boolean not null default false,
  error text check (char_length(error) <= 500),
  admin_note text check (char_length(admin_note) <= 1000),
  decided_by uuid references auth.users(id) on delete set null,
  decided_at timestamptz,
  claimed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

-- One open request per payment. A failed refund stays open so it can be retried.
create unique index refund_requests_one_open_idx on public.refund_requests (transaction_id)
  where status in ('pending', 'processing', 'failed');
create index refund_requests_queue_idx on public.refund_requests (status, created_at desc, id);
create index refund_requests_user_idx on public.refund_requests (user_id, created_at desc);

alter table public.refund_requests enable row level security;
revoke all on public.refund_requests from public, anon, authenticated;
grant select on public.refund_requests to authenticated;
grant all on public.refund_requests to service_role;
create policy refund_requests_owner_or_staff on public.refund_requests for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_staff()));

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. The automatic check
-- ─────────────────────────────────────────────────────────────────────────────

create function public.refund_check(p_key text, p_label text, p_status text, p_detail text)
returns jsonb language sql immutable set search_path = pg_catalog as $$
  select jsonb_build_object('key', p_key, 'label', p_label, 'status', p_status, 'detail', p_detail);
$$;
revoke all on function public.refund_check(text, text, text, text) from public, anon, authenticated;

/*
 * Applies the refund policy to one payment. Returns null for an unknown
 * transaction. Every check is a single indexed lookup, so the queue can run it
 * for each row it shows.
 *
 * "Customer" follows the policy's definition: the account plus every account
 * that shares a device with it (hashed device ids from the Free-tier guard).
 * A claimed fault, duplicate or unauthorised charge never auto-declines: the
 * policy promises a person looks at those, within 30 days.
 */
create function public.refund_eligibility(p_transaction_id text, p_category text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  c_usage_share constant numeric := 0.05;
  c_fault_window constant interval := interval '30 days';
  v_p public.confirmed_purchases;
  v_claim boolean := coalesce(p_category, '') in ('not_working', 'duplicate', 'unauthorized');
  v_refundable bigint;
  v_age interval;
  v_rule text;
  v_window interval;
  v_group uuid[];
  v_dup public.confirmed_purchases;
  v_plan_changed_at timestamptz;
  v_previous_plan text;
  v_earlier_paid boolean;
  v_allowance integer;
  v_used numeric := 0;
  v_promo boolean;
  v_prior integer;
  v_recent integer;
  v_outside integer;
  v_pack_credits integer;
  v_pack_revoked integer;
  v_lot public.credit_pack_lots;
  v_checks jsonb := '[]'::jsonb;
  v_fail jsonb;
  v_warn jsonb;
  v_verdict text;
  v_summary text;
begin
  select * into v_p from public.confirmed_purchases where transaction_id = p_transaction_id;
  if not found then return null; end if;

  v_refundable := greatest(0, v_p.amount_cents - v_p.refunded_cents);
  v_age := now() - v_p.occurred_at;

  -- The customer: this account and any account seen on the same device.
  v_group := array[v_p.user_id];
  if v_p.user_id is not null then
    select v_group || coalesce(array_agg(distinct other.user_id), '{}')
      into v_group
    from public.free_usage_admissions mine
    join public.free_usage_admissions other
      on other.device_hash = mine.device_hash and other.user_id <> mine.user_id
    where mine.user_id = v_p.user_id;
  end if;

  -- A second identical subscription charge within a day is a duplicate, which
  -- the policy always refunds in full.
  if v_p.purchase_type <> 'credit_pack' and v_p.user_id is not null then
    select * into v_dup from public.confirmed_purchases d
    where d.user_id = v_p.user_id
      and d.product_id = v_p.product_id
      and d.purchase_type = v_p.purchase_type
      and d.refunded_cents < d.amount_cents
      and d.occurred_at >= v_p.occurred_at - interval '24 hours'
      and (d.occurred_at, d.transaction_id) < (v_p.occurred_at, v_p.transaction_id)
    order by d.occurred_at desc
    limit 1;
  end if;

  if v_p.purchase_type = 'credit_pack' then
    v_rule := 'credit_pack';
    v_window := interval '14 days';
  elsif v_dup.transaction_id is not null then
    v_rule := 'duplicate';
    v_window := c_fault_window;
  elsif v_p.purchase_type = 'renewal' then
    v_rule := 'renewal';
    v_window := interval '7 days';
  else
    -- A first charge that is really an upgrade (or a return within a paid
    -- period) is not a new subscription: the policy makes it final once the
    -- higher allowance is used, with no cooling-off window.
    select us.previous_plan_id, us.plan_changed_at
      into v_previous_plan, v_plan_changed_at
    from public.user_subscriptions us
    where us.user_id = v_p.user_id
    order by us.created_at desc
    limit 1;
    select exists (
      select 1 from public.confirmed_purchases e
      where e.user_id = v_p.user_id
        and e.purchase_type in ('subscription', 'renewal')
        and e.transaction_id <> v_p.transaction_id
        and e.refunded_cents < e.amount_cents
        and e.occurred_at < v_p.occurred_at
        and e.occurred_at > v_p.occurred_at - interval '40 days'
    ) into v_earlier_paid;
    if v_earlier_paid
       or (coalesce(v_previous_plan, 'free') <> 'free'
           and abs(extract(epoch from (v_plan_changed_at - v_p.occurred_at))) < 3600) then
      v_rule := 'plan_change';
      v_window := null;
    else
      v_rule := 'new_subscription';
      v_window := interval '48 hours';
    end if;
  end if;

  -- Checks shared by every rule.
  if v_p.user_id is null then
    v_checks := v_checks || public.refund_check('account', 'Account', 'fail', 'The account was deleted. Refund from Stripe if it is owed.');
  end if;

  if v_refundable = 0 then
    v_checks := v_checks || public.refund_check('refundable', 'Already refunded', 'fail', 'This payment has been refunded in full.');
  elsif v_p.refunded_cents > 0 then
    v_checks := v_checks || public.refund_check('refundable', 'Already refunded', 'warn',
      format('%s of %s already refunded.', v_p.refunded_cents, v_p.amount_cents));
  end if;

  if v_window is not null then
    if v_age <= v_window then
      v_checks := v_checks || public.refund_check('window', 'Time since payment', 'pass',
        format('%s h of the %s h window.', floor(extract(epoch from v_age) / 3600), (extract(epoch from v_window) / 3600)::int));
    elsif v_claim and v_age <= c_fault_window then
      v_checks := v_checks || public.refund_check('window', 'Time since payment', 'warn',
        format('Outside the %s h window, inside the 30-day window for faults.', (extract(epoch from v_window) / 3600)::int));
    else
      v_checks := v_checks || public.refund_check('window', 'Time since payment', 'fail',
        format('%s days since payment; the window is %s h.', floor(extract(epoch from v_age) / 86400), (extract(epoch from v_window) / 3600)::int));
    end if;
  end if;

  if v_rule = 'duplicate' then
    v_checks := v_checks || public.refund_check('duplicate', 'Duplicate charge', 'pass',
      format('Same plan charged %s min earlier (%s).',
        floor(extract(epoch from (v_p.occurred_at - v_dup.occurred_at)) / 60), v_dup.transaction_id));
  end if;

  -- Subscription usage since the charge, against the plan's monthly allowance.
  if v_rule in ('new_subscription', 'renewal', 'plan_change') and v_p.user_id is not null then
    select sp.credit_limit into v_allowance from public.subscription_plans sp where sp.id = v_p.product_id;
    select coalesce(sum(l.credit_cost), 0) into v_used
    from public.usage_logs l
    where l.user_id = v_p.user_id and l.created_at >= v_p.occurred_at;

    if v_rule = 'plan_change' then
      v_checks := v_checks || public.refund_check('rule', 'Upgrade or return', 'warn',
        'An upgrade or a return within a paid period. The policy has no automatic refund for it.');
      v_checks := v_checks || public.refund_check('usage', 'Credits used since payment',
        case when v_used = 0 then 'pass' else 'fail' end,
        format('%s credits used since the charge.', round(v_used, 1)));
    elsif v_allowance is null or v_allowance < 0 then
      v_checks := v_checks || public.refund_check('usage', 'Credits used since payment', 'warn',
        format('%s credits used; the plan has no fixed allowance to measure 5%% against.', round(v_used, 1)));
    else
      v_checks := v_checks || public.refund_check('usage', 'Credits used since payment',
        case when v_used <= v_allowance * c_usage_share then 'pass' else 'fail' end,
        format('%s of %s credits (%s%%); the limit is 5%%.', round(v_used, 1), v_allowance,
          round(100 * v_used / greatest(v_allowance, 1), 1)));
    end if;
  end if;

  -- Promo codes make a payment final, unless we were at fault.
  if v_rule in ('new_subscription', 'plan_change') then
    select v_p.discount_cents > 0 or exists (
      select 1 from public.promo_redemptions pr
      where pr.user_id = v_p.user_id
        and pr.redeemed_at between v_p.occurred_at - interval '1 hour' and v_p.occurred_at + interval '1 hour'
    ) into v_promo;
    if v_promo then
      v_checks := v_checks || public.refund_check('promo', 'Promo code', case when v_claim then 'warn' else 'fail' end,
        'Paid with a promo code. Final unless we were at fault.');
    end if;
  elsif v_rule = 'renewal' and v_p.discount_cents > 0 then
    v_checks := v_checks || public.refund_check('promo', 'Discount', 'warn',
      'A discounted renewal (promo code or win-back offer).');
  end if;

  -- Once per customer: ever for a new subscription, per 12 months for renewals.
  if v_rule in ('new_subscription', 'renewal') then
    select count(*) into v_prior from public.refund_requests r
    where r.user_id = any(v_group)
      and r.status = 'refunded'
      and r.rule = v_rule
      and r.transaction_id <> v_p.transaction_id
      and (v_rule = 'new_subscription' or r.decided_at > now() - interval '12 months');
    v_checks := v_checks || public.refund_check('once', 'Once per customer',
      case when v_prior = 0 then 'pass' else 'fail' end,
      case when v_prior = 0 then 'No earlier refund of this kind.'
           when v_rule = 'new_subscription' then 'A new-subscription refund was already given to this customer.'
           else 'A renewal was already refunded in the last 12 months.' end);
  end if;

  -- Credit packs: refundable only while every credit is untouched.
  if v_rule = 'credit_pack' then
    select cp.credits_granted, coalesce(cp.credits_revoked, 0)
      into v_pack_credits, v_pack_revoked
    from public.credit_pack_purchases cp
    where cp.stripe_payment_intent_id = v_p.transaction_id
    limit 1;
    select * into v_lot from public.credit_pack_lots where payment_intent_id = v_p.transaction_id;

    if v_lot.id is null then
      v_checks := v_checks || public.refund_check('pack', 'Pack credits', 'warn',
        'No credit lot found for this payment. Check the wallet before refunding.');
    elsif v_lot.expired_at is not null then
      v_checks := v_checks || public.refund_check('pack', 'Pack credits', 'fail', 'The pack expired.');
    elsif v_pack_credits is not null and v_lot.granted_credits < v_pack_credits - 0.001 then
      v_checks := v_checks || public.refund_check('pack', 'Pack credits', 'fail',
        format('%s of %s credits repaid a meeting overdraft at purchase, which counts as use.',
          round((v_pack_credits - v_lot.granted_credits)::numeric, 1), v_pack_credits));
    elsif v_lot.remaining_credits < v_lot.granted_credits - 0.001 then
      v_checks := v_checks || public.refund_check('pack', 'Pack credits', 'fail',
        format('%s of %s credits spent.',
          round((v_lot.granted_credits - v_lot.remaining_credits)::numeric, 1), round(v_lot.granted_credits::numeric)));
    else
      v_checks := v_checks || public.refund_check('pack', 'Pack credits', 'pass',
        format('All %s credits unused.', round(v_lot.granted_credits::numeric)));
    end if;
    if v_pack_revoked > 0 then
      v_checks := v_checks || public.refund_check('reversed', 'Reversed', 'fail',
        'Credits were already taken back by a refund or dispute.');
    end if;
  end if;

  -- Abuse signals the policy names. They send a request to a person, never
  -- decline it on their own.
  if cardinality(v_group) > 1 then
    v_checks := v_checks || public.refund_check('linked', 'Shared device', 'warn',
      format('Shares a device with %s other account(s).', cardinality(v_group) - 1));
  end if;

  select count(*) into v_recent from public.refund_requests r
  where r.user_id = any(v_group)
    and r.status = 'refunded'
    and r.rule <> 'duplicate'
    and r.transaction_id <> v_p.transaction_id
    and r.decided_at > now() - interval '12 months';
  if v_recent > 0 and v_rule = 'credit_pack' then
    v_checks := v_checks || public.refund_check('repeat', 'Earlier refunds', 'warn',
      format('%s refund(s) in the last 12 months.', v_recent));
  end if;

  select count(*) into v_outside from public.confirmed_purchases c
  where c.user_id = any(v_group)
    and c.refunded_cents > 0
    and c.transaction_id <> v_p.transaction_id
    and not exists (
      select 1 from public.refund_requests r
      where r.transaction_id = c.transaction_id and r.status = 'refunded'
    );
  if v_outside > 0 then
    v_checks := v_checks || public.refund_check('outside', 'Refunds outside this queue', 'warn',
      format('%s earlier payment(s) refunded directly in Stripe. Check their reason.', v_outside));
  end if;

  if v_claim then
    v_checks := v_checks || public.refund_check('claim', 'Customer report',
      'warn', case p_category
        when 'not_working' then 'Reports a fault. Check the usage log and service health for that time.'
        when 'duplicate' then 'Reports a duplicate charge.'
        else 'Reports a charge they did not authorise.' end);
  end if;

  select c.value into v_fail from jsonb_array_elements(v_checks) c where c.value->>'status' = 'fail' limit 1;
  select c.value into v_warn from jsonb_array_elements(v_checks) c where c.value->>'status' = 'warn' limit 1;

  if v_fail is not null then
    v_verdict := case when v_claim and v_age <= c_fault_window and v_refundable > 0 and v_p.user_id is not null
                      then 'review' else 'ineligible' end;
    v_summary := v_fail->>'detail';
  elsif v_warn is not null then
    v_verdict := 'review';
    v_summary := v_warn->>'detail';
  else
    v_verdict := 'eligible';
    v_summary := case v_rule
      when 'new_subscription' then 'Meets the 48-hour new-subscription rule.'
      when 'renewal' then 'Meets the 7-day renewal rule.'
      when 'credit_pack' then 'Unused pack inside 14 days.'
      when 'duplicate' then 'Duplicate charge: always refunded in full.'
      else 'Meets the policy.' end;
  end if;

  return jsonb_build_object(
    'rule', v_rule,
    'verdict', v_verdict,
    'summary', v_summary,
    'amount_cents', v_p.amount_cents,
    'refunded_cents', v_p.refunded_cents,
    'refundable_cents', v_refundable,
    'suggested_cents', case when v_verdict = 'ineligible' then 0 else v_refundable end,
    'currency', v_p.currency,
    'credits_used', round(v_used, 1),
    'allowance', v_allowance,
    'hours_since', floor(extract(epoch from v_age) / 3600),
    'window_hours', (extract(epoch from v_window) / 3600)::int,
    -- The policy: a full refund of a subscription charge ends the subscription.
    'cancels_subscription', v_p.purchase_type in ('subscription', 'renewal'),
    'linked_accounts', cardinality(v_group) - 1,
    'checks', v_checks
  );
end;
$$;
revoke all on function public.refund_eligibility(text, text) from public, anon, authenticated;
grant execute on function public.refund_eligibility(text, text) to service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. Customer side
-- ─────────────────────────────────────────────────────────────────────────────

/* The caller's payments from the last 60 days, each with its latest request. */
create function public.my_refund_overview()
returns jsonb
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select coalesce(jsonb_agg(row_to_json(t) order by t.occurred_at desc), '[]'::jsonb)
  from (
    select c.transaction_id,
           coalesce(sp.name, pk.name, c.product_id) as product_name,
           c.purchase_type, c.amount_cents, c.currency, c.occurred_at, c.refunded_cents,
           r.status as request_status, r.created_at as requested_at,
           r.amount_cents as request_amount_cents, r.decided_at
    from public.confirmed_purchases c
    left join public.subscription_plans sp on c.purchase_type <> 'credit_pack' and sp.id = c.product_id
    left join public.credit_packs pk on c.purchase_type = 'credit_pack' and pk.id = c.product_id
    left join lateral (
      select rr.status, rr.created_at, rr.amount_cents, rr.decided_at
      from public.refund_requests rr
      where rr.transaction_id = c.transaction_id
      order by rr.created_at desc
      limit 1
    ) r on true
    where c.user_id = auth.uid()
      and c.occurred_at > now() - interval '60 days'
    order by c.occurred_at desc
    limit 20
  ) t;
$$;
revoke all on function public.my_refund_overview() from public, anon;
grant execute on function public.my_refund_overview() to authenticated;

create function public.request_refund(p_transaction_id text, p_category text, p_reason text default null)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_uid uuid := auth.uid();
  v_p public.confirmed_purchases;
  v_existing public.refund_requests;
  v_eligibility jsonb;
  v_reason text := nullif(left(btrim(coalesce(p_reason, '')), 1000), '');
  v_id uuid;
begin
  if v_uid is null then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_category is null or p_category not in ('changed_mind', 'not_working', 'duplicate', 'unauthorized', 'other') then
    raise exception 'invalid_category' using errcode = '22023';
  end if;

  select * into v_p from public.confirmed_purchases
  where transaction_id = p_transaction_id and user_id = v_uid;
  if not found then raise exception 'purchase_not_found' using errcode = 'P0002'; end if;
  if v_p.occurred_at < now() - interval '60 days' then
    raise exception 'request_window_closed' using errcode = '22023';
  end if;

  select * into v_existing from public.refund_requests
  where transaction_id = p_transaction_id and status in ('pending', 'processing', 'failed');
  if found then
    return jsonb_build_object('id', v_existing.id, 'status', v_existing.status, 'existing', true);
  end if;
  if v_p.refunded_cents >= v_p.amount_cents then
    raise exception 'already_refunded' using errcode = '22023';
  end if;

  if public.throttle_user_action(v_uid, 'refund_request', 30) > 0 then
    raise exception 'throttled' using errcode = '54000';
  end if;
  if (select count(*) from public.refund_requests
      where user_id = v_uid and created_at > now() - interval '30 days') >= 5 then
    raise exception 'too_many_requests' using errcode = '54000';
  end if;

  v_eligibility := public.refund_eligibility(p_transaction_id, p_category);
  begin
    insert into public.refund_requests (transaction_id, user_id, source, category, reason, rule, verdict, eligibility)
    values (p_transaction_id, v_uid, 'customer', p_category, v_reason,
            v_eligibility->>'rule', v_eligibility->>'verdict', v_eligibility)
    returning id into v_id;
  exception when unique_violation then
    -- Two tabs submitting at once: the other one won.
    select id into v_id from public.refund_requests
    where transaction_id = p_transaction_id and status in ('pending', 'processing', 'failed');
    return jsonb_build_object('id', v_id, 'status', 'pending', 'existing', true);
  end;
  return jsonb_build_object('id', v_id, 'status', 'pending', 'existing', false);
end;
$$;
revoke all on function public.request_refund(text, text, text) from public, anon;
grant execute on function public.request_refund(text, text, text) to authenticated;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. Admin side
-- ─────────────────────────────────────────────────────────────────────────────

/*
 * One page of the queue plus its counts. Open requests are re-checked live,
 * closed ones show the check as it was. Keyset-paged on created_at, so the
 * cost of a page does not grow with the history.
 */
create function public.admin_refund_queue(
  p_view text default 'open',
  p_limit integer default 50,
  p_before timestamptz default null
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_statuses text[];
  v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
  v_rows jsonb;
  v_counts jsonb;
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;

  v_statuses := case p_view
    when 'refunded' then array['refunded']
    when 'declined' then array['declined']
    else array['pending', 'processing', 'failed'] end;

  select coalesce(jsonb_agg(row_to_json(t) order by t.created_at desc), '[]'::jsonb) into v_rows
  from (
    select r.id, r.transaction_id, r.user_id, u.email, r.source, r.category, r.reason, r.status,
           r.amount_cents, r.stripe_refund_id, r.subscription_canceled, r.error, r.admin_note,
           r.decided_at, r.created_at, r.verdict as filed_verdict,
           c.product_id, coalesce(sp.name, pk.name, c.product_id) as product_name,
           c.purchase_type, c.amount_cents as paid_cents, c.currency, c.occurred_at, c.refunded_cents,
           case when r.status in ('pending', 'failed')
                then public.refund_eligibility(r.transaction_id, r.category)
                else r.eligibility end as eligibility
    from public.refund_requests r
    join public.confirmed_purchases c on c.transaction_id = r.transaction_id
    left join auth.users u on u.id = r.user_id
    left join public.subscription_plans sp on c.purchase_type <> 'credit_pack' and sp.id = c.product_id
    left join public.credit_packs pk on c.purchase_type = 'credit_pack' and pk.id = c.product_id
    where r.status = any(v_statuses)
      and (p_before is null or r.created_at < p_before)
    order by r.created_at desc
    limit v_limit
  ) t;

  select jsonb_build_object(
    'pending', count(*) filter (where status = 'pending'),
    'processing', count(*) filter (where status = 'processing'),
    'failed', count(*) filter (where status = 'failed'),
    'refunded_30d', count(*) filter (where status = 'refunded' and decided_at > now() - interval '30 days'),
    'declined_30d', count(*) filter (where status = 'declined' and decided_at > now() - interval '30 days'),
    'refunded_cents_30d', coalesce(sum(amount_cents) filter (where status = 'refunded' and decided_at > now() - interval '30 days'), 0)
  ) into v_counts
  from public.refund_requests
  where status in ('pending', 'processing', 'failed')
     or created_at > now() - interval '60 days';

  return jsonb_build_object('rows', v_rows, 'counts', v_counts);
end;
$$;
revoke all on function public.admin_refund_queue(text, integer, timestamptz) from public, anon;
grant execute on function public.admin_refund_queue(text, integer, timestamptz) to authenticated;

/* The check for any payment, for a request that came in by email. */
create function public.admin_check_refund(p_transaction_id text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_result jsonb;
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  select jsonb_build_object(
    'transaction_id', c.transaction_id, 'user_id', c.user_id, 'email', u.email,
    'product_name', coalesce(sp.name, pk.name, c.product_id), 'purchase_type', c.purchase_type,
    'paid_cents', c.amount_cents, 'currency', c.currency, 'occurred_at', c.occurred_at,
    'refunded_cents', c.refunded_cents,
    'open_request', (select r.id from public.refund_requests r
                     where r.transaction_id = c.transaction_id and r.status in ('pending', 'processing', 'failed')),
    'eligibility', public.refund_eligibility(c.transaction_id, null)
  ) into v_result
  from public.confirmed_purchases c
  left join auth.users u on u.id = c.user_id
  left join public.subscription_plans sp on c.purchase_type <> 'credit_pack' and sp.id = c.product_id
  left join public.credit_packs pk on c.purchase_type = 'credit_pack' and pk.id = c.product_id
  where c.transaction_id = p_transaction_id;
  return v_result;
end;
$$;
revoke all on function public.admin_check_refund(text) from public, anon;
grant execute on function public.admin_check_refund(text) to authenticated;

create function public.admin_decline_refund(p_request uuid, p_note text default null)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  update public.refund_requests
  set status = 'declined', decided_by = auth.uid(), decided_at = now(), updated_at = now(),
      admin_note = coalesce(nullif(left(btrim(coalesce(p_note, '')), 1000), ''), admin_note)
  where id = p_request and status in ('pending', 'failed');
  return found;
end;
$$;
revoke all on function public.admin_decline_refund(uuid, text) from public, anon;
grant execute on function public.admin_decline_refund(uuid, text) to authenticated;

/*
 * Step 1 of an approved refund, called by the admin-refund edge function with
 * the verified admin's id. Locks the request so a double click or a second
 * admin cannot refund twice, and opens a request on the spot when the admin
 * refunds a payment nobody filed one for.
 *
 * A claim left in `processing` by a crashed call can be retaken after two
 * minutes, with the same amount, so Stripe's idempotency key replays the
 * original refund instead of issuing a second one.
 */
create function public.claim_refund(
  p_admin uuid,
  p_request uuid,
  p_transaction_id text,
  p_amount_cents bigint,
  p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_r public.refund_requests;
  v_p public.confirmed_purchases;
  v_eligibility jsonb;
  v_amount bigint := p_amount_cents;
begin
  if p_admin is null or not public.is_admin(p_admin) then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if p_request is not null then
    select * into v_r from public.refund_requests where id = p_request for update;
    if not found then raise exception 'request_not_found' using errcode = 'P0002'; end if;
  else
    select * into v_r from public.refund_requests
    where transaction_id = p_transaction_id and status in ('pending', 'processing', 'failed')
    for update;
    if not found then
      perform 1 from public.confirmed_purchases where transaction_id = p_transaction_id;
      if not found then raise exception 'purchase_not_found' using errcode = 'P0002'; end if;
      v_eligibility := public.refund_eligibility(p_transaction_id, 'other');
      insert into public.refund_requests (transaction_id, user_id, source, category, rule, verdict, eligibility)
      select p_transaction_id, c.user_id, 'admin', 'other',
             v_eligibility->>'rule', v_eligibility->>'verdict', v_eligibility
      from public.confirmed_purchases c where c.transaction_id = p_transaction_id
      returning * into v_r;
    end if;
  end if;

  if v_r.status = 'processing' then
    if v_r.claimed_at > now() - interval '2 minutes' then
      raise exception 'refund_in_progress' using errcode = '55P03';
    end if;
    v_amount := v_r.amount_cents;
  elsif v_r.status not in ('pending', 'failed') then
    raise exception 'request_closed' using errcode = '22023';
  end if;

  select * into v_p from public.confirmed_purchases where transaction_id = v_r.transaction_id for update;
  if v_p.user_id is null then raise exception 'account_deleted' using errcode = '22023'; end if;
  if v_amount is null or v_amount <= 0 or v_amount > v_p.amount_cents - v_p.refunded_cents then
    raise exception 'invalid_amount' using errcode = '22023';
  end if;

  update public.refund_requests
  set status = 'processing', amount_cents = v_amount, claimed_at = now(), decided_by = p_admin,
      error = null, updated_at = now(),
      admin_note = coalesce(nullif(left(btrim(coalesce(p_note, '')), 1000), ''), admin_note)
  where id = v_r.id;

  return jsonb_build_object(
    'id', v_r.id,
    'transaction_id', v_p.transaction_id,
    'user_id', v_p.user_id,
    'amount_cents', v_amount,
    'currency', v_p.currency,
    'purchase_type', v_p.purchase_type,
    'rule', v_r.rule,
    'full', v_amount = v_p.amount_cents - v_p.refunded_cents
  );
end;
$$;
revoke all on function public.claim_refund(uuid, uuid, text, bigint, text) from public, anon, authenticated;
grant execute on function public.claim_refund(uuid, uuid, text, bigint, text) to service_role;

/* Step 2: what Stripe said. `p_charge_refunded_cents` is the charge's total. */
create function public.complete_refund(
  p_request uuid,
  p_ok boolean,
  p_stripe_refund_id text default null,
  p_charge_refunded_cents bigint default null,
  p_subscription_canceled boolean default false,
  p_error text default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_transaction text;
begin
  update public.refund_requests
  set status = case when p_ok then 'refunded' else 'failed' end,
      stripe_refund_id = coalesce(p_stripe_refund_id, stripe_refund_id),
      subscription_canceled = subscription_canceled or coalesce(p_subscription_canceled, false),
      error = case when p_ok then null else left(coalesce(p_error, 'Stripe did not confirm the refund.'), 500) end,
      decided_at = case when p_ok then now() else decided_at end,
      updated_at = now()
  where id = p_request and status = 'processing'
  returning transaction_id into v_transaction;
  if not found then raise exception 'request_not_processing' using errcode = '55000'; end if;

  if p_ok and p_charge_refunded_cents is not null then
    update public.confirmed_purchases
    set refunded_cents = greatest(refunded_cents, least(amount_cents, p_charge_refunded_cents)),
        refunded_at = coalesce(refunded_at, now())
    where transaction_id = v_transaction;
  end if;
end;
$$;
revoke all on function public.complete_refund(uuid, boolean, text, bigint, boolean, text) from public, anon, authenticated;
grant execute on function public.complete_refund(uuid, boolean, text, bigint, boolean, text) to service_role;

/*
 * From the webhook's `charge.refunded`: keeps `refunded_cents` true for
 * refunds made anywhere, including the Stripe dashboard. A payment refunded
 * in full there closes its open request, so the queue never offers to refund
 * money that already went back. Returns whether the transaction is ours.
 */
create function public.record_purchase_refund(p_transaction_id text, p_charge_refunded_cents bigint)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_p public.confirmed_purchases;
begin
  update public.confirmed_purchases
  set refunded_cents = greatest(refunded_cents, least(amount_cents, greatest(0, p_charge_refunded_cents))),
      refunded_at = coalesce(refunded_at, now())
  where transaction_id = p_transaction_id
  returning * into v_p;
  if not found then return false; end if;

  if v_p.refunded_cents >= v_p.amount_cents then
    update public.refund_requests
    set status = 'refunded', decided_at = now(), updated_at = now(),
        admin_note = coalesce(admin_note, 'Refunded directly in Stripe.')
    where transaction_id = p_transaction_id and status in ('pending', 'failed');
  end if;
  return true;
end;
$$;
revoke all on function public.record_purchase_refund(text, bigint) from public, anon, authenticated;
grant execute on function public.record_purchase_refund(text, bigint) to service_role;

commit;
