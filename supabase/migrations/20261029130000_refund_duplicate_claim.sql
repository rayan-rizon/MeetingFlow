-- A charge the check itself confirms as a duplicate stays "meets policy" when
-- the customer also reports it as a duplicate. Before, the report added a
-- "customer report" warning that sent a policy-guaranteed refund to review.
-- Otherwise refund_eligibility is unchanged from 20261029120000.
begin;

create or replace function public.refund_eligibility(p_transaction_id text, p_category text default null)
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

  -- A duplicate the check itself confirmed needs no second opinion.
  if v_claim and not (v_rule = 'duplicate' and p_category = 'duplicate') then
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

commit;
