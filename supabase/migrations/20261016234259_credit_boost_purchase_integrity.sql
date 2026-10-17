-- Prices and allowances are intentionally unchanged. Additive, DB-first rollout.
begin;

-- Frozen compatibility contract for sessions opened before this migration.
create table public.credit_pack_legacy_catalog (
  pack_id text not null references public.credit_packs(id), currency text not null,
  amount_cents integer not null, credits integer not null, primary key(pack_id,currency,amount_cents)
);
insert into public.credit_pack_legacy_catalog
select id,'USD',price_usd_cents,credits from public.credit_packs
union all select id,'BDT',price_bdt_cents,credits_bdt from public.credit_packs;

create table public.credit_pack_orders (
  id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  pack_id text not null references public.credit_packs(id),
  source text not null check(source in ('checkout','quick_top_up')),
  pack_name text not null, credits integer not null check(credits>0),
  amount_cents integer not null check(amount_cents>0), currency text not null default 'USD' check(currency='USD'),
  customer_id text, payment_method_id text, card_brand text, card_last4 text,
  created_at timestamptz not null default now(), expires_at timestamptz not null default now()+interval '10 minutes',
  dispatched_at timestamptz, canceled_at timestamptz, fulfilled_at timestamptz,
  payment_intent_id text unique, checkout_session_id text unique
);
create index credit_pack_orders_owner_pending_idx on public.credit_pack_orders(user_id,created_at)
  where dispatched_at is not null and canceled_at is null and fulfilled_at is null;

create function public.find_unsettled_credit_pack_attempt(p_user_id uuid) returns jsonb
language sql stable security definer set search_path=public,pg_temp as $$
 select to_jsonb(a) from public.quick_top_up_attempts a where a.user_id=p_user_id and
 (a.state='pending' or (a.state='succeeded' and not exists(select 1 from public.credit_pack_purchases p where p.stripe_payment_intent_id=a.payment_intent_id)))
 order by a.created_at limit 1;
$$;

create function public.prepare_credit_pack_order(p_user_id uuid,p_order_id uuid,p_pack_id text,p_source text,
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
 select * into strict p from public.credit_packs where id=p_pack_id and is_active for share;
 if p_expected_amount is null or p_expected_credits is null or p.price_usd_cents<>p_expected_amount or p.credits<>p_expected_credits then raise exception 'Credit pack changed. Review the new offer.' using errcode='22023'; end if;
 if p_source='quick_top_up' and (coalesce(p_customer_id,'')='' or coalesce(p_payment_method_id,'')='' or coalesce(p_card_last4,'')='') then raise exception 'Missing saved card'; end if;
 insert into public.credit_pack_orders(id,user_id,pack_id,source,pack_name,credits,amount_cents,customer_id,payment_method_id,card_brand,card_last4)
 values(p_order_id,p_user_id,p_pack_id,p_source,p.name,p.credits,p.price_usd_cents,p_customer_id,p_payment_method_id,p_card_brand,p_card_last4) returning * into o;
 return to_jsonb(o);
end $$;

-- Dispatch is claimed once. Replays observe status and never recreate a charge.
create function public.dispatch_credit_pack_order(p_user_id uuid,p_order_id uuid)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $$
declare o public.credit_pack_orders; a jsonb;
begin
 perform pg_advisory_xact_lock(hashtextextended(p_user_id::text||':quick-top-up',0));
 -- Another in-flight purchase must be resolved even after an app restart.
 if exists(select 1 from public.credit_pack_orders where user_id=p_user_id and source='quick_top_up'
  and id<>p_order_id and dispatched_at is not null and canceled_at is null and fulfilled_at is null) then return false; end if;
 if exists(select 1 from public.quick_top_up_attempts a where a.user_id=p_user_id and a.request_id<>p_order_id and
  (a.state='pending' or (a.state='succeeded' and not exists(select 1 from public.credit_pack_purchases p where p.stripe_payment_intent_id=a.payment_intent_id)))) then return false; end if;
 select * into strict o from public.credit_pack_orders where id=p_order_id and user_id=p_user_id for update;
 if o.source<>'quick_top_up' or o.dispatched_at is not null or o.canceled_at is not null or o.expires_at<=now() then return false; end if;
 a:=public.admit_quick_top_up(o.user_id,o.id,o.pack_id,o.amount_cents,o.customer_id,o.payment_method_id);
 if not coalesce((a->>'allowed')::boolean,false) then return false; end if;
 update public.credit_pack_orders set dispatched_at=now() where id=o.id;
 return true;
end $$;

-- Permanent refunds and provisional disputes are independent facts.
alter table public.credit_pack_reversals add column refund_share double precision not null default 0,
 add column dispute_active boolean not null default false, add column dispute_id text,
 add column dispute_status text, add column dispute_event_created bigint not null default 0,
 add column legacy_unclassified boolean not null default false;
-- Old rows conflated refunds with dispute holds. Preserve the effective hold
-- until Stripe's actual refunded amount classifies it; never guess a refund.
update public.credit_pack_reversals set legacy_unclassified=true;
alter table public.credit_pack_purchases add column reversal_debt double precision not null default 0 check(reversal_debt>=0);

-- All wallet writers (including provider refunds) share debt repayment and an
-- append-only history. Preserve the existing nonnegative available balance.
create table public.credit_pack_wallet_events (
 id bigint generated always as identity primary key,
 user_id uuid not null references auth.users(id) on delete cascade,
 available_delta double precision not null default 0, debt_delta double precision not null default 0,
 reason text not null, payment_intent_id text, created_at timestamptz not null default now()
);
create index credit_pack_wallet_events_owner_idx on public.credit_pack_wallet_events(user_id,created_at);
create function public.credit_pack_repay_debt() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare extra float8; paid float8; d public.credit_pack_purchases;
begin
 extra:=new.available_credits-case when tg_op='INSERT' then 0 else old.available_credits end;
 if extra>0 then
  -- BEFORE INSERT also runs before ON CONFLICT's UPDATE row lock. Acquire
  -- that wallet lock first, matching reversal and ordinary UPDATE writers.
  if tg_op='INSERT' then perform 1 from public.credit_pack_balances where user_id=new.user_id for update; end if;
  for d in select * from public.credit_pack_purchases where user_id=new.user_id and reversal_debt>0 order by created_at,id for update loop
   paid:=least(extra,d.reversal_debt);
   update public.credit_pack_purchases set reversal_debt=reversal_debt-paid where id=d.id;
   new.available_credits:=new.available_credits-paid; extra:=extra-paid;
   insert into public.credit_pack_wallet_events(user_id,debt_delta,reason,payment_intent_id)
    values(new.user_id,-paid,'reversal_debt_repaid',d.stripe_payment_intent_id);
   exit when extra<=0;
  end loop;
 end if;
 return new;
end $$;
create function public.credit_pack_record_balance() returns trigger
language plpgsql security definer set search_path=public,pg_temp as $$
declare delta float8;
begin
 delta:=new.available_credits-case when tg_op='INSERT' then 0 else old.available_credits end;
 if delta<>0 then insert into public.credit_pack_wallet_events(user_id,available_delta,reason,payment_intent_id)
 values(new.user_id,delta,coalesce(nullif(current_setting('meeting_flow.credit_reason',true),''),'usage_or_adjustment'),
 nullif(current_setting('meeting_flow.credit_payment',true),'')); end if;
 return new;
end $$;
-- A baseline makes the journal reconcilable without inventing historical usage.
insert into public.credit_pack_wallet_events(user_id,available_delta,reason)
 select user_id,available_credits,'opening_balance' from public.credit_pack_balances where available_credits<>0;
create trigger credit_pack_repay_debt before insert or update on public.credit_pack_balances for each row execute function public.credit_pack_repay_debt();
create trigger credit_pack_record_balance after insert or update on public.credit_pack_balances for each row execute function public.credit_pack_record_balance();

create or replace function public.fulfill_credit_pack_purchase(p_user_id uuid,p_pack_id text,p_checkout_session_id text,
 p_payment_intent_id text,p_currency text,p_amount_cents integer) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
declare v_credits integer; v_period timestamptz; v_repay float8:=0; v_revoked integer:=0; v_share float8:=0;
begin
 if coalesce(p_payment_intent_id,'')='' then raise exception 'Missing payment intent'; end if;
 perform pg_advisory_xact_lock(hashtextextended('pack-payment:'||p_payment_intent_id,0));
 if exists(select 1 from public.credit_pack_purchases where stripe_payment_intent_id=p_payment_intent_id) then return false; end if;
 select credits into v_credits from public.credit_pack_orders where payment_intent_id=p_payment_intent_id
  and user_id=p_user_id and pack_id=p_pack_id and amount_cents=p_amount_cents and currency=upper(p_currency);
 if not found then
  if exists(select 1 from public.credit_pack_orders where payment_intent_id=p_payment_intent_id) then raise exception 'Purchase contract mismatch'; end if;
  select credits into strict v_credits from public.credit_pack_legacy_catalog where pack_id=p_pack_id and currency=upper(p_currency) and amount_cents=p_amount_cents;
 end if;
 select refunded_share into v_share from public.credit_pack_reversals where payment_intent_id=p_payment_intent_id;
 v_revoked:=ceil(v_credits*coalesce(v_share,0))::integer;
 -- Same lock order as usage reservation: period, then wallet, then purchases.
 select e.period_start into v_period from public.billing_entitlement(p_user_id) e;
 perform 1 from public.usage_summaries where user_id=p_user_id and period_start=v_period for update;
 insert into public.credit_pack_balances(user_id,available_credits) values(p_user_id,0) on conflict do nothing;
 perform 1 from public.credit_pack_balances where user_id=p_user_id for update;
 insert into public.credit_pack_purchases(user_id,pack_id,stripe_checkout_session_id,stripe_payment_intent_id,currency,amount_cents,credits_granted,credits_revoked,revoked_at)
 values(p_user_id,p_pack_id,p_checkout_session_id,p_payment_intent_id,upper(p_currency),p_amount_cents,v_credits,v_revoked,case when v_revoked>0 then now() end)
 on conflict(stripe_checkout_session_id) do nothing;
 if not found then return false; end if;
 v_credits:=v_credits-v_revoked;
 select least(v_credits,overdraft_credits) into v_repay from public.usage_summaries where user_id=p_user_id and period_start=v_period;
 v_repay:=greatest(0,coalesce(v_repay,0));
 update public.usage_summaries set overdraft_credits=overdraft_credits-v_repay,updated_at=now() where user_id=p_user_id and period_start=v_period;
 perform set_config('meeting_flow.credit_reason','purchase',true); perform set_config('meeting_flow.credit_payment',p_payment_intent_id,true);
 update public.credit_pack_balances set available_credits=available_credits+v_credits-v_repay,updated_at=now() where user_id=p_user_id;
 perform set_config('meeting_flow.credit_reason','',true); perform set_config('meeting_flow.credit_payment','',true);
 return true;
end $$;

create function public.fulfill_credit_pack_order(p_order_id uuid,p_user_id uuid,p_checkout_session_id text,
 p_payment_intent_id text,p_currency text,p_amount_cents integer) returns boolean
language plpgsql security definer set search_path=public,pg_temp as $$
declare o public.credit_pack_orders; granted boolean;
begin
 select * into strict o from public.credit_pack_orders where id=p_order_id for update;
 if o.user_id<>p_user_id or o.amount_cents<>p_amount_cents or o.currency<>upper(p_currency)
  or (o.payment_intent_id is not null and o.payment_intent_id<>p_payment_intent_id)
  or (o.checkout_session_id is not null and o.checkout_session_id<>p_checkout_session_id)
  or (o.source='quick_top_up' and o.dispatched_at is null) then raise exception 'Purchase contract mismatch'; end if;
 update public.credit_pack_orders set payment_intent_id=p_payment_intent_id,checkout_session_id=p_checkout_session_id where id=o.id;
 granted:=public.fulfill_credit_pack_purchase(o.user_id,o.pack_id,p_checkout_session_id,p_payment_intent_id,p_currency,p_amount_cents);
 -- A duplicate is success only when it belongs to this exact purchase.
 if not exists(select 1 from public.credit_pack_purchases where stripe_payment_intent_id=p_payment_intent_id and user_id=o.user_id and pack_id=o.pack_id and credits_granted=o.credits) then raise exception 'Purchase grant mismatch'; end if;
 update public.credit_pack_orders set fulfilled_at=coalesce(fulfilled_at,now()) where id=o.id;
 return granted;
end $$;

-- Caller holds the payment advisory lock. Wallet before purchase row locks
-- avoids deadlocks with usage refunds and debt repayment.
create function public.apply_credit_pack_reversal(p_payment_intent_id text) returns integer
language plpgsql security definer set search_path=public,pg_temp as $$
declare p public.credit_pack_purchases; target integer; delta integer; available float8; removed float8; canceled_debt float8;
begin
 select * into p from public.credit_pack_purchases where stripe_payment_intent_id=p_payment_intent_id;
 if not found then return 0; end if;
 select available_credits into available from public.credit_pack_balances where user_id=p.user_id for update;
 select * into strict p from public.credit_pack_purchases where id=p.id for update;
 select ceil(p.credits_granted*refunded_share)::integer into target from public.credit_pack_reversals where payment_intent_id=p_payment_intent_id;
 delta:=coalesce(target,0)-p.credits_revoked;
 perform set_config('meeting_flow.credit_reason','payment_reversal',true); perform set_config('meeting_flow.credit_payment',p_payment_intent_id,true);
 if delta>0 then
  removed:=least(delta,coalesce(available,0));
  update public.credit_pack_balances set available_credits=available_credits-removed,updated_at=now() where user_id=p.user_id;
  update public.credit_pack_purchases set credits_revoked=target,reversal_debt=reversal_debt+delta-removed,revoked_at=now() where id=p.id;
  if delta>removed then insert into public.credit_pack_wallet_events(user_id,debt_delta,reason,payment_intent_id) values(p.user_id,delta-removed,'payment_reversal',p_payment_intent_id); end if;
 elsif delta<0 then
  canceled_debt:=least(-delta,p.reversal_debt);
  update public.credit_pack_purchases set credits_revoked=target,reversal_debt=reversal_debt-canceled_debt where id=p.id;
  if canceled_debt>0 then insert into public.credit_pack_wallet_events(user_id,debt_delta,reason,payment_intent_id) values(p.user_id,-canceled_debt,'dispute_restored',p_payment_intent_id); end if;
  update public.credit_pack_balances set available_credits=available_credits-delta-canceled_debt,updated_at=now() where user_id=p.user_id;
 end if;
 perform set_config('meeting_flow.credit_reason','',true); perform set_config('meeting_flow.credit_payment','',true);
 return delta;
end $$;

create or replace function public.revoke_credit_pack_purchase(p_payment_intent_id text,p_refunded_share double precision) returns integer
language plpgsql security definer set search_path=public,pg_temp as $$
begin
 if coalesce(p_payment_intent_id,'')='' then return 0; end if;
 if p_refunded_share is null or p_refunded_share<0 or p_refunded_share>1 or p_refunded_share='NaN'::float8 then raise exception 'Invalid refund share'; end if;
 perform pg_advisory_xact_lock(hashtextextended('pack-payment:'||p_payment_intent_id,0));
 insert into public.credit_pack_reversals(payment_intent_id,refunded_share,refund_share) values(p_payment_intent_id,p_refunded_share,p_refunded_share)
 on conflict(payment_intent_id) do update set refund_share=greatest(public.credit_pack_reversals.refund_share,excluded.refund_share),
 refunded_share=greatest(public.credit_pack_reversals.refund_share,excluded.refund_share,case when public.credit_pack_reversals.dispute_active then 1 else 0 end,
 case when public.credit_pack_reversals.legacy_unclassified then public.credit_pack_reversals.refunded_share else 0 end),updated_at=now();
 return public.apply_credit_pack_reversal(p_payment_intent_id);
end $$;

create function public.update_credit_pack_dispute(p_payment_intent_id text,p_dispute_id text,p_status text,p_event_created bigint,p_actual_refund_share double precision default null)
returns integer language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.credit_pack_reversals; active boolean;
begin
 if coalesce(p_payment_intent_id,'')='' or coalesce(p_dispute_id,'')='' or p_event_created is null or p_event_created<=0
  or p_status not in ('needs_response','under_review','warning_needs_response','warning_under_review','won','lost','warning_closed') then raise exception 'Invalid dispute'; end if;
 perform pg_advisory_xact_lock(hashtextextended('pack-payment:'||p_payment_intent_id,0));
 insert into public.credit_pack_reversals(payment_intent_id,refunded_share) values(p_payment_intent_id,0) on conflict do nothing;
 select * into strict r from public.credit_pack_reversals where payment_intent_id=p_payment_intent_id for update;
 if p_actual_refund_share is not null and (p_actual_refund_share<0 or p_actual_refund_share>1 or p_actual_refund_share='NaN'::float8) then raise exception 'Invalid actual refund share'; end if;
 if r.legacy_unclassified and p_actual_refund_share is null then raise exception 'Legacy reversal requires Stripe refund reconciliation'; end if;
 if r.dispute_id is not null and r.dispute_id<>p_dispute_id then raise exception 'Dispute identity mismatch'; end if;
 if p_event_created<r.dispute_event_created or (r.dispute_status in ('won','lost','warning_closed') and p_status not in ('won','lost','warning_closed')) then return 0; end if;
 active:=p_status not in ('won','warning_closed');
 if p_actual_refund_share is not null then r.refund_share:=greatest(r.refund_share,p_actual_refund_share); end if;
 update public.credit_pack_reversals set dispute_id=p_dispute_id,dispute_status=p_status,dispute_event_created=p_event_created,
 dispute_active=active,refund_share=r.refund_share,legacy_unclassified=false,
 refunded_share=greatest(r.refund_share,case when active then 1 else 0 end),updated_at=now() where payment_intent_id=p_payment_intent_id;
 return public.apply_credit_pack_reversal(p_payment_intent_id);
end $$;

alter table public.quick_top_up_attempts add column next_reconcile_at timestamptz not null default now()+interval '5 minutes',
 add column reconcile_error text;
create function public.claim_credit_pack_reconciliation() returns setof public.quick_top_up_attempts
language sql security definer set search_path=public,pg_temp as $$
 with due as (select a.user_id,a.request_id from public.quick_top_up_attempts a where a.next_reconcile_at<=now()
 and (a.state='pending' or (a.state='succeeded' and not exists(select 1 from public.credit_pack_purchases p where p.stripe_payment_intent_id=a.payment_intent_id)))
 order by a.next_reconcile_at limit 10 for update skip locked)
 update public.quick_top_up_attempts a set next_reconcile_at=now()+interval '5 minutes' from due where a.user_id=due.user_id and a.request_id=due.request_id returning a.*;
$$;

-- All new tables/RPCs are server-only; no client write or cross-account read.
do $$ declare t text; f record; begin
 foreach t in array array['credit_pack_legacy_catalog','credit_pack_orders','credit_pack_wallet_events'] loop
  execute format('alter table public.%I enable row level security',t);
  execute format('revoke all on public.%I from public,anon,authenticated',t);
  execute format('grant select,insert,update,delete on public.%I to service_role',t);
 end loop;
 for f in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in
 ('find_unsettled_credit_pack_attempt','prepare_credit_pack_order','dispatch_credit_pack_order','fulfill_credit_pack_purchase','fulfill_credit_pack_order','apply_credit_pack_reversal','revoke_credit_pack_purchase','update_credit_pack_dispute','claim_credit_pack_reconciliation','credit_pack_repay_debt','credit_pack_record_balance') loop
  execute format('revoke all on function %s from public,anon,authenticated',f.signature);
  execute format('grant execute on function %s to service_role',f.signature);
 end loop;
end $$;
grant usage on sequence public.credit_pack_wallet_events_id_seq to service_role;
revoke update,delete on public.credit_pack_wallet_events from service_role;

do $$ begin
 if exists(select 1 from pg_namespace where nspname='cron') then
  perform cron.schedule('meeting-flow-reconcile-credit-packs','*/5 * * * *',$job$
   select net.http_post(
    url:='https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/reconcile-credit-packs',
    headers:=jsonb_build_object('Content-Type','application/json','x-worker-secret',
     (select decrypted_secret from vault.decrypted_secrets where name='lifecycle_email_worker_secret')),
    body:='{}'::jsonb,timeout_milliseconds:=120000);
  $job$);
 end if;
end $$;
commit;
