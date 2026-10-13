-- Confirmed cash receipts, separate from list-price MRR. Only the verified
-- Stripe webhook may create records. Optional advertising exports need consent.
create table public.purchase_tracking_preferences (
 user_id uuid primary key references auth.users(id) on delete cascade,
 analytics boolean not null default false,
 marketing boolean not null default false,
 ga_client_id text,
 ga_session_id text,
 fbp text,
 fbc text,
 updated_at timestamptz not null default now(),
 check (ga_client_id is null or ga_client_id ~ '^[0-9]{1,20}\.[0-9]{1,20}$'),
 check (ga_session_id is null or ga_session_id ~ '^[0-9]{1,20}$'),
 check (fbp is null or fbp ~ '^fb\.[0-9]\.[0-9]{10,16}\.[0-9]{1,30}$'),
 check (fbc is null or fbc ~ '^fb\.[0-9]\.[0-9]{10,16}\.[A-Za-z0-9_-]{1,300}$')
);
alter table public.purchase_tracking_preferences enable row level security;
revoke all on public.purchase_tracking_preferences from public, anon, authenticated;
grant select on public.purchase_tracking_preferences to authenticated;
grant all on public.purchase_tracking_preferences to service_role;
create policy own_purchase_preferences on public.purchase_tracking_preferences for select to authenticated using ((select auth.uid())=user_id);

-- A controlled RPC stamps the consent time on the server and clears identifiers
-- when a category is withdrawn. Neither client-supplied user IDs nor timestamps.
create function public.set_purchase_tracking_preferences(p_analytics boolean, p_marketing boolean,
 p_ga_client_id text default null, p_ga_session_id text default null, p_fbp text default null, p_fbc text default null)
returns void language plpgsql security definer set search_path=public,pg_catalog as $$
begin
 if auth.uid() is null then raise exception 'forbidden' using errcode='42501'; end if;
 insert into public.purchase_tracking_preferences(user_id,analytics,marketing,ga_client_id,ga_session_id,fbp,fbc,updated_at)
 values(auth.uid(),coalesce(p_analytics,false),coalesce(p_marketing,false),
 case when p_analytics then p_ga_client_id end,case when p_analytics then p_ga_session_id end,
 case when p_marketing then p_fbp end,case when p_marketing then p_fbc end,now())
 on conflict(user_id) do update set analytics=excluded.analytics,marketing=excluded.marketing,
 ga_client_id=excluded.ga_client_id,ga_session_id=excluded.ga_session_id,fbp=excluded.fbp,fbc=excluded.fbc,updated_at=now();
end $$;
revoke all on function public.set_purchase_tracking_preferences(boolean,boolean,text,text,text,text) from public,anon;
grant execute on function public.set_purchase_tracking_preferences(boolean,boolean,text,text,text,text) to authenticated;

create table public.confirmed_purchases (
 transaction_id text primary key check(transaction_id ~ '^(in|pi)_[A-Za-z0-9]+$'),
 user_id uuid references auth.users(id) on delete set null,
 product_id text not null,
 purchase_type text not null check(purchase_type in ('subscription','renewal','credit_pack')),
 amount_cents bigint not null check(amount_cents>0),
 currency text not null check(currency in ('USD','BDT')),
 occurred_at timestamptz not null,
 recorded_at timestamptz not null default now()
);
create index confirmed_purchases_occurred_at on public.confirmed_purchases(occurred_at desc);
alter table public.confirmed_purchases enable row level security;
revoke all on public.confirmed_purchases from public,anon,authenticated;
grant select on public.confirmed_purchases to authenticated;
grant all on public.confirmed_purchases to service_role;
create policy staff_purchase_report on public.confirmed_purchases for select to authenticated using(public.is_staff());

create table public.purchase_event_outbox (
 transaction_id text references public.confirmed_purchases(transaction_id) on delete cascade,
 destination text check(destination in ('ga4','meta')),
 status text not null default 'pending' check(status in ('pending','sending','sent','suppressed','failed')),
 identifiers jsonb not null,
 consent_at timestamptz not null,
 attempts integer not null default 0,
 next_attempt_at timestamptz not null default now(),
 lease_token uuid,
 lease_until timestamptz,
 sent_at timestamptz,
 last_error text,
 primary key(transaction_id,destination)
);
alter table public.purchase_event_outbox enable row level security;
revoke all on public.purchase_event_outbox from public,anon,authenticated;
grant all on public.purchase_event_outbox to service_role;

create function public.record_confirmed_purchase(p_purchase jsonb) returns void
language plpgsql security invoker set search_path=public,pg_catalog as $$
declare pref public.purchase_tracking_preferences; inserted integer;
begin
 insert into public.confirmed_purchases(transaction_id,user_id,product_id,purchase_type,amount_cents,currency,occurred_at)
 values(p_purchase->>'transaction_id',(p_purchase->>'user_id')::uuid,p_purchase->>'product_id',p_purchase->>'purchase_type',
 (p_purchase->>'amount_cents')::bigint,p_purchase->>'currency',(p_purchase->>'occurred_at')::timestamptz)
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

create function public.claim_purchase_events() returns setof public.purchase_event_outbox
language sql security invoker set search_path=public,pg_catalog as $$
 with due as (
 select transaction_id,destination from public.purchase_event_outbox
 where (status='pending' and next_attempt_at<=now()) or (status='sending' and lease_until<now())
 order by next_attempt_at limit 10 for update skip locked
 ) update public.purchase_event_outbox o set status='sending',lease_token=gen_random_uuid(),lease_until=now()+interval '5 minutes',attempts=attempts+1
 from due where o.transaction_id=due.transaction_id and o.destination=due.destination returning o.*;
$$;
revoke all on function public.claim_purchase_events() from public,anon,authenticated;
grant execute on function public.claim_purchase_events() to service_role;

-- Existing internal scheduler credential; provider credentials remain separate.
select cron.schedule('meeting-flow-purchase-events','*/5 * * * *', $job$
 select net.http_post(
 url := 'https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/purchase-event-worker',
 headers := jsonb_build_object('Content-Type','application/json','x-worker-secret',
 (select decrypted_secret from vault.decrypted_secrets where name='lifecycle_email_worker_secret')),
 body := '{}'::jsonb, timeout_milliseconds := 120000);
$job$);
