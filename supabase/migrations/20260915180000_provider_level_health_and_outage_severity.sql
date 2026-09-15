-- Make a dead provider visible as a dead provider.
--
-- Measured on production at the time of writing: over the current day the
-- `ai-proxy` component recorded 11 Google / gemini-2.5-flash-lite calls and 11
-- failures — a 100% outage lasting more than half an hour — alongside 4 healthy
-- OpenRouter calls. The admin panel reported this as a single row reading
--
--     AI answers | OpenRouter | 26.7% success | PROVIDER_RATE_LIMITED
--
-- which is wrong in all three of the places an operator actually looks:
--
--   1. PROVIDER — `max(provider)` over the group. Google and OpenRouter both
--      write to the `ai-proxy` component, and 'OpenRouter' sorts last, so the
--      panel named the one provider that was completely healthy. An operator
--      following that row checks the wrong account.
--   2. SUCCESS RATE — one provider's total outage averaged against another
--      provider's clean traffic. Neither 100% nor 0% is recoverable from 26.7%,
--      and the number moves with traffic mix rather than with availability.
--   3. SEVERITY — `PROVIDER_RATE_LIMITED` was pinned to 'medium', below the
--      cut for both the "Act now" and the "Investigate" banner. A provider that
--      has refused every single request for 38 minutes raised nothing at all.
--
-- Severity was assigned per error code, which encodes only what the provider
-- said, never how much of our traffic it is eating. A handful of 429s in a
-- burst and a provider answering nothing at all are the same code. What
-- separates them is the share of that provider's calls that failed, so that is
-- what decides severity here.

begin;

-- ─────────────────────────────────────────────────────────────────────────────
-- 1. Component availability, split by provider
--
-- One row per component AND provider. A component with no traffic at all still
-- reports one `idle` row from the `expected` seed, so a lane that has gone
-- completely silent is not simply absent from the table.
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function public.admin_system_health()
returns table (
  component text,
  provider text,
  status text,
  success_rate numeric,
  p95_latency_ms integer,
  last_checked_at timestamptz,
  last_error_code text
)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with expected(component, provider) as (values
    ('database','Supabase'), ('ai-proxy','AI providers'), ('nova-stt','OpenRouter'),
    ('flux-relay','Deepgram'), ('vision','OpenAI'), ('stripe-webhook','Stripe')
  ), stats as (
    select
      e.component as comp,
      e.provider as prov,
      count(*) as events,
      count(*) filter (where e.status = 'ok') as ok_events,
      percentile_disc(.95) within group (order by e.latency_ms)
        filter (where e.latency_ms is not null)::integer as p95,
      max(e.created_at) as checked_at,
      (array_agg(e.error_code order by e.created_at desc)
        filter (where e.error_code is not null))[1] as error_code
    from public.provider_health_events e
    where e.created_at >= now() - interval '24 hours'
    group by e.component, e.provider
  )
  -- Real traffic: one row per provider seen inside the component.
  select
    s.comp, s.prov,
    case
      when s.ok_events::numeric / greatest(s.events, 1) >= .95 then 'ok'
      else 'degraded'
    end::text,
    round(100 * s.ok_events::numeric / greatest(s.events, 1), 1),
    s.p95, s.checked_at, s.error_code
  from stats s

  union all

  -- Seeded rows for components that reported nothing in the window, so a lane
  -- that has gone completely silent is visibly idle rather than simply absent.
  -- `database` has no event stream at all and is always reported healthy.
  select
    x.component, x.provider,
    (case when x.component = 'database' then 'ok' else 'idle' end)::text,
    (case when x.component = 'database' then 100 else 0 end)::numeric,
    null::integer,
    case when x.component = 'database' then now() end,
    null::text
  from expected x
  where not exists (select 1 from stats s2 where s2.comp = x.component)

  order by 1, 2;
end;
$$;

revoke all on function public.admin_system_health() from public, anon;
grant execute on function public.admin_system_health() to authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 2. Incidents, with severity driven by blast radius
--
-- `failure_share` is this error's events over ALL events for the same
-- component+provider+model in the window — successes included. It is the
-- difference between "a few requests were throttled" and "this provider is
-- answering nothing", which the error code alone cannot express.
--
-- Escalation rule: any failure taking >= 90% of a provider+model's traffic over
-- at least 5 events is an outage and reports as 'critical', whatever the code.
-- Out-of-credit and auth failures stay 'critical' unconditionally — they do not
-- clear on their own even at low volume, and low volume usually just means the
-- provider is already refusing everything we send.
-- ─────────────────────────────────────────────────────────────────────────────
-- Two columns are added to the result, and Postgres will not let `create or
-- replace` change a function's return type.
drop function if exists public.admin_provider_incidents(integer);

create function public.admin_provider_incidents(p_hours integer default 24)
returns table (
  component text, provider text, model text, error_code text,
  severity text, headline text, events bigint,
  total_calls bigint, failure_share numeric,
  first_seen timestamptz, last_seen timestamptz
)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
declare
  v_since timestamptz := now() - make_interval(hours => least(greatest(p_hours, 1), 720));
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;

  return query
  with scoped as (
    select
      e.component as comp,
      e.provider as prov,
      coalesce(e.model, 'unknown') as mdl,
      coalesce(e.error_code, 'UNKNOWN') as code,
      e.status as st,
      e.created_at as at
    from public.provider_health_events e
    where e.created_at >= v_since
  ),
  -- Denominator: everything that provider+model was asked to do, not just what
  -- it failed. Without this, one 429 and a total outage are indistinguishable.
  volume as (
    select s.comp, s.prov, s.mdl, count(*) as total_calls
    from scoped s group by s.comp, s.prov, s.mdl
  ),
  grouped as (
    select
      s.comp, s.prov, s.mdl, s.code,
      count(*) as events,
      min(s.at) as first_seen,
      max(s.at) as last_seen
    from scoped s
    where s.st = 'error'
    group by s.comp, s.prov, s.mdl, s.code
  ),
  ranked as (
    select
      g.*,
      v.total_calls,
      round(100 * g.events::numeric / greatest(v.total_calls, 1), 1) as failure_share,
      (g.events >= 5 and g.events::numeric / greatest(v.total_calls, 1) >= .9) as is_outage
    from grouped g
    join volume v on v.comp = g.comp and v.prov = g.prov and v.mdl = g.mdl
  )
  select
    r.comp, r.prov, r.mdl, r.code,
    case
      when r.code in ('PROVIDER_OUT_OF_CREDIT', 'PROVIDER_AUTH_FAILED') then 'critical'
      when r.is_outage then 'critical'
      when r.code in ('PLAN_CHECK_DEGRADED', 'PROVIDER_UNAVAILABLE') then 'high'
      when r.code = 'PROVIDER_RATE_LIMITED' then 'medium'
      else 'low'
    end::text,
    case
      when r.code = 'PROVIDER_OUT_OF_CREDIT' then 'Provider account is out of credit - top it up now'
      when r.code = 'PROVIDER_AUTH_FAILED'   then 'Provider rejected our API key'
      -- A sustained 429 is not a busy minute. It is a quota that has run out
      -- for the day or a key that was never raised above the free tier, and it
      -- is fixed in the provider's billing console, not by waiting.
      when r.code = 'PROVIDER_RATE_LIMITED' and r.is_outage
        then 'Provider is refusing everything we send - the account quota is exhausted or the key is on a free tier'
      when r.code = 'PROVIDER_RATE_LIMITED'  then 'Provider is rate limiting us'
      when r.code = 'PROVIDER_UNAVAILABLE'   then 'Provider is refusing or timing out requests'
      when r.code = 'PLAN_CHECK_DEGRADED'    then 'Plan/limit lookup is failing - requests are being admitted on defaults'
      when r.code like 'UPSTREAM_%'          then 'Streaming provider dropped the connection before it was ready'
      else 'Request failures'
    end::text,
    r.events, r.total_calls, r.failure_share, r.first_seen, r.last_seen
  from ranked r
  order by
    case
      when r.code in ('PROVIDER_OUT_OF_CREDIT', 'PROVIDER_AUTH_FAILED') then 0
      when r.is_outage then 0
      when r.code in ('PLAN_CHECK_DEGRADED', 'PROVIDER_UNAVAILABLE') then 1
      when r.code = 'PROVIDER_RATE_LIMITED' then 2
      else 3
    end,
    r.failure_share desc,
    r.last_seen desc;
end;
$$;

revoke all on function public.admin_provider_incidents(integer) from public, anon;
grant execute on function public.admin_provider_incidents(integer) to authenticated, service_role;

-- ─────────────────────────────────────────────────────────────────────────────
-- 3. Rate-limit pressure, windowed
--
-- `burst_rejections` and `hourly_rejections` are lifetime counters on
-- `request_budgets`; they are never reset. The panel therefore listed an
-- account forever after its first rejection, so the deck headed "N accounts
-- hitting the request budget" counted accounts that were last throttled months
-- ago. Gate on recency so the deck answers "who is being throttled now".
-- ─────────────────────────────────────────────────────────────────────────────
create or replace function public.admin_rate_limit_pressure(
  p_limit integer default 20,
  p_hours integer default 24
)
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
  where (b.burst_rejections > 0 or b.hourly_rejections > 0)
    and b.last_rejected_at is not null
    and b.last_rejected_at >= now() - make_interval(hours => least(greatest(p_hours, 1), 720))
  order by (b.hourly_rejections * 10 + b.burst_rejections) desc, b.last_rejected_at desc
  limit least(greatest(coalesce(p_limit, 20), 1), 200);
end;
$$;

revoke all on function public.admin_rate_limit_pressure(integer, integer) from public, anon;
grant execute on function public.admin_rate_limit_pressure(integer, integer) to authenticated, service_role;

-- Drop the old one-argument body. PostgREST resolves by named argument, so a
-- caller still passing only `p_limit` binds to the function above with `p_hours`
-- defaulted; leaving the old signature in place would instead let that caller
-- keep silently resolving to the unwindowed version.
drop function if exists public.admin_rate_limit_pressure(integer);

commit;
