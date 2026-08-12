-- Cost-based regional allowances, non-expiring credit packs, and operator
-- telemetry. One credit represents $0.001 of buffered provider cost.

alter table public.subscription_plans
  add column if not exists credit_limit_bdt integer;

update public.subscription_plans set
  credit_limit = case id
    when 'free' then 200 when 'starter' then 1600 when 'pro' then 3800
    when 'unlimited' then 5500 else credit_limit end,
  credit_limit_bdt = case id
    when 'free' then 200 when 'starter' then 650 when 'pro' then 1400
    when 'unlimited' then 3000 else coalesce(credit_limit_bdt, credit_limit) end;

create table if not exists public.credit_packs (
  id text primary key,
  name text not null,
  credits integer not null check (credits > 0),
  price_usd_cents integer not null check (price_usd_cents > 0),
  price_bdt_cents integer not null check (price_bdt_cents > 0),
  stripe_price_id_usd text,
  stripe_price_id_bdt text,
  is_active boolean not null default true,
  sort_order integer not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

insert into public.credit_packs
  (id, name, credits, price_usd_cents, price_bdt_cents, sort_order)
values
  ('boost', 'Boost', 400, 499, 19900, 10),
  ('plus', 'Plus', 1000, 999, 39900, 20),
  ('power', 'Power', 2400, 1999, 69900, 30)
on conflict (id) do update set
  name = excluded.name,
  credits = excluded.credits,
  price_usd_cents = excluded.price_usd_cents,
  price_bdt_cents = excluded.price_bdt_cents,
  sort_order = excluded.sort_order,
  updated_at = now();

-- BDT grants are deliberately smaller at the lower local price points. Keep
-- the globally priced pack sizes in the catalog and expose these local grants
-- through a separate column so checkout cannot trust a client-supplied number.
alter table public.credit_packs
  add column if not exists credits_bdt integer;
update public.credit_packs set credits_bdt = case id
  when 'boost' then 120 when 'plus' then 300 when 'power' then 650
  else greatest(1, round(credits * 0.3)::integer) end;
alter table public.credit_packs alter column credits_bdt set not null;

create table if not exists public.credit_pack_balances (
  user_id uuid primary key references auth.users(id) on delete cascade,
  available_credits double precision not null default 0 check (available_credits >= 0),
  updated_at timestamptz not null default now()
);

create table if not exists public.credit_pack_purchases (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  pack_id text not null references public.credit_packs(id),
  stripe_checkout_session_id text not null unique,
  stripe_payment_intent_id text,
  currency text not null check (currency in ('USD', 'BDT')),
  amount_cents integer not null check (amount_cents > 0),
  credits_granted integer not null check (credits_granted > 0),
  created_at timestamptz not null default now()
);

alter table public.credit_packs enable row level security;
alter table public.credit_pack_balances enable row level security;
alter table public.credit_pack_purchases enable row level security;

revoke all on public.credit_pack_balances, public.credit_pack_purchases from anon;

create policy "Anyone can view active credit packs" on public.credit_packs
  for select using (is_active or public.is_admin());
create policy "Users or staff can view pack balances" on public.credit_pack_balances
  for select to authenticated using ((select auth.uid()) = user_id or public.is_staff());
create policy "Users or staff can view pack purchases" on public.credit_pack_purchases
  for select to authenticated using ((select auth.uid()) = user_id or public.is_staff());
create policy "Admins manage credit packs" on public.credit_packs
  for all to authenticated using (public.is_admin()) with check (public.is_admin());

grant select on public.credit_packs, public.credit_pack_balances, public.credit_pack_purchases to authenticated;
grant select on public.credit_packs to anon;
grant all on public.credit_packs, public.credit_pack_balances, public.credit_pack_purchases to service_role;

create or replace function public.fulfill_credit_pack_purchase(
  p_user_id uuid, p_pack_id text, p_checkout_session_id text,
  p_payment_intent_id text, p_currency text, p_amount_cents integer
) returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_pack public.credit_packs%rowtype;
  v_credits integer;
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

  insert into public.credit_pack_balances (user_id, available_credits)
  values (p_user_id, v_credits)
  on conflict (user_id) do update set
    available_credits = public.credit_pack_balances.available_credits + excluded.available_credits,
    updated_at = now();
  return true;
end;
$$;

revoke all on function public.fulfill_credit_pack_purchase(uuid, text, text, text, text, integer) from public, anon, authenticated;
grant execute on function public.fulfill_credit_pack_purchase(uuid, text, text, text, text, integer) to service_role;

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
  if p_credits_cost is null or p_credits_cost <= 0 then raise exception 'p_credits_cost must be positive'; end if;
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

create or replace function public.refund_usage_credits_v2(p_user_id uuid, p_credits_cost double precision)
returns void language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_period_start timestamptz;
  v_current double precision := 0;
  v_limit integer := 200;
  v_pack_refund double precision := 0;
  v_currency text := 'USD';
begin
  if p_credits_cost is null or p_credits_cost <= 0 then return; end if;
  select coalesce(upper(p.currency), 'USD') into v_currency from public.profiles p where p.id = p_user_id;
  select coalesce(us.current_period_start, date_trunc('month', now())),
    case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
  into v_period_start, v_limit
  from public.user_subscriptions us join public.subscription_plans sp on sp.id = us.plan_id
  where us.user_id = p_user_id and us.status in ('active','trialing') order by us.created_at desc limit 1;
  v_period_start := coalesce(v_period_start, date_trunc('month', now()));
  v_limit := coalesce(v_limit, 200);
  select total_credits into v_current from public.usage_summaries
    where user_id = p_user_id and period_start = v_period_start for update;
  if v_limit >= 0 then v_pack_refund := least(p_credits_cost, greatest(0, coalesce(v_current, 0) - v_limit)); end if;
  update public.usage_summaries set total_credits = greatest(0, total_credits - p_credits_cost), updated_at = now()
    where user_id = p_user_id and period_start = v_period_start;
  if v_pack_refund > 0 then
    insert into public.credit_pack_balances(user_id, available_credits) values (p_user_id, v_pack_refund)
    on conflict (user_id) do update set available_credits = public.credit_pack_balances.available_credits + excluded.available_credits, updated_at = now();
  end if;
end;
$$;

create or replace function public.check_usage_limit_v2(p_user_id uuid)
returns table (allowed boolean, plan_id text, max_rpm integer, allowed_models jsonb, credits_used double precision, credit_limit integer)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_plan text := 'free'; v_period timestamptz; v_used double precision := 0;
  v_limit integer := 200; v_rpm integer := 8; v_models text[]; v_pack double precision := 0; v_currency text := 'USD';
begin
  select coalesce(upper(currency), 'USD') into v_currency from public.profiles where id = p_user_id;
  select us.plan_id, us.current_period_start into v_plan, v_period from public.user_subscriptions us
    where us.user_id = p_user_id and us.status in ('active','trialing') order by us.created_at desc limit 1;
  v_plan := coalesce(v_plan, 'free'); v_period := coalesce(v_period, date_trunc('month', now()));
  select sp.max_rpm, sp.allowed_models,
    case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
  into v_rpm, v_models, v_limit from public.subscription_plans sp where sp.id = v_plan;
  select coalesce(sum(total_credits), 0) into v_used from public.usage_summaries where user_id = p_user_id and period_start >= v_period;
  select coalesce(available_credits, 0) into v_pack from public.credit_pack_balances where user_id = p_user_id;
  return query select (v_limit < 0 or v_used < v_limit or v_pack > 0), v_plan, coalesce(v_rpm, 8),
    coalesce(array_to_json(v_models)::jsonb, '["gemini-2.5-flash-lite"]'::jsonb), v_used, coalesce(v_limit, 200);
end;
$$;

revoke all on function public.reserve_usage_credits_v2(uuid, double precision) from public, anon, authenticated;
revoke all on function public.refund_usage_credits_v2(uuid, double precision) from public, anon, authenticated;
revoke all on function public.check_usage_limit_v2(uuid) from public, anon, authenticated;
grant execute on function public.reserve_usage_credits_v2(uuid, double precision) to service_role;
grant execute on function public.refund_usage_credits_v2(uuid, double precision) to service_role;
grant execute on function public.check_usage_limit_v2(uuid) to service_role;

create table if not exists public.provider_health_events (
  id bigint generated always as identity primary key,
  component text not null check (component in ('ai-proxy','nova-stt','flux-relay','vision','stripe-webhook')),
  provider text not null,
  model text,
  status text not null check (status in ('ok','error')),
  latency_ms integer check (latency_ms is null or latency_ms >= 0),
  error_code text,
  created_at timestamptz not null default now()
);
create index if not exists provider_health_component_created_idx on public.provider_health_events(component, created_at desc);
alter table public.provider_health_events enable row level security;
revoke all on public.provider_health_events from anon, authenticated;
create policy "Staff can view provider health" on public.provider_health_events for select to authenticated using (public.is_staff());
grant all on public.provider_health_events to service_role;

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
      when l.ai_model = 'deepseek/deepseek-v4-flash-0731' then l.tokens_in*0.08/1000000 + l.tokens_out*0.252/1000000
      when l.ai_model = 'gemini-2.5-flash-lite' then l.tokens_in*0.10/1000000 + l.tokens_out*0.40/1000000
      when lower(coalesce(l.ai_model, '')) like '%luna%' then l.tokens_in*0.20/1000000 + l.tokens_out*1.20/1000000
      else coalesce(l.credit_cost,0)*0.001 end)::numeric,6)
  from public.usage_logs l where l.created_at >= now() - make_interval(days => least(greatest(p_days,1),365))
  group by 1,2 order by 8 desc;
end;
$$;

create or replace function public.admin_system_health()
returns table (component text, provider text, status text, success_rate numeric, p95_latency_ms integer, last_checked_at timestamptz, last_error_code text)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  return query
  with expected(component, provider) as (values
    ('database','Supabase'), ('ai-proxy','AI providers'), ('nova-stt','OpenRouter'),
    ('flux-relay','Deepgram'), ('vision','OpenAI'), ('stripe-webhook','Stripe')
  ), stats as (
    select e.component, max(e.provider) provider,
      count(*) events, count(*) filter (where e.status='ok') ok_events,
      percentile_disc(.95) within group (order by e.latency_ms) filter (where e.latency_ms is not null)::integer p95,
      max(e.created_at) checked_at,
      (array_agg(e.error_code order by e.created_at desc) filter (where e.error_code is not null))[1] error_code
    from public.provider_health_events e where e.created_at >= now()-interval '24 hours' group by e.component
  )
  select x.component, coalesce(s.provider,x.provider),
    case when x.component='database' then 'ok'
         when s.events is null then 'stale'
         when s.ok_events::numeric/greatest(s.events,1) >= .95 then 'ok' else 'degraded' end,
    case when x.component='database' then 100::numeric
         when s.events is null then 0::numeric
         else round(100*s.ok_events::numeric/greatest(s.events,1),1) end,
    s.p95, coalesce(s.checked_at, case when x.component='database' then now() end), s.error_code
  from expected x left join stats s using(component) order by x.component;
end;
$$;

revoke all on function public.admin_ai_usage_breakdown(integer) from public;
revoke all on function public.admin_system_health() from public;
grant execute on function public.admin_ai_usage_breakdown(integer) to authenticated, service_role;
grant execute on function public.admin_system_health() to authenticated, service_role;
