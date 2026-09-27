-- Admin visibility for the live-transcription providers, honest cost
-- estimates, and a user-facing service status.
--
-- 1. admin_flux_lane_health and the "stranded leases" action item still read
--    flux_usage_leases, which has had no writes since 2026-08-25. Every live
--    lease (Flux, Nova-3, Soniox) is in deepgram_stream_usage_leases, so the
--    panel showed nothing current and a stuck lease holding a user's credits
--    was invisible.
-- 2. admin_system_health seeds only Deepgram under flux-relay; a silent Soniox
--    lane was absent rather than visibly idle.
-- 3. The action queue gains "provider account failing" (an out-of-credit or
--    rejected-key refusal not yet followed by a success) and "out of credits"
--    (users who cannot use AI features right now).
-- 4. Cost estimates: Nova-3 streaming had no rate (it echoed billed credits as
--    cost), and OpenRouter answers were priced at list rate although they
--    settle on OpenRouter's billed `usage.cost` — prompt caching makes that
--    ~half of list, so the panel overstated answer cost ~2x. Settled credits
--    divided by the 1.20 buffer are the real cost.
-- 5. get_service_status(): what a signed-in user sees when a feature is down.

create or replace function public.admin_flux_lane_health(p_days integer default 30)
 returns table(lane text, model text, leases bigint, finalized bigint, stranded bigint, reserved_credits numeric, billed_credits numeric, drift_pct numeric, billed_minutes numeric)
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_catalog'
as $function$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with leases as (
    select l.lane, l.model, l.status, l.expires_at, l.reserved_credits,
           l.billed_credits, l.billed_seconds
    from public.deepgram_stream_usage_leases l
    where l.started_at >= now() - make_interval(days => v_days)
    union all
    select f.lane, f.model, f.status, f.expires_at, f.reserved_credits,
           f.billed_credits, f.billed_seconds
    from public.flux_usage_leases f
    where f.created_at >= now() - make_interval(days => v_days)
  )
  select
    coalesce(x.lane, 'unknown'),
    coalesce(x.model, 'unknown'),
    count(*)::bigint,
    count(*) filter (where x.status in ('finalized', 'expired'))::bigint,
    count(*) filter (where x.status = 'active' and x.expires_at < now())::bigint,
    round(coalesce(sum(x.reserved_credits), 0)::numeric, 2),
    round(coalesce(sum(x.billed_credits), 0)::numeric, 2),
    case when coalesce(sum(x.reserved_credits), 0) > 0
      then round(100 * (coalesce(sum(x.reserved_credits), 0) - coalesce(sum(x.billed_credits), 0))::numeric
                 / coalesce(sum(x.reserved_credits), 0)::numeric, 1) end,
    round((coalesce(sum(x.billed_seconds), 0) / 60.0)::numeric, 1)
  from leases x
  group by 1, 2
  order by 3 desc;
end;
$function$;

create or replace function public.admin_system_health()
 returns table(component text, provider text, status text, success_rate numeric, p95_latency_ms integer, last_checked_at timestamp with time zone, last_error_code text)
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_catalog'
as $function$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with expected(component, provider) as (values
    ('database','Supabase'), ('ai-proxy','OpenRouter'), ('nova-stt','OpenRouter'),
    ('flux-relay','Deepgram'), ('flux-relay','Soniox'), ('vision','OpenAI'),
    ('stripe-webhook','Stripe')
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
        filter (where e.error_code is not null))[1] as error_code,
      (array_agg(e.status order by e.created_at desc))[1] as latest_status,
      (array_agg(e.error_code order by e.created_at desc))[1] as latest_code
    from public.provider_health_events e
    where e.created_at >= now() - interval '24 hours'
    group by e.component, e.provider
  )
  select
    s.comp, s.prov,
    case
      -- An account that is out of credit or has lost its key stays down until
      -- a request succeeds, however good the day's average looks.
      when s.latest_status = 'error'
        and s.latest_code in ('PROVIDER_OUT_OF_CREDIT', 'PROVIDER_AUTH_FAILED') then 'down'
      when s.ok_events::numeric / greatest(s.events, 1) >= .95 then 'ok'
      else 'degraded'
    end::text,
    round(100 * s.ok_events::numeric / greatest(s.events, 1), 1),
    s.p95, s.checked_at, s.error_code
  from stats s

  union all

  select
    x.component, x.provider,
    (case when x.component = 'database' then 'ok' else 'idle' end)::text,
    (case when x.component = 'database' then 100 else 0 end)::numeric,
    null::integer,
    case when x.component = 'database' then now() end,
    null::text
  from expected x
  where not exists (
    select 1 from stats s2 where s2.comp = x.component and s2.prov = x.provider
  )

  order by 1, 2;
end;
$function$;

create or replace function public.admin_action_queue()
 returns table(key text, label text, detail text, count bigint, severity text, href text)
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_catalog'
as $function$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with latest as (
    select distinct on (e.component, e.provider)
      e.component, e.provider, e.status, e.error_code
    from public.provider_health_events e
    where e.created_at >= now() - interval '24 hours'
    order by e.component, e.provider, e.created_at desc
  ),
  q as (
    select 'provider_account' as key, 'provider accounts failing' as label,
      'Out of credit or rejected API key - every user of that feature is affected until it is fixed' as detail,
      (select count(*) from latest l
       where l.status = 'error'
         and l.error_code in ('PROVIDER_OUT_OF_CREDIT', 'PROVIDER_AUTH_FAILED')) as count,
      'high' as severity, '/admin/health' as href
    union all
    select 'past_due', 'past due',
      'Payment failed - access continues until Stripe gives up',
      (select count(*) from public.user_subscriptions where status = 'past_due'),
      'high', '/admin/users?status=past_due'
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
    select 'stale_leases', 'stranded live-transcription leases',
      'Reserved credits never finalised - these hold user balance hostage',
      (select count(*) from public.deepgram_stream_usage_leases
       where status = 'active' and expires_at < now())
      + (select count(*) from public.flux_usage_leases
         where status = 'active' and expires_at < now()),
      'high', '/admin/health'
    union all
    select 'out_of_credits', 'out of credits',
      'Used the whole allowance this month with no pack credit left - AI features are stopped',
      (select count(*) from public.user_subscriptions s
       join public.subscription_plans p on p.id = s.plan_id
       join public.usage_summaries u
         on u.user_id = s.user_id and u.period_start = date_trunc('month', now())::date
       left join public.credit_pack_balances b on b.user_id = s.user_id
       where s.status in ('active', 'trialing') and p.credit_limit > 0
         and u.total_credits >= p.credit_limit
         and coalesce(b.available_credits, 0) <= 0), 'medium', '/admin/users'
    union all
    select 'canceling', 'set to cancel',
      'Still active, will not renew at period end',
      (select count(*) from public.user_subscriptions
       where cancel_at_period_end = true and status = 'active'), 'medium', '/admin/users'
    union all
    select 'dormant_paying', 'paying but dormant',
      'On a paid plan with no request in 14 days - churn risk',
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
         and u.total_credits >= p.credit_limit * 0.8
         and u.total_credits < p.credit_limit), 'medium', '/admin/users'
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
$function$;

create or replace function public.usage_log_cost_usd(p_request_type text, p_model text, p_tokens_in integer, p_tokens_out integer, p_duration_seconds double precision, p_credit_cost double precision)
 returns numeric
 language sql
 immutable
 set search_path to ''
as $function$
  select case
    when p_request_type = 'deepgram_flux' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'flux-general-multi' then 0.0078 else 0.0065 end
    when p_request_type = 'deepgram_nova' then
      (coalesce(p_duration_seconds, 0) / 60) * 0.0048
    -- Soniox is priced per audio HOUR; keep the division visible.
    when p_request_type = 'soniox_stream' then
      (coalesce(p_duration_seconds, 0) / 60) * (0.12 / 60)
    when p_request_type = 'openrouter_stt' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case
            when p_model = 'microsoft/mai-transcribe-2' then 0.10 / 60
            else 0.0043
          end
        * 1.055
    when p_request_type = 'openai_stt' then
      (coalesce(p_duration_seconds, 0) / 60) * 0.0060
    when p_model = 'typesafe/jev-1.13' then
      coalesce(p_tokens_in, 0) * 0.042 / 1000000 * 1.055
    -- Answers settle on OpenRouter's billed usage.cost (cache discounts
    -- included) times the 1.20 buffer, so the settled credits are the truth.
    when p_request_type in ('openrouter_stream', 'openrouter_generate', 'openrouter_vision') then
      coalesce(p_credit_cost, 0) * 0.001 / 1.20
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
$function$;

create or replace function public.admin_ai_usage_breakdown(p_days integer default 30)
 returns table(provider text, model text, requests bigint, tokens_in bigint, tokens_out bigint, audio_minutes numeric, credits numeric, estimated_cost_usd numeric)
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_catalog'
as $function$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  return query select
    case when l.request_type in ('deepgram_flux', 'deepgram_nova') then 'Deepgram'
         when l.request_type = 'soniox_stream' then 'Soniox'
         when l.request_type in ('openrouter_stt', 'openrouter_decision') then 'OpenRouter'
         when l.request_type in ('openrouter_generate', 'openrouter_stream', 'openrouter_vision') then 'OpenRouter'
         when l.ai_model like 'deepseek/%' or l.ai_model like 'typesafe/%' then 'OpenRouter'
         when l.ai_model like 'gemini-%' then 'Google' else 'OpenAI' end,
    coalesce(l.ai_model, 'unknown'), count(*), coalesce(sum(l.tokens_in),0), coalesce(sum(l.tokens_out),0),
    round((sum(case when l.request_type in ('deepgram_flux','deepgram_nova','soniox_stream','openrouter_stt','openai_stt') then l.duration_seconds else 0 end)/60)::numeric,2),
    round(coalesce(sum(l.credit_cost),0)::numeric,2),
    round(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
    ))::numeric, 6)
  from public.usage_logs l where l.created_at >= now() - make_interval(days => least(greatest(p_days,1),365))
  group by 1,2 order by 8 desc;
end;
$function$;

-- What a signed-in user is told when a feature is failing. Feature names, not
-- providers or error codes; only features that are not healthy are returned.
create or replace function public.get_service_status()
 returns table(feature text, status text, message text, since timestamp with time zone)
 language sql
 stable security definer
 set search_path to 'public', 'pg_catalog'
as $function$
  with recent as (
    select e.component, e.provider, e.status, e.error_code, e.created_at
    from public.provider_health_events e
    where e.created_at >= now() - interval '15 minutes'
  ),
  per_provider as (
    select
      r.component,
      r.provider,
      count(*) filter (where r.status = 'error') as errors,
      count(*) filter (where r.status = 'ok') as oks,
      (array_agg(r.status order by r.created_at desc))[1] as latest_status,
      (array_agg(r.error_code order by r.created_at desc))[1] as latest_code,
      min(r.created_at) filter (where r.status = 'error') as first_error
    from recent r
    group by r.component, r.provider
  ),
  judged as (
    select
      p.component,
      case
        when p.latest_status = 'error'
          and p.latest_code in ('PROVIDER_OUT_OF_CREDIT', 'PROVIDER_AUTH_FAILED') then 'down'
        when p.errors >= 3 and p.oks = 0 then 'down'
        when p.errors >= 3 and p.errors::numeric / (p.errors + p.oks) >= 0.25 then 'degraded'
        else 'ok'
      end as status,
      p.first_error
    from per_provider p
  ),
  worst as (
    select j.component,
      case when bool_or(j.status = 'down') then 'down' else 'degraded' end as status,
      min(j.first_error) as since
    from judged j
    where j.status <> 'ok'
    group by j.component
  )
  select
    case w.component
      when 'flux-relay' then 'Live transcription'
      when 'ai-proxy' then 'AI answers'
      when 'nova-stt' then 'Backup transcription'
      when 'vision' then 'Screen analysis'
      when 'stripe-webhook' then 'Plan changes and payments'
      else w.component
    end,
    w.status,
    case w.component
      when 'flux-relay' then case when w.status = 'down'
        then 'Live transcription is unavailable right now. The app switches to slower transcription automatically; we are working on it.'
        else 'Live transcription is having intermittent problems. Captions may lag or reconnect.' end
      when 'ai-proxy' then case when w.status = 'down'
        then 'AI answers are unavailable right now. Your credits are not charged for failed answers.'
        else 'AI answers are slower or failing intermittently.' end
      when 'nova-stt' then 'Backup transcription is having problems.'
      when 'vision' then 'Screen analysis is having problems.'
      when 'stripe-webhook' then 'Plan changes may take a few minutes to appear. Payments are not lost.'
      else 'This feature is having problems.'
    end,
    w.since
  from worst w
  order by case w.status when 'down' then 0 else 1 end;
$function$;

revoke all on function public.get_service_status() from public, anon;
grant execute on function public.get_service_status() to authenticated;
