-- ============================================================================
-- Admin analytics v2 — the reporting layer behind the redesigned /admin panel.
--
-- Why a v2 rather than widening the existing RPCs
--   * `admin_overview()` returns a flat bag of 30-day counters with no
--     comparison period, so nothing on the panel could say whether a number
--     was good or bad. Every window metric here ships with its previous-period
--     twin so the UI can render an honest delta.
--   * The old overview had no notion of cost, so the panel could show revenue
--     and it could show AI spend, but never the two together. `cogs_usd` is
--     now computed from the same formula the model breakdown uses, which is
--     why that formula moved into `usage_log_cost_usd()` — one definition,
--     used by every caller, instead of a copy per RPC that can drift.
--
-- Every function follows the conventions established in
-- 20260810120000_admin_roles_and_analytics.sql: SECURITY DEFINER, an explicit
-- `is_staff()` check in the body, a pinned search_path, and execute revoked
-- from `public` before being granted to `authenticated, service_role`.
-- ============================================================================

-- ---------------------------------------------------------------------------
-- Shared cost model
-- ---------------------------------------------------------------------------

-- Estimated provider cost, in USD, of a single `usage_logs` row.
--
-- Rates are provider list prices at the time of writing. `credit_cost * 0.001`
-- is the fallback for a model we have no published rate for: credits are
-- already a buffered cost proxy, so it degrades to roughly the right order of
-- magnitude rather than to zero — a silent zero would understate COGS and
-- overstate margin, which is the more dangerous direction to be wrong in.
create or replace function public.usage_log_cost_usd(
  p_request_type     text,
  p_model            text,
  p_tokens_in        integer,
  p_tokens_out       integer,
  p_duration_seconds double precision,
  p_credit_cost      double precision
)
returns numeric
language sql
immutable
as $$
  select case
    when p_request_type = 'deepgram_flux' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'flux-general-multi' then 0.0078 else 0.0065 end
    when p_request_type = 'openrouter_stt' then
      (coalesce(p_duration_seconds, 0) / 60) * 0.0043 * 1.055
    when p_request_type = 'openai_stt' then
      (coalesce(p_duration_seconds, 0) / 60) * 0.0060
    when p_model = 'deepseek/deepseek-v4-flash-0731' then
      coalesce(p_tokens_in, 0) * 0.08 / 1000000
        + coalesce(p_tokens_out, 0) * 0.252 / 1000000
    when p_model = 'gemini-2.5-flash-lite' then
      coalesce(p_tokens_in, 0) * 0.10 / 1000000
        + coalesce(p_tokens_out, 0) * 0.40 / 1000000
    when p_model like 'gemini-2.5-flash%' then
      coalesce(p_tokens_in, 0) * 0.30 / 1000000
        + coalesce(p_tokens_out, 0) * 2.50 / 1000000
    when lower(coalesce(p_model, '')) like '%luna%' then
      coalesce(p_tokens_in, 0) * 0.20 / 1000000
        + coalesce(p_tokens_out, 0) * 1.20 / 1000000
    else coalesce(p_credit_cost, 0) * 0.001
  end::numeric;
$$;

comment on function public.usage_log_cost_usd is
  'Estimated provider COGS in USD for one usage_logs row. Single source of '
  'truth for every admin cost figure.';

revoke all on function public.usage_log_cost_usd(text, text, integer, integer, double precision, double precision) from public;
grant execute on function public.usage_log_cost_usd(text, text, integer, integer, double precision, double precision) to authenticated, service_role;

-- Re-point the existing model breakdown at the shared formula. Same numbers,
-- one definition — previously this RPC carried its own inline copy.
create or replace function public.admin_ai_usage_breakdown(p_days integer default 30)
returns table (
  provider           text,
  model              text,
  requests           bigint,
  tokens_in          bigint,
  tokens_out         bigint,
  audio_minutes      numeric,
  credits            numeric,
  estimated_cost_usd numeric
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    case
      when l.request_type = 'deepgram_flux' then 'Deepgram'
      when l.request_type in ('openrouter_stt', 'openrouter_stream', 'openrouter_generate') then 'OpenRouter'
      when l.ai_model like 'deepseek/%' then 'OpenRouter'
      when l.ai_model like 'gemini-%' then 'Google'
      else 'OpenAI'
    end,
    coalesce(l.ai_model, 'unknown'),
    count(*),
    coalesce(sum(l.tokens_in), 0),
    coalesce(sum(l.tokens_out), 0),
    round((sum(
      case when l.request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
        then l.duration_seconds else 0 end
    ) / 60)::numeric, 2),
    round(coalesce(sum(l.credit_cost), 0)::numeric, 2),
    round(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
    )), 6)
  from public.usage_logs l
  where l.created_at >= now() - make_interval(days => least(greatest(p_days, 1), 365))
  group by 1, 2
  order by 8 desc;
end;
$$;

revoke all on function public.admin_ai_usage_breakdown(integer) from public, anon;
grant execute on function public.admin_ai_usage_breakdown(integer) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- Overview
-- ---------------------------------------------------------------------------

-- Headline figures for the panel, every window metric paired with the
-- immediately preceding window of the same length.
create or replace function public.admin_overview_v2(p_days integer default 30)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_days    integer := least(greatest(coalesce(p_days, 30), 1), 365);
  v_from    timestamptz := now() - make_interval(days => v_days);
  v_prev    timestamptz := now() - make_interval(days => v_days * 2);
  v_mrr     bigint;
  v_cogs    numeric;
  v_result  jsonb;
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select coalesce(sum(p.price_usd_cents), 0)
    into v_mrr
  from public.user_subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  where s.status in ('active', 'trialing');

  select coalesce(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
    )), 0)
    into v_cogs
  from public.usage_logs l
  where l.created_at >= v_from;

  select jsonb_build_object(
    'window_days', v_days,
    'generated_at', now(),

    -- Standing totals, not window-scoped.
    'totals', jsonb_build_object(
      'users', (select count(*) from auth.users),
      'verified_users', (select count(*) from auth.users where email_confirmed_at is not null),
      'paying_subscribers', (
        select count(*) from public.user_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        where s.status in ('active', 'trialing') and p.price_usd_cents > 0
      ),
      'trialing', (select count(*) from public.user_subscriptions where status = 'trialing'),
      'sessions_all_time', (select count(*) from public.user_sessions),
      'countries', (
        select count(distinct country_code) from public.profiles where country_code is not null
      )
    ),

    -- Money. MRR is list price on the active plan; pack revenue is genuinely
    -- collected, so the two must never be added into one "revenue" figure.
    'revenue', jsonb_build_object(
      'mrr_cents', v_mrr,
      'arr_cents', v_mrr * 12,
      'arpu_cents', case
        when (select count(*) from auth.users) > 0
        then round(v_mrr::numeric / (select count(*) from auth.users))
        else 0 end,
      'arppu_cents', (
        select case when count(*) > 0 then round(v_mrr::numeric / count(*)) else 0 end
        from public.user_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        where s.status in ('active', 'trialing') and p.price_usd_cents > 0
      ),
      'pack_cents', (
        select coalesce(sum(amount_cents), 0) from public.credit_pack_purchases
        where created_at >= v_from
      ),
      'pack_prev_cents', (
        select coalesce(sum(amount_cents), 0) from public.credit_pack_purchases
        where created_at >= v_prev and created_at < v_from
      ),
      'pack_orders', (
        select count(*) from public.credit_pack_purchases where created_at >= v_from
      )
    ),

    -- Unit economics. Margin compares one month of MRR against the window's
    -- COGS normalised to 30 days, so the two sides cover the same span.
    'economics', jsonb_build_object(
      'cogs_usd', round(v_cogs, 4),
      'cogs_prev_usd', (
        select round(coalesce(sum(public.usage_log_cost_usd(
          l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
        )), 0), 4)
        from public.usage_logs l
        where l.created_at >= v_prev and l.created_at < v_from
      ),
      'cogs_monthly_usd', round(v_cogs * 30 / v_days, 4),
      'gross_margin_pct', case
        when v_mrr > 0
        then round(100 * (v_mrr / 100.0 - (v_cogs * 30 / v_days)) / (v_mrr / 100.0), 1)
        else null end,
      'cost_per_active_usd', (
        select case when count(distinct l.user_id) > 0
          then round(v_cogs / count(distinct l.user_id), 4) else 0 end
        from public.usage_logs l where l.created_at >= v_from
      ),
      'cost_per_session_usd', (
        select case when count(*) > 0 then round(v_cogs / count(*), 4) else 0 end
        from public.user_sessions where created_at >= v_from
      ),
      'credit_burn_ratio', (
        -- Credits billed to users, in dollar terms, over provider cost. Below
        -- 1.0 means the credit price is not covering the provider bill.
        select case when v_cogs > 0
          then round((coalesce(sum(l.credit_cost), 0) * 0.001)::numeric / v_cogs, 2)
          else null end
        from public.usage_logs l where l.created_at >= v_from
      )
    ),

    -- Window activity, each with its previous-period twin.
    'activity', jsonb_build_object(
      'signups', (select count(*) from auth.users where created_at >= v_from),
      'signups_prev', (
        select count(*) from auth.users where created_at >= v_prev and created_at < v_from
      ),
      'active_users', (
        select count(distinct user_id) from public.usage_logs where created_at >= v_from
      ),
      'active_users_prev', (
        select count(distinct user_id) from public.usage_logs
        where created_at >= v_prev and created_at < v_from
      ),
      'dau', (
        select count(distinct user_id) from public.usage_logs
        where created_at >= now() - interval '1 day'
      ),
      'wau', (
        select count(distinct user_id) from public.usage_logs
        where created_at >= now() - interval '7 days'
      ),
      'mau', (
        select count(distinct user_id) from public.usage_logs
        where created_at >= now() - interval '30 days'
      ),
      'sessions', (select count(*) from public.user_sessions where created_at >= v_from),
      'sessions_prev', (
        select count(*) from public.user_sessions
        where created_at >= v_prev and created_at < v_from
      ),
      'requests', (select count(*) from public.usage_logs where created_at >= v_from),
      'requests_prev', (
        select count(*) from public.usage_logs
        where created_at >= v_prev and created_at < v_from
      ),
      'credits', (
        select round(coalesce(sum(credit_cost), 0)::numeric, 1)
        from public.usage_logs where created_at >= v_from
      ),
      'credits_prev', (
        select round(coalesce(sum(credit_cost), 0)::numeric, 1)
        from public.usage_logs where created_at >= v_prev and created_at < v_from
      ),
      -- Audio only. Summing every row's duration would fold model latency
      -- into "minutes transcribed", which is what the old overview did.
      'audio_minutes', (
        select round((coalesce(sum(duration_seconds), 0) / 60)::numeric, 1)
        from public.usage_logs
        where created_at >= v_from
          and request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
      ),
      'audio_minutes_prev', (
        select round((coalesce(sum(duration_seconds), 0) / 60)::numeric, 1)
        from public.usage_logs
        where created_at >= v_prev and created_at < v_from
          and request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
      ),
      'meeting_minutes', (
        select coalesce(sum(duration_minutes), 0) from public.user_sessions
        where created_at >= v_from
      ),
      'avg_session_minutes', (
        select case when count(*) > 0
          then round(avg(duration_minutes)::numeric, 1) else 0 end
        from public.user_sessions where created_at >= v_from
      ),
      'avg_questions', (
        select case when count(*) > 0
          then round(avg(question_count)::numeric, 1) else 0 end
        from public.user_sessions where created_at >= v_from
      ),
      'p95_latency_ms', (
        select percentile_disc(0.95) within group (
          order by round(duration_seconds * 1000)
        )::integer
        from public.usage_logs
        where created_at >= v_from
          and request_type in ('gemini_stream', 'gemini_generate', 'openrouter_stream', 'openrouter_generate')
      )
    ),

    -- Anything a human might have to act on.
    'risk', jsonb_build_object(
      'past_due', (select count(*) from public.user_subscriptions where status = 'past_due'),
      'canceling', (
        select count(*) from public.user_subscriptions
        where cancel_at_period_end = true and status = 'active'
      ),
      'renewing_7d', (
        select count(*) from public.user_subscriptions
        where status = 'active'
          and current_period_end between now() and now() + interval '7 days'
      ),
      'near_credit_limit', (
        select count(*)
        from public.user_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        join public.usage_summaries u
          on u.user_id = s.user_id and u.period_start = date_trunc('month', now())::date
        where s.status in ('active', 'trialing')
          and p.credit_limit > 0
          and u.total_credits >= p.credit_limit * 0.8
      ),
      'unverified', (
        select count(*) from auth.users
        where email_confirmed_at is null and created_at < now() - interval '1 day'
      ),
      'dormant_paying', (
        select count(*)
        from public.user_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        where s.status = 'active' and p.price_usd_cents > 0
          and not exists (
            select 1 from public.usage_logs l
            where l.user_id = s.user_id and l.created_at >= now() - interval '14 days'
          )
      ),
      'stale_leases', (
        select count(*) from public.flux_usage_leases
        where status = 'active' and expires_at < now()
      ),
      'degraded_components', (
        select count(*) from (
          select e.component
          from public.provider_health_events e
          where e.created_at >= now() - interval '24 hours'
          group by e.component
          having count(*) filter (where e.status = 'ok')::numeric / greatest(count(*), 1) < 0.95
        ) d
      )
    )
  ) into v_result;

  return v_result;
end;
$$;

-- ---------------------------------------------------------------------------
-- Activation funnel
-- ---------------------------------------------------------------------------

-- Where signups stop. Each rung is built by adding one predicate to the rung
-- above it, so the series can only ever descend -- counting each milestone
-- independently lets an optional step report fewer users than a later step and
-- makes the drop between rungs meaningless.
--
-- `paying` is therefore "converted after getting all the way through", not the
-- total paying count -- the standing total lives in admin_overview_v2.totals.
create or replace function public.admin_activation_funnel()
returns table (step_key text, label text, users bigint, sort_order integer)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with base as (
    select
      u.id,
      u.email_confirmed_at is not null as verified,
      exists (select 1 from public.usage_logs l where l.user_id = u.id) as activated,
      exists (select 1 from public.user_sessions s where s.user_id = u.id) as completed,
      (
        select count(distinct l.created_at::date) >= 2
        from public.usage_logs l where l.user_id = u.id
      ) as returned,
      exists (
        select 1 from public.user_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        where s.user_id = u.id
          and s.status in ('active', 'trialing')
          and p.price_usd_cents > 0
      ) as paying
    from auth.users u
  )
  select 'signed_up', 'Signed up', count(*), 1 from base
  union all
  select 'verified', 'Verified email', count(*) filter (where verified), 2 from base
  union all
  select 'activated', 'Ran a first request',
    count(*) filter (where verified and activated), 3 from base
  union all
  select 'completed', 'Completed a meeting',
    count(*) filter (where verified and activated and completed), 4 from base
  union all
  select 'returned', 'Came back on a 2nd day',
    count(*) filter (where verified and activated and completed and returned), 5 from base
  union all
  select 'paying', 'Converted to paid',
    count(*) filter (where verified and activated and completed and returned and paying), 6
  from base
  order by 4;
end;
$$;

-- Context-profile coverage sits beside the funnel rather than inside it: it is
-- a strong quality signal -- answers are grounded in the profile -- but it
-- gates nothing, so it must not be drawn as a rung people fall out of.
create or replace function public.admin_context_profile_coverage()
returns table (
  profiles       bigint,
  users          bigint,
  with_resume    bigint,
  with_job_post  bigint,
  top_role       text,
  top_language   text
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    (select count(*) from public.user_setup_profiles),
    (select count(*) from auth.users),
    (select count(*) from public.user_setup_profiles
      where coalesce(trim(resume_text), '') <> ''),
    (select count(*) from public.user_setup_profiles
      where coalesce(trim(job_post_url), '') <> ''
         or coalesce(trim(job_description), '') <> ''),
    (select coalesce(nullif(trim(role), ''), 'Unspecified')
      from public.user_setup_profiles
      group by 1 order by count(*) desc limit 1),
    (select coalesce(nullif(trim(interview_language), ''), 'Unspecified')
      from public.user_setup_profiles
      group by 1 order by count(*) desc limit 1);
end;
$$;

-- ---------------------------------------------------------------------------
-- Retention cohorts
-- ---------------------------------------------------------------------------

-- Weekly signup cohorts against the weeks they were subsequently active in.
-- A week the cohort has not lived through yet returns NULL rather than 0 —
-- the panel must not draw "nobody came back" for a week that has not happened.
create or replace function public.admin_retention_cohorts(p_weeks integer default 6)
returns table (cohort date, size bigint, w0 bigint, w1 bigint, w2 bigint, w3 bigint)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_weeks integer := least(greatest(coalesce(p_weeks, 6), 1), 26);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with members as (
    select date_trunc('week', u.created_at)::date as cohort, u.id as user_id
    from auth.users u
    where u.created_at >= date_trunc('week', now()) - make_interval(weeks => v_weeks - 1)
  ),
  acts as (
    select
      m.cohort,
      m.user_id,
      floor(
        extract(epoch from (l.created_at - m.cohort::timestamptz)) / 604800
      )::integer as week_index
    from members m
    join public.usage_logs l on l.user_id = m.user_id
    where l.created_at >= m.cohort::timestamptz
  )
  select
    m.cohort,
    count(distinct m.user_id),
    case when now() >= m.cohort + interval '1 week'
      then count(distinct a.user_id) filter (where a.week_index = 0) end,
    case when now() >= m.cohort + interval '2 weeks'
      then count(distinct a.user_id) filter (where a.week_index = 1) end,
    case when now() >= m.cohort + interval '3 weeks'
      then count(distinct a.user_id) filter (where a.week_index = 2) end,
    case when now() >= m.cohort + interval '4 weeks'
      then count(distinct a.user_id) filter (where a.week_index = 3) end
  from members m
  left join acts a on a.user_id = m.user_id
  group by m.cohort
  order by m.cohort desc;
end;
$$;

-- ---------------------------------------------------------------------------
-- Time-of-day activity
-- ---------------------------------------------------------------------------

-- Hour-of-day load in UTC. Answers "when can we safely deploy" and "when does
-- the STT lane peak", which no existing RPC could.
create or replace function public.admin_hourly_activity(p_days integer default 30)
returns table (hour integer, requests bigint, sessions bigint, credits numeric)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
  v_from timestamptz := now() - make_interval(days => v_days);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with span as (select generate_series(0, 23) as hour),
  reqs as (
    select extract(hour from created_at)::integer as hour,
      count(*) as requests,
      round(coalesce(sum(credit_cost), 0)::numeric, 1) as credits
    from public.usage_logs where created_at >= v_from group by 1
  ),
  sess as (
    select extract(hour from created_at)::integer as hour, count(*) as sessions
    from public.user_sessions where created_at >= v_from group by 1
  )
  select span.hour,
    coalesce(reqs.requests, 0)::bigint,
    coalesce(sess.sessions, 0)::bigint,
    coalesce(reqs.credits, 0)::numeric
  from span
  left join reqs on reqs.hour = span.hour
  left join sess on sess.hour = span.hour
  order by span.hour;
end;
$$;

-- ---------------------------------------------------------------------------
-- Composition breakdowns
-- ---------------------------------------------------------------------------

-- What people actually use the product for.
create or replace function public.admin_meeting_breakdown(p_days integer default 30)
returns table (
  meeting_type  text,
  sessions      bigint,
  users         bigint,
  total_minutes bigint,
  avg_minutes   numeric,
  avg_questions numeric
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    coalesce(nullif(trim(s.meeting_type), ''), 'Unspecified'),
    count(*)::bigint,
    count(distinct s.user_id)::bigint,
    coalesce(sum(s.duration_minutes), 0)::bigint,
    round(avg(s.duration_minutes)::numeric, 1),
    round(avg(s.question_count)::numeric, 1)
  from public.user_sessions s
  where s.created_at >= now() - make_interval(days => v_days)
  group by 1
  order by 2 desc;
end;
$$;

-- Where the AI bill goes, by lane rather than by model. `avg_latency_ms` is
-- meaningful only for the generate/stream lanes; for the STT lanes
-- `duration_seconds` is audio length, so it is reported as audio_minutes and
-- latency is left null rather than printing a number that means something else.
create or replace function public.admin_request_mix(p_days integer default 30)
returns table (
  request_type   text,
  lane           text,
  requests       bigint,
  users          bigint,
  credits        numeric,
  cost_usd       numeric,
  audio_minutes  numeric,
  avg_latency_ms integer,
  tokens         bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    l.request_type,
    case
      when l.request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt') then 'transcription'
      when l.request_type like '%_stream' then 'streaming'
      else 'generation'
    end,
    count(*)::bigint,
    count(distinct l.user_id)::bigint,
    round(coalesce(sum(l.credit_cost), 0)::numeric, 1),
    round(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
    )), 5),
    case when l.request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
      then round((coalesce(sum(l.duration_seconds), 0) / 60)::numeric, 1) end,
    case when l.request_type not in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
      then round(avg(l.duration_seconds) * 1000)::integer end,
    (coalesce(sum(l.tokens_in), 0) + coalesce(sum(l.tokens_out), 0))::bigint
  from public.usage_logs l
  where l.created_at >= now() - make_interval(days => v_days)
  group by 1, 2
  order by 6 desc nulls last;
end;
$$;

-- Where the user base is. Currency matters here because the product prices in
-- both USD and BDT.
create or replace function public.admin_geo_breakdown()
returns table (
  country_code text,
  currency     text,
  users        bigint,
  paying       bigint,
  mrr_cents    bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    coalesce(nullif(pr.country_code, ''), 'Unknown'),
    coalesce(nullif(pr.currency, ''), 'usd'),
    count(*)::bigint,
    count(*) filter (
      where s.status in ('active', 'trialing') and pl.price_usd_cents > 0
    )::bigint,
    coalesce(sum(
      case when s.status in ('active', 'trialing') then pl.price_usd_cents else 0 end
    ), 0)::bigint
  from public.profiles pr
  left join public.user_subscriptions s on s.user_id = pr.id
  left join public.subscription_plans pl on pl.id = s.plan_id
  group by 1, 2
  order by 3 desc;
end;
$$;

-- ---------------------------------------------------------------------------
-- Account lists
-- ---------------------------------------------------------------------------

-- The accounts driving the AI bill. `margin_usd` is what their plan brings in
-- for a month minus what they cost over the window — the fastest way to spot
-- an account consuming more than it pays for.
create or replace function public.admin_top_accounts(
  p_days  integer default 30,
  p_limit integer default 8
)
returns table (
  user_id     uuid,
  email       text,
  full_name   text,
  plan_name   text,
  requests    bigint,
  credits     numeric,
  cost_usd    numeric,
  plan_cents  integer,
  margin_usd  numeric,
  last_seen   timestamptz
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_days  integer := least(greatest(coalesce(p_days, 30), 1), 365);
  v_limit integer := least(greatest(coalesce(p_limit, 8), 1), 50);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with spend as (
    select
      l.user_id,
      count(*) as requests,
      round(coalesce(sum(l.credit_cost), 0)::numeric, 1) as credits,
      round(sum(public.usage_log_cost_usd(
        l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
      )), 4) as cost_usd,
      max(l.created_at) as last_seen
    from public.usage_logs l
    where l.created_at >= now() - make_interval(days => v_days)
    group by l.user_id
  )
  select
    sp.user_id,
    coalesce(pr.email, u.email, '—'),
    pr.full_name,
    coalesce(pl.name, 'No plan'),
    sp.requests,
    sp.credits,
    sp.cost_usd,
    coalesce(pl.price_usd_cents, 0),
    round(coalesce(pl.price_usd_cents, 0) / 100.0 - sp.cost_usd, 4),
    sp.last_seen
  from spend sp
  left join auth.users u on u.id = sp.user_id
  left join public.profiles pr on pr.id = sp.user_id
  left join public.user_subscriptions s
    on s.user_id = sp.user_id and s.status in ('active', 'trialing')
  left join public.subscription_plans pl on pl.id = s.plan_id
  order by sp.cost_usd desc
  limit v_limit;
end;
$$;

-- The newest accounts, with just enough state to tell whether each one has
-- actually got anywhere.
create or replace function public.admin_recent_signups(p_limit integer default 8)
returns table (
  user_id      uuid,
  email        text,
  full_name    text,
  created_at   timestamptz,
  verified     boolean,
  country_code text,
  plan_name    text,
  paid         boolean,
  onboarded    boolean,
  requests     bigint,
  sessions     bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 8), 1), 50);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    u.id,
    coalesce(pr.email, u.email, '—'),
    pr.full_name,
    u.created_at,
    u.email_confirmed_at is not null,
    pr.country_code,
    coalesce(pl.name, 'Free'),
    coalesce(pl.price_usd_cents, 0) > 0,
    exists (select 1 from public.user_setup_profiles sp where sp.user_id = u.id),
    (select count(*) from public.usage_logs l where l.user_id = u.id),
    (select count(*) from public.user_sessions se where se.user_id = u.id)
  from auth.users u
  left join public.profiles pr on pr.id = u.id
  left join public.user_subscriptions s
    on s.user_id = u.id and s.status in ('active', 'trialing')
  left join public.subscription_plans pl on pl.id = s.plan_id
  order by u.created_at desc
  limit v_limit;
end;
$$;

-- ---------------------------------------------------------------------------
-- Action queue
-- ---------------------------------------------------------------------------

-- Everything currently waiting on a human, one row per condition, already
-- carrying the destination so the panel does not have to re-derive it.
-- Conditions that are clear are omitted rather than returned with a zero, so
-- an empty result genuinely means "nothing to do".
create or replace function public.admin_action_queue()
returns table (
  key      text,
  label    text,
  detail   text,
  count    bigint,
  severity text,
  href     text
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with q as (
    select 'past_due' as key, 'past due' as label,
      'Payment failed — access continues until Stripe gives up' as detail,
      (select count(*) from public.user_subscriptions where status = 'past_due') as count,
      'high' as severity, '/admin/users?status=past_due' as href
    union all
    select 'degraded', 'components degraded',
      'Under 95% success in the last 24 hours',
      (select count(*) from (
        select e.component from public.provider_health_events e
        where e.created_at >= now() - interval '24 hours'
        group by e.component
        having count(*) filter (where e.status = 'ok')::numeric / greatest(count(*), 1) < 0.95
      ) d), 'high', '/admin/health'
    union all
    select 'stale_leases', 'stranded Flux leases',
      'Reserved credits never finalised — these hold user balance hostage',
      (select count(*) from public.flux_usage_leases
       where status = 'active' and expires_at < now()), 'high', '/admin/health'
    union all
    select 'canceling', 'set to cancel',
      'Still active, will not renew at period end',
      (select count(*) from public.user_subscriptions
       where cancel_at_period_end = true and status = 'active'), 'medium', '/admin/users'
    union all
    select 'dormant_paying', 'paying but dormant',
      'On a paid plan with no request in 14 days — churn risk',
      (select count(*) from public.user_subscriptions s
       join public.subscription_plans p on p.id = s.plan_id
       where s.status = 'active' and p.price_usd_cents > 0
         and not exists (
           select 1 from public.usage_logs l
           where l.user_id = s.user_id and l.created_at >= now() - interval '14 days'
         )), 'medium', '/admin/users'
    union all
    select 'near_limit', 'near their credit limit',
      'Above 80% of this month''s allowance',
      (select count(*) from public.user_subscriptions s
       join public.subscription_plans p on p.id = s.plan_id
       join public.usage_summaries u
         on u.user_id = s.user_id and u.period_start = date_trunc('month', now())::date
       where s.status in ('active', 'trialing') and p.credit_limit > 0
         and u.total_credits >= p.credit_limit * 0.8), 'medium', '/admin/users'
    union all
    select 'expiring_promos', 'promo codes expiring',
      'Valid for less than 7 more days',
      (select count(*) from public.promo_codes
       where is_active = true and valid_until is not null
         and valid_until between now() and now() + interval '7 days'), 'low', '/admin/promo-codes'
    union all
    select 'unverified', 'unverified over a day',
      'Signed up but never confirmed their email',
      (select count(*) from auth.users
       where email_confirmed_at is null
         and created_at < now() - interval '1 day'), 'low', '/admin/users'
  )
  select q.key, q.label, q.detail, q.count, q.severity, q.href
  from q
  where q.count > 0
  order by case q.severity when 'high' then 0 when 'medium' then 1 else 2 end, q.count desc;
end;
$$;

-- ---------------------------------------------------------------------------
-- Operational detail
-- ---------------------------------------------------------------------------

-- Streaming-transcription leases. `drift_pct` is how far billed credits landed
-- from what was reserved: a large positive drift means we are consistently
-- over-reserving and locking up balance users could be spending.
create or replace function public.admin_flux_lane_health(p_days integer default 30)
returns table (
  lane              text,
  model             text,
  leases            bigint,
  finalized         bigint,
  stranded          bigint,
  reserved_credits  numeric,
  billed_credits    numeric,
  drift_pct         numeric,
  billed_minutes    numeric
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    coalesce(f.lane, 'unknown'),
    coalesce(f.model, 'unknown'),
    count(*)::bigint,
    count(*) filter (where f.status = 'finalized')::bigint,
    count(*) filter (where f.status = 'active' and f.expires_at < now())::bigint,
    round(coalesce(sum(f.reserved_credits), 0)::numeric, 2),
    round(coalesce(sum(f.billed_credits), 0)::numeric, 2),
    case when coalesce(sum(f.reserved_credits), 0) > 0
      then round(100 * (coalesce(sum(f.reserved_credits), 0) - coalesce(sum(f.billed_credits), 0))::numeric
                 / coalesce(sum(f.reserved_credits), 0)::numeric, 1) end,
    round((coalesce(sum(f.billed_seconds), 0) / 60.0)::numeric, 1)
  from public.flux_usage_leases f
  where f.created_at >= now() - make_interval(days => v_days)
  group by 1, 2
  order by 3 desc;
end;
$$;

-- Promo code performance, including codes that have never been redeemed --
-- a code with zero redemptions is exactly the thing worth seeing.
--
-- Attributed revenue is summed per distinct redeeming user in a subquery.
-- Summing `distinct price_usd_cents` over a join would collapse ten redeemers
-- on the same tier into one tier's worth of revenue, which would make the
-- figure worse the more successful the code was.
create or replace function public.admin_promo_performance()
returns table (
  code            text,
  discount_label  text,
  redemptions     bigint,
  max_redemptions integer,
  is_active       boolean,
  valid_until     timestamptz,
  last_redeemed   timestamptz,
  revenue_cents   bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    c.code,
    case
      when c.discount_percent is not null and c.discount_percent > 0
        then c.discount_percent || '% off'
      when c.discount_fixed_usd_cents is not null and c.discount_fixed_usd_cents > 0
        then '$' || round(c.discount_fixed_usd_cents / 100.0, 2) || ' off'
      else 'No discount'
    end,
    (select count(distinct r.user_id) from public.promo_redemptions r
      where r.promo_code_id = c.id),
    c.max_redemptions,
    c.is_active,
    c.valid_until,
    (select max(r.redeemed_at) from public.promo_redemptions r
      where r.promo_code_id = c.id),
    (
      select coalesce(sum(u.price_usd_cents), 0)::bigint
      from (
        select distinct on (r.user_id) r.user_id, pl.price_usd_cents
        from public.promo_redemptions r
        join public.user_subscriptions s
          on s.user_id = r.user_id and s.status in ('active', 'trialing')
        join public.subscription_plans pl on pl.id = s.plan_id
        where r.promo_code_id = c.id
        order by r.user_id, pl.price_usd_cents desc
      ) u
    )
  from public.promo_codes c
  order by 3 desc, c.code;
end;
$$;

-- ---------------------------------------------------------------------------
-- Extended time series
-- ---------------------------------------------------------------------------

-- The original series plus daily actives and daily COGS, so the panel can draw
-- spend against volume on one timeline.
create or replace function public.admin_usage_timeseries_v2(p_days integer default 30)
returns table (
  day          date,
  credits      numeric,
  minutes      numeric,
  requests     bigint,
  sessions     bigint,
  signups      bigint,
  active_users bigint,
  cogs_usd     numeric
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with span as (
    select generate_series(
      (current_date - (v_days - 1))::date, current_date, interval '1 day'
    )::date as day
  ),
  u as (
    select
      created_at::date as day,
      round(sum(credit_cost)::numeric, 1) as credits,
      round((sum(
        case when request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
          then duration_seconds else 0 end
      ) / 60)::numeric, 1) as minutes,
      count(*) as requests,
      count(distinct user_id) as active_users,
      round(sum(public.usage_log_cost_usd(
        request_type, ai_model, tokens_in, tokens_out, duration_seconds, credit_cost
      )), 5) as cogs_usd
    from public.usage_logs
    where created_at >= current_date - (v_days - 1)
    group by 1
  ),
  se as (
    select created_at::date as day, count(*) as sessions
    from public.user_sessions where created_at >= current_date - (v_days - 1) group by 1
  ),
  su as (
    select created_at::date as day, count(*) as signups
    from auth.users where created_at >= current_date - (v_days - 1) group by 1
  )
  select
    span.day,
    coalesce(u.credits, 0)::numeric,
    coalesce(u.minutes, 0)::numeric,
    coalesce(u.requests, 0)::bigint,
    coalesce(se.sessions, 0)::bigint,
    coalesce(su.signups, 0)::bigint,
    coalesce(u.active_users, 0)::bigint,
    coalesce(u.cogs_usd, 0)::numeric
  from span
  left join u on u.day = span.day
  left join se on se.day = span.day
  left join su on su.day = span.day
  order by span.day;
end;
$$;

-- ---------------------------------------------------------------------------
-- Grants
-- ---------------------------------------------------------------------------

revoke all on function public.admin_overview_v2(integer) from public, anon;
revoke all on function public.admin_activation_funnel() from public, anon;
revoke all on function public.admin_context_profile_coverage() from public, anon;
revoke all on function public.admin_retention_cohorts(integer) from public, anon;
revoke all on function public.admin_hourly_activity(integer) from public, anon;
revoke all on function public.admin_meeting_breakdown(integer) from public, anon;
revoke all on function public.admin_request_mix(integer) from public, anon;
revoke all on function public.admin_geo_breakdown() from public, anon;
revoke all on function public.admin_top_accounts(integer, integer) from public, anon;
revoke all on function public.admin_recent_signups(integer) from public, anon;
revoke all on function public.admin_action_queue() from public, anon;
revoke all on function public.admin_flux_lane_health(integer) from public, anon;
revoke all on function public.admin_promo_performance() from public, anon;
revoke all on function public.admin_usage_timeseries_v2(integer) from public, anon;

grant execute on function public.admin_overview_v2(integer) to authenticated, service_role;
grant execute on function public.admin_activation_funnel() to authenticated, service_role;
grant execute on function public.admin_context_profile_coverage() to authenticated, service_role;
grant execute on function public.admin_retention_cohorts(integer) to authenticated, service_role;
grant execute on function public.admin_hourly_activity(integer) to authenticated, service_role;
grant execute on function public.admin_meeting_breakdown(integer) to authenticated, service_role;
grant execute on function public.admin_request_mix(integer) to authenticated, service_role;
grant execute on function public.admin_geo_breakdown() to authenticated, service_role;
grant execute on function public.admin_top_accounts(integer, integer) to authenticated, service_role;
grant execute on function public.admin_recent_signups(integer) to authenticated, service_role;
grant execute on function public.admin_action_queue() to authenticated, service_role;
grant execute on function public.admin_flux_lane_health(integer) to authenticated, service_role;
grant execute on function public.admin_promo_performance() to authenticated, service_role;
grant execute on function public.admin_usage_timeseries_v2(integer) to authenticated, service_role;
