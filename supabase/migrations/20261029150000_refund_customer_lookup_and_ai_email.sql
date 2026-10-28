-- Email refund requests, end to end in the admin panel:
--   1. find the customer by email or payment id (`admin_customer_lookup`),
--   2. paste their email; the `admin-refund-assist` edge function has Luna
--      (Haiku as fallback) detect the reason and draft an approve and a
--      decline reply,
--   3. the admin edits the draft, refunds or declines, and only then the reply
--      is sent.
-- The AI never moves money and never sends anything on its own.
begin;

alter table public.refund_requests
  add column if not exists customer_message text check (char_length(customer_message) <= 5000),
  -- {category, recommendation, reason, model, generated_at}
  add column if not exists ai jsonb,
  -- {approve: {subject, body}, decline: {subject, body}}
  add column if not exists email_drafts jsonb,
  add column if not exists email_kind text check (email_kind in ('approve', 'decline')),
  add column if not exists email_subject text check (char_length(email_subject) <= 200),
  add column if not exists email_body text check (char_length(email_body) <= 5000),
  add column if not exists email_status text check (email_status in ('sent', 'skipped_demo', 'failed')),
  add column if not exists email_id text,
  add column if not exists email_error text check (char_length(email_error) <= 300),
  add column if not exists email_sent_at timestamptz;

drop function if exists public.admin_find_payments(text);

/*
 * Everything an admin needs to answer a refund email, from one search: the
 * account (plan, status, this period's credits, pack balance, sign-ins, linked
 * accounts, earlier refunds) and its payments of the last 12 months, each with
 * its policy check. A payment id finds its account; an email finds the
 * account directly. Returns null when nothing matches.
 */
create function public.admin_customer_lookup(p_query text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_query text := btrim(coalesce(p_query, ''));
  v_user uuid;
  v_tx text;
  v_customer jsonb;
  v_payments jsonb;
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;

  if v_query ~ '^(in|pi)_[A-Za-z0-9]+$' then
    select c.transaction_id, c.user_id into v_tx, v_user from public.confirmed_purchases c where c.transaction_id = v_query;
    if v_tx is null then return null; end if;
  elsif position('@' in v_query) > 0 then
    select u.id into v_user from auth.users u where lower(u.email) = lower(v_query) limit 1;
    if v_user is null then return null; end if;
  else
    return null;
  end if;

  if v_user is not null then
    select jsonb_build_object(
      'id', u.id,
      'email', u.email,
      'full_name', p.full_name,
      'country', p.country_code,
      'created_at', u.created_at,
      'last_sign_in_at', u.last_sign_in_at,
      'email_confirmed', u.email_confirmed_at is not null,
      'suspended', coalesce(u.banned_until > now(), false),
      'plan_id', e.plan_id,
      'plan_name', coalesce(sp.name, e.plan_id),
      'status', us.status,
      'cancel_at_period_end', coalesce(us.cancel_at_period_end, false),
      'period_end', us.current_period_end,
      'credit_limit', e.credit_limit,
      'credits_used', (select round(coalesce(sum(l.credit_cost), 0)::numeric, 1) from public.usage_logs l
                       where l.user_id = u.id and l.created_at >= e.period_start),
      'pack_credits', round(coalesce(b.available_credits, 0)::numeric, 1),
      'paid_cents', (select coalesce(sum(c.amount_cents - c.refunded_cents), 0) from public.confirmed_purchases c where c.user_id = u.id),
      'refunds', (select count(*) from public.refund_requests r where r.user_id = u.id and r.status = 'refunded'),
      'linked_accounts', (select count(distinct other.user_id) from public.free_usage_admissions mine
                          join public.free_usage_admissions other on other.device_hash = mine.device_hash and other.user_id <> mine.user_id
                          where mine.user_id = u.id)
    ) into v_customer
    from auth.users u
    left join public.profiles p on p.id = u.id
    cross join lateral public.billing_entitlement(u.id) e
    left join public.subscription_plans sp on sp.id = e.plan_id
    left join lateral (
      select s.status, s.cancel_at_period_end, s.current_period_end from public.user_subscriptions s
      where s.user_id = u.id order by s.created_at desc limit 1
    ) us on true
    left join public.credit_pack_balances b on b.user_id = u.id
    where u.id = v_user;
  end if;

  select coalesce(jsonb_agg(public.admin_check_refund(t.transaction_id) order by t.occurred_at desc), '[]'::jsonb)
    into v_payments
  from (
    select c.transaction_id, c.occurred_at from public.confirmed_purchases c
    where (v_user is not null and c.user_id = v_user and c.occurred_at > now() - interval '12 months')
       or c.transaction_id = v_tx
    order by c.occurred_at desc
    limit 20
  ) t;

  return jsonb_build_object('customer', v_customer, 'payments', v_payments);
end;
$$;
revoke all on function public.admin_customer_lookup(text) from public, anon;
grant execute on function public.admin_customer_lookup(text) to authenticated;

/*
 * Opens (or reopens) the request an email is about and stores the message.
 * Service role only: the edge function calls it for a verified admin.
 */
create function public.open_refund_request(p_admin uuid, p_transaction_id text, p_message text)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_id uuid;
  v_eligibility jsonb;
  v_message text := nullif(left(btrim(coalesce(p_message, '')), 5000), '');
begin
  if p_admin is null or not public.is_admin(p_admin) then raise exception 'forbidden' using errcode = '42501'; end if;
  perform 1 from public.confirmed_purchases where transaction_id = p_transaction_id and user_id is not null;
  if not found then raise exception 'purchase_not_found' using errcode = 'P0002'; end if;

  select id into v_id from public.refund_requests
  where transaction_id = p_transaction_id and status in ('pending', 'processing', 'failed')
  for update;
  if v_id is not null then
    update public.refund_requests set customer_message = coalesce(v_message, customer_message), updated_at = now()
    where id = v_id;
    return v_id;
  end if;

  v_eligibility := public.refund_eligibility(p_transaction_id, 'other');
  insert into public.refund_requests (transaction_id, user_id, source, category, customer_message, rule, verdict, eligibility)
  select p_transaction_id, c.user_id, 'admin', 'other', v_message,
         v_eligibility->>'rule', v_eligibility->>'verdict', v_eligibility
  from public.confirmed_purchases c where c.transaction_id = p_transaction_id
  returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.open_refund_request(uuid, text, text) from public, anon, authenticated;
grant execute on function public.open_refund_request(uuid, text, text) to service_role;

-- The queue now carries the email request and the AI draft.
create or replace function public.admin_refund_queue(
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
           r.customer_message, r.ai, r.email_drafts, r.email_kind, r.email_subject, r.email_status,
           r.email_error, r.email_sent_at,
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
    'refunded_cents_30d', coalesce(sum(amount_cents) filter (where status = 'refunded' and decided_at > now() - interval '30 days'), 0),
    'unsent_emails', count(*) filter (where status in ('refunded', 'declined') and email_drafts is not null and email_status is distinct from 'sent' and email_status is distinct from 'skipped_demo')
  ) into v_counts
  from public.refund_requests
  where status in ('pending', 'processing', 'failed')
     or created_at > now() - interval '60 days';

  return jsonb_build_object('rows', v_rows, 'counts', v_counts);
end;
$$;

commit;
