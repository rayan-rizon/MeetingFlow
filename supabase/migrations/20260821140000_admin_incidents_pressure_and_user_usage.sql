-- Operator visibility for the three things that were invisible until a user
-- complained: a provider account running out of money, an account hitting the
-- rate limiter, and where one user's credits actually went.

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Provider incidents
--
-- `provider_health_events` already recorded failures, but the admin health page
-- only showed a rolled-up success rate. A 402 from OpenRouter because the
-- prepaid balance hit zero looked exactly like a transient 500 — same red dot,
-- same percentage — even though one clears itself and the other stops the whole
-- product until somebody tops up an account.
--
-- The proxy now writes specific codes (PROVIDER_OUT_OF_CREDIT,
-- PROVIDER_AUTH_FAILED, PROVIDER_RATE_LIMITED, PROVIDER_UNAVAILABLE). This
-- groups them and assigns the severity that decides what the page shouts about.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.admin_provider_incidents(p_hours integer default 24)
returns table (
  component text, provider text, model text, error_code text,
  severity text, headline text, events bigint,
  first_seen timestamptz, last_seen timestamptz
)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;

  -- Normalise the error code once in a CTE. Grouping by output position while
  -- the CASE arms referenced the raw column made Postgres reject every call —
  -- and doing it here is also what keeps severity, headline and ordering
  -- agreeing on the same value.
  return query
  with normalized as (
    select
      e.component as comp,
      e.provider as prov,
      coalesce(e.model, 'unknown') as mdl,
      coalesce(e.error_code, 'UNKNOWN') as code,
      e.created_at as at
    from public.provider_health_events e
    where e.status = 'error'
      and e.created_at >= now() - make_interval(hours => least(greatest(p_hours, 1), 720))
  ),
  grouped as (
    select
      n.comp, n.prov, n.mdl, n.code,
      count(*) as events,
      min(n.at) as first_seen,
      max(n.at) as last_seen
    from normalized n
    group by n.comp, n.prov, n.mdl, n.code
  )
  select
    g.comp, g.prov, g.mdl, g.code,
    -- Ranked by what an operator has to do about it, not by HTTP semantics.
    case
      when g.code in ('PROVIDER_OUT_OF_CREDIT', 'PROVIDER_AUTH_FAILED') then 'critical'
      when g.code in ('PLAN_CHECK_DEGRADED', 'PROVIDER_UNAVAILABLE') then 'high'
      when g.code = 'PROVIDER_RATE_LIMITED' then 'medium'
      else 'low'
    end::text,
    case g.code
      when 'PROVIDER_OUT_OF_CREDIT' then 'Provider account is out of credit - top it up now'
      when 'PROVIDER_AUTH_FAILED'   then 'Provider rejected our API key'
      when 'PROVIDER_RATE_LIMITED'  then 'Provider is rate limiting us'
      when 'PROVIDER_UNAVAILABLE'   then 'Provider is refusing or timing out requests'
      when 'PLAN_CHECK_DEGRADED'    then 'Plan/limit lookup is failing - requests are being admitted on defaults'
      else 'Request failures'
    end::text,
    g.events, g.first_seen, g.last_seen
  from grouped g
  order by
    case
      when g.code in ('PROVIDER_OUT_OF_CREDIT', 'PROVIDER_AUTH_FAILED') then 0
      when g.code in ('PLAN_CHECK_DEGRADED', 'PROVIDER_UNAVAILABLE') then 1
      when g.code = 'PROVIDER_RATE_LIMITED' then 2
      else 3
    end,
    g.last_seen desc;
end;
$$;

revoke all on function public.admin_provider_incidents(integer) from public, anon;
grant execute on function public.admin_provider_incidents(integer) to authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Rate-limit pressure
--
-- A limiter nobody can see is a limiter nobody can tune. If real users are
-- being throttled the caps are wrong; if one account is generating all of it,
-- that is an abuse signal. Both need to be visible without reading logs.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.admin_rate_limit_pressure(p_limit integer default 20)
returns table (
  user_id uuid,
  email text,
  plan_id text,
  burst_rejections bigint,
  hourly_rejections bigint,
  burst_remaining double precision,
  last_rejected_at timestamptz
)
language plpgsql stable security definer set search_path = public, auth, pg_catalog as $$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;

  return query
  select
    b.user_id,
    u.email::text,
    coalesce(us.plan_id, 'free'),
    b.burst_rejections,
    b.hourly_rejections,
    b.burst_tokens,
    b.last_rejected_at
  from public.request_budgets b
  join auth.users u on u.id = b.user_id
  left join lateral (
    select s.plan_id from public.user_subscriptions s
    where s.user_id = b.user_id and s.status in ('active','trialing')
    order by s.created_at desc limit 1
  ) us on true
  where b.burst_rejections > 0 or b.hourly_rejections > 0
  order by (b.hourly_rejections * 10 + b.burst_rejections) desc, b.last_rejected_at desc
  limit least(greatest(coalesce(p_limit, 20), 1), 200);
end;
$$;

revoke all on function public.admin_rate_limit_pressure(integer) from public, anon;
grant execute on function public.admin_rate_limit_pressure(integer) to authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Per-user usage breakdown
--
-- The user detail page could say how many credits somebody had spent but not on
-- what. That is the first question every support conversation about a bill
-- turns into, and the answer already exists in `usage_logs`.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.admin_user_usage_breakdown(
  p_user uuid,
  p_days integer default 30
)
returns table (
  request_type text,
  label text,
  requests bigint,
  credits numeric,
  tokens_in bigint,
  tokens_out bigint,
  audio_minutes numeric,
  share_percent numeric,
  last_used_at timestamptz
)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
declare
  v_total numeric;
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;

  select coalesce(sum(l.credit_cost), 0) into v_total
  from public.usage_logs l
  where l.user_id = p_user
    and l.created_at >= now() - make_interval(days => least(greatest(p_days, 1), 365));

  return query
  select
    l.request_type,
    case l.request_type
      when 'deepgram_flux'      then 'Live transcription'
      when 'openrouter_stt'     then 'Batch transcription'
      when 'openai_stt'         then 'Batch transcription'
      when 'gemini_stream'      then 'AI answers'
      when 'openrouter_stream'  then 'AI answers'
      when 'gemini_generate'    then 'AI answers (non-streaming)'
      when 'openrouter_generate' then 'AI answers (non-streaming)'
      when 'openai_vision'      then 'Screen analysis (advanced)'
      when 'gemini_vision'      then 'Screen analysis'
      else l.request_type
    end,
    count(*),
    round(coalesce(sum(l.credit_cost), 0)::numeric, 2),
    coalesce(sum(l.tokens_in), 0),
    coalesce(sum(l.tokens_out), 0),
    round((coalesce(sum(case when l.request_type in ('deepgram_flux','openrouter_stt','openai_stt')
      then l.duration_seconds else 0 end), 0) / 60.0)::numeric, 1),
    case when v_total > 0
      then round((coalesce(sum(l.credit_cost), 0) / v_total * 100)::numeric, 1)
      else 0 end,
    max(l.created_at)
  from public.usage_logs l
  where l.user_id = p_user
    and l.created_at >= now() - make_interval(days => least(greatest(p_days, 1), 365))
  group by l.request_type
  order by 4 desc;
end;
$$;

revoke all on function public.admin_user_usage_breakdown(uuid, integer) from public, anon;
grant execute on function public.admin_user_usage_breakdown(uuid, integer) to authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 4. Let admins edit credit packs through the same path as plans
--
-- The packs table already carried an "Admins manage credit packs" policy, but
-- nothing in the console ever wrote to it, so pack pricing was a migration-only
-- change. Pricing that requires a deploy is pricing that never gets tuned.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.admin_update_credit_pack(
  p_id text,
  p_name text,
  p_credits integer,
  p_credits_bdt integer,
  p_price_usd_cents integer,
  p_price_bdt_cents integer,
  p_is_active boolean,
  p_sort_order integer
)
returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_credits <= 0 or p_credits_bdt <= 0 then
    raise exception 'Credit grants must be positive';
  end if;
  if p_price_usd_cents <= 0 or p_price_bdt_cents <= 0 then
    raise exception 'Prices must be positive';
  end if;

  update public.credit_packs set
    name = coalesce(nullif(trim(p_name), ''), name),
    credits = p_credits,
    credits_bdt = p_credits_bdt,
    price_usd_cents = p_price_usd_cents,
    price_bdt_cents = p_price_bdt_cents,
    is_active = coalesce(p_is_active, is_active),
    sort_order = coalesce(p_sort_order, sort_order),
    updated_at = now()
  where id = p_id;

  return found;
end;
$$;

revoke all on function public.admin_update_credit_pack(text, text, integer, integer, integer, integer, boolean, integer)
  from public, anon;
grant execute on function public.admin_update_credit_pack(text, text, integer, integer, integer, integer, boolean, integer)
  to authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 5. Plan writes go through a function too
--
-- The console previously wrote to `subscription_plans` directly through RLS.
-- That worked, but it meant validation lived only in TypeScript — a bad value
-- posted from anywhere else landed unchecked, and `usage_limit_minutes` could
-- drift away from the credit allowance it is supposed to describe.
-- ─────────────────────────────────────────────────────────────────────────────

create or replace function public.admin_update_plan(
  p_id text,
  p_name text,
  p_price_usd_cents integer,
  p_price_bdt_cents integer,
  p_credit_limit integer,
  p_credit_limit_bdt integer,
  p_max_rpm integer,
  p_burst_capacity integer,
  p_burst_refill_per_min integer,
  p_hourly_capacity integer,
  p_vision_tier text,
  p_sort_order integer,
  p_is_active boolean
)
returns boolean
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.is_admin() then raise exception 'forbidden' using errcode = '42501'; end if;

  -- -1 is the "unlimited" sentinel; anything else negative is a typo that would
  -- silently give away the product.
  if p_credit_limit < -1 or p_credit_limit_bdt < -1 then
    raise exception 'Credit limits must be -1 (unlimited) or a positive number';
  end if;
  if p_price_usd_cents < 0 or p_price_bdt_cents < 0 then
    raise exception 'Prices cannot be negative';
  end if;
  if p_vision_tier is not null and p_vision_tier not in ('none', 'basic', 'advanced') then
    raise exception 'Vision tier must be none, basic or advanced';
  end if;
  if p_burst_capacity is not null and p_burst_capacity < 1 then
    raise exception 'Burst capacity must be at least 1';
  end if;
  -- A bucket that refills faster than it holds cannot burst, which defeats the
  -- point of having a bucket rather than a fixed window.
  if p_burst_capacity is not null and p_burst_refill_per_min is not null
     and p_burst_refill_per_min > p_burst_capacity then
    raise exception 'Refill rate cannot exceed burst capacity';
  end if;

  update public.subscription_plans set
    name = coalesce(nullif(trim(p_name), ''), name),
    price_usd_cents = p_price_usd_cents,
    price_bdt_cents = p_price_bdt_cents,
    credit_limit = p_credit_limit,
    credit_limit_bdt = p_credit_limit_bdt,
    max_rpm = coalesce(p_max_rpm, max_rpm),
    burst_capacity = coalesce(p_burst_capacity, burst_capacity),
    burst_refill_per_min = coalesce(p_burst_refill_per_min, burst_refill_per_min),
    hourly_capacity = coalesce(p_hourly_capacity, hourly_capacity),
    vision_tier = coalesce(p_vision_tier, vision_tier),
    sort_order = coalesce(p_sort_order, sort_order),
    is_active = coalesce(p_is_active, is_active),
    -- Derived, never typed. This column exists to describe the credit
    -- allowance, and it had drifted to numbers unrelated to it.
    usage_limit_minutes = case
      when p_credit_limit < 0 then -1
      else greatest(1, floor(p_credit_limit / 17.0))::integer
    end
  where id = p_id;

  return found;
end;
$$;

revoke all on function public.admin_update_plan(text, text, integer, integer, integer, integer, integer, integer, integer, integer, text, integer, boolean)
  from public, anon;
grant execute on function public.admin_update_plan(text, text, integer, integer, integer, integer, integer, integer, integer, integer, text, integer, boolean)
  to authenticated, service_role;
