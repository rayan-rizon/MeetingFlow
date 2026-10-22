-- Customer metrics on the admin dashboard (active users, MRR, gross margin,
-- cost, signups, plan mix ...) must describe customers, not the staff who run
-- the panel. Staff accounts (anyone in user_roles) are filtered out through
-- one set of "admin_customer_*" views, and the dashboard functions read those
-- instead of the base tables. Their own consumption is reported separately by
-- admin_staff_usage().
--
-- The views are only reachable from the SECURITY DEFINER admin functions.

create or replace view public.admin_customer_users as
  select u.* from auth.users u
  where u.id not in (select r.user_id from public.user_roles r);

create or replace view public.admin_customer_profiles as
  select p.* from public.profiles p
  where p.id not in (select r.user_id from public.user_roles r);

create or replace view public.admin_customer_usage_logs as
  select l.* from public.usage_logs l
  where l.user_id not in (select r.user_id from public.user_roles r);

create or replace view public.admin_customer_sessions as
  select s.* from public.user_sessions s
  where s.user_id not in (select r.user_id from public.user_roles r);

create or replace view public.admin_customer_subscriptions as
  select s.* from public.user_subscriptions s
  where s.user_id not in (select r.user_id from public.user_roles r);

create or replace view public.admin_customer_pack_purchases as
  select p.* from public.credit_pack_purchases p
  where p.user_id not in (select r.user_id from public.user_roles r);

create or replace view public.admin_customer_usage_summaries as
  select u.* from public.usage_summaries u
  where u.user_id not in (select r.user_id from public.user_roles r);

revoke all on public.admin_customer_users, public.admin_customer_profiles,
  public.admin_customer_usage_logs, public.admin_customer_sessions,
  public.admin_customer_subscriptions, public.admin_customer_pack_purchases,
  public.admin_customer_usage_summaries
  from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Dashboard functions, unchanged except that they read the customer views.
-- ---------------------------------------------------------------------------

-- admin_action_queue
CREATE OR REPLACE FUNCTION public.admin_action_queue()
 RETURNS TABLE(key text, label text, detail text, count bigint, severity text, href text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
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
      (select count(*) from public.admin_customer_subscriptions where status = 'past_due'),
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
      (select count(*) from public.admin_customer_subscriptions s
       join public.subscription_plans p on p.id = s.plan_id
       join public.admin_customer_usage_summaries u
         on u.user_id = s.user_id and u.period_start = date_trunc('month', now())::date
       left join public.credit_pack_balances b on b.user_id = s.user_id
       where s.status in ('active', 'trialing') and p.credit_limit > 0
         and u.total_credits >= p.credit_limit
         and coalesce(b.available_credits, 0) <= 0), 'medium', '/admin/users'
    union all
    select 'canceling', 'set to cancel',
      'Still active, will not renew at period end',
      (select count(*) from public.admin_customer_subscriptions
       where cancel_at_period_end = true and status = 'active'), 'medium', '/admin/users'
    union all
    select 'dormant_paying', 'paying but dormant',
      'On a paid plan with no request in 14 days - churn risk',
      (select count(*) from public.admin_customer_subscriptions s
       join public.subscription_plans p on p.id = s.plan_id
       where s.status = 'active' and p.price_usd_cents > 0
         and not exists (
           select 1 from public.admin_customer_usage_logs l
           where l.user_id = s.user_id and l.created_at >= now() - interval '14 days'
         )), 'medium', '/admin/users'
    union all
    select 'near_limit', 'near their credit limit',
      'Above 80% of this month''s allowance',
      (select count(*) from public.admin_customer_subscriptions s
       join public.subscription_plans p on p.id = s.plan_id
       join public.admin_customer_usage_summaries u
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
      (select count(*) from public.admin_customer_users
       where email_confirmed_at is null
         and created_at < now() - interval '1 day'), 'low', '/admin/users'
  )
  select q.key, q.label, q.detail, q.count, q.severity, q.href
  from q
  where q.count > 0
  order by case q.severity when 'high' then 0 when 'medium' then 1 else 2 end, q.count desc;
end;
$function$;

-- admin_activation_funnel
CREATE OR REPLACE FUNCTION public.admin_activation_funnel()
 RETURNS TABLE(step_key text, label text, users bigint, sort_order integer)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with base as (
    select
      u.id,
      u.email_confirmed_at is not null as verified,
      exists (select 1 from public.admin_customer_usage_logs l where l.user_id = u.id) as activated,
      exists (select 1 from public.admin_customer_sessions s where s.user_id = u.id) as completed,
      (
        select count(distinct l.created_at::date) >= 2
        from public.admin_customer_usage_logs l where l.user_id = u.id
      ) as returned,
      exists (
        select 1 from public.admin_customer_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        where s.user_id = u.id
          and s.status in ('active', 'trialing')
          and p.price_usd_cents > 0
      ) as paying
    from public.admin_customer_users u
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
$function$;

-- admin_context_profile_coverage
CREATE OR REPLACE FUNCTION public.admin_context_profile_coverage()
 RETURNS TABLE(profiles bigint, users bigint, with_resume bigint, with_job_post bigint, top_role text, top_language text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    (select count(*) from public.user_setup_profiles),
    (select count(*) from public.admin_customer_users),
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
$function$;

-- admin_geo_breakdown
CREATE OR REPLACE FUNCTION public.admin_geo_breakdown()
 RETURNS TABLE(country_code text, currency text, users bigint, paying bigint, mrr_cents bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    coalesce(nullif(pr.country_code, ''), 'Unknown'),
    upper(coalesce(nullif(pr.currency, ''), 'USD')),
    count(*)::bigint,
    count(*) filter (
      where s.status in ('active', 'trialing')
        and case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
          then pl.price_bdt_cents else pl.price_usd_cents end > 0
    )::bigint,
    coalesce(sum(
      case when s.status in ('active', 'trialing') then
        case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
          then pl.price_bdt_cents else pl.price_usd_cents end
      else 0 end
    ), 0)::bigint
  from public.admin_customer_profiles pr
  left join public.admin_customer_subscriptions s on s.user_id = pr.id
  left join public.subscription_plans pl on pl.id = s.plan_id
  group by 1, 2
  order by 3 desc;
end;
$function$;

-- admin_hourly_activity
CREATE OR REPLACE FUNCTION public.admin_hourly_activity(p_days integer DEFAULT 30)
 RETURNS TABLE(hour integer, requests bigint, sessions bigint, credits numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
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
    from public.admin_customer_usage_logs where created_at >= v_from group by 1
  ),
  sess as (
    select extract(hour from created_at)::integer as hour, count(*) as sessions
    from public.admin_customer_sessions where created_at >= v_from group by 1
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
$function$;

-- admin_meeting_breakdown
CREATE OR REPLACE FUNCTION public.admin_meeting_breakdown(p_days integer DEFAULT 30)
 RETURNS TABLE(meeting_type text, sessions bigint, users bigint, total_minutes bigint, avg_minutes numeric, avg_questions numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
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
  from public.admin_customer_sessions s
  where s.created_at >= now() - make_interval(days => v_days)
  group by 1
  order by 2 desc;
end;
$function$;

-- admin_near_credit_limit_count
CREATE OR REPLACE FUNCTION public.admin_near_credit_limit_count()
 RETURNS bigint
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_count bigint;
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select count(*) into v_count
  from public.admin_customer_subscriptions s
  join public.subscription_plans pl on pl.id = s.plan_id
  left join public.admin_customer_profiles pr on pr.id = s.user_id
  join public.admin_customer_usage_summaries u
    on u.user_id = s.user_id
   and u.period_start = date_trunc('month', now())::date
  where s.status in ('active', 'trialing')
    and case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
      then coalesce(pl.credit_limit_bdt, pl.credit_limit)
      else pl.credit_limit end > 0
    and u.total_credits >= 0.8 * case
      when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
        then coalesce(pl.credit_limit_bdt, pl.credit_limit)
      else pl.credit_limit end;

  return v_count;
end;
$function$;

-- admin_overview_v2
CREATE OR REPLACE FUNCTION public.admin_overview_v2(p_days integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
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
  from public.admin_customer_subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  where s.status in ('active', 'trialing');

  select coalesce(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
    )), 0)
    into v_cogs
  from public.admin_customer_usage_logs l
  where l.created_at >= v_from;

  select jsonb_build_object(
    'window_days', v_days,
    'generated_at', now(),
    'totals', jsonb_build_object(
      'users', (select count(*) from public.admin_customer_users),
      'verified_users', (select count(*) from public.admin_customer_users where email_confirmed_at is not null),
      'paying_subscribers', (
        select count(*) from public.admin_customer_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        where s.status in ('active', 'trialing') and p.price_usd_cents > 0
      ),
      'trialing', (select count(*) from public.admin_customer_subscriptions where status = 'trialing'),
      'sessions_all_time', (select count(*) from public.admin_customer_sessions),
      'countries', (
        select count(distinct country_code) from public.admin_customer_profiles where country_code is not null
      )
    ),
    'revenue', jsonb_build_object(
      'mrr_cents', v_mrr,
      'arr_cents', v_mrr * 12,
      'arpu_cents', case
        when (select count(*) from public.admin_customer_users) > 0
        then round(v_mrr::numeric / (select count(*) from public.admin_customer_users))
        else 0 end,
      'arppu_cents', (
        select case when count(*) > 0 then round(v_mrr::numeric / count(*)) else 0 end
        from public.admin_customer_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        where s.status in ('active', 'trialing') and p.price_usd_cents > 0
      ),
      'pack_cents', (
        select coalesce(sum(amount_cents), 0) from public.admin_customer_pack_purchases
        where created_at >= v_from
      ),
      'pack_prev_cents', (
        select coalesce(sum(amount_cents), 0) from public.admin_customer_pack_purchases
        where created_at >= v_prev and created_at < v_from
      ),
      'pack_orders', (
        select count(*) from public.admin_customer_pack_purchases where created_at >= v_from
      )
    ),
    'economics', jsonb_build_object(
      'cogs_usd', round(v_cogs, 4),
      'cogs_prev_usd', (
        select round(coalesce(sum(public.usage_log_cost_usd(
          l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
        )), 0), 4)
        from public.admin_customer_usage_logs l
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
        from public.admin_customer_usage_logs l where l.created_at >= v_from
      ),
      'cost_per_session_usd', (
        select case when count(*) > 0 then round(v_cogs / count(*), 4) else 0 end
        from public.admin_customer_sessions where created_at >= v_from
      ),
      'credit_burn_ratio', (
        select case when v_cogs > 0
          then round((coalesce(sum(l.credit_cost), 0) * 0.001)::numeric / v_cogs, 2)
          else null end
        from public.admin_customer_usage_logs l where l.created_at >= v_from
      )
    ),
    'activity', jsonb_build_object(
      'signups', (select count(*) from public.admin_customer_users where created_at >= v_from),
      'signups_prev', (
        select count(*) from public.admin_customer_users where created_at >= v_prev and created_at < v_from
      ),
      'active_users', (
        select count(distinct user_id) from public.admin_customer_usage_logs where created_at >= v_from
      ),
      'active_users_prev', (
        select count(distinct user_id) from public.admin_customer_usage_logs
        where created_at >= v_prev and created_at < v_from
      ),
      'dau', (
        select count(distinct user_id) from public.admin_customer_usage_logs
        where created_at >= now() - interval '1 day'
      ),
      'wau', (
        select count(distinct user_id) from public.admin_customer_usage_logs
        where created_at >= now() - interval '7 days'
      ),
      'mau', (
        select count(distinct user_id) from public.admin_customer_usage_logs
        where created_at >= now() - interval '30 days'
      ),
      'sessions', (select count(*) from public.admin_customer_sessions where created_at >= v_from),
      'sessions_prev', (
        select count(*) from public.admin_customer_sessions
        where created_at >= v_prev and created_at < v_from
      ),
      'requests', (select count(*) from public.admin_customer_usage_logs where created_at >= v_from),
      'requests_prev', (
        select count(*) from public.admin_customer_usage_logs
        where created_at >= v_prev and created_at < v_from
      ),
      'credits', (
        select round(coalesce(sum(credit_cost), 0)::numeric, 1)
        from public.admin_customer_usage_logs where created_at >= v_from
      ),
      'credits_prev', (
        select round(coalesce(sum(credit_cost), 0)::numeric, 1)
        from public.admin_customer_usage_logs where created_at >= v_prev and created_at < v_from
      ),
      'audio_minutes', (
        select round((coalesce(sum(duration_seconds), 0) / 60)::numeric, 1)
        from public.admin_customer_usage_logs
        where created_at >= v_from
          and request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
      ),
      'audio_minutes_prev', (
        select round((coalesce(sum(duration_seconds), 0) / 60)::numeric, 1)
        from public.admin_customer_usage_logs
        where created_at >= v_prev and created_at < v_from
          and request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
      ),
      'meeting_minutes', (
        select coalesce(sum(duration_minutes), 0) from public.admin_customer_sessions
        where created_at >= v_from
      ),
      'avg_session_minutes', (
        select case when count(*) > 0
          then round(avg(duration_minutes)::numeric, 1) else 0 end
        from public.admin_customer_sessions where created_at >= v_from
      ),
      'avg_questions', (
        select case when count(*) > 0
          then round(avg(question_count)::numeric, 1) else 0 end
        from public.admin_customer_sessions where created_at >= v_from
      ),
      'p95_latency_ms', (
        select percentile_disc(0.95) within group (
          order by round(duration_seconds * 1000)
        )::integer
        from public.admin_customer_usage_logs
        where created_at >= v_from
          and request_type in ('gemini_stream', 'gemini_generate', 'openrouter_stream', 'openrouter_generate')
      )
    ),
    'risk', jsonb_build_object(
      'past_due', (select count(*) from public.admin_customer_subscriptions where status = 'past_due'),
      'canceling', (
        select count(*) from public.admin_customer_subscriptions
        where cancel_at_period_end = true and status = 'active'
      ),
      'renewing_7d', (
        select count(*) from public.admin_customer_subscriptions
        where status = 'active'
          and current_period_end between now() and now() + interval '7 days'
      ),
      'near_credit_limit', (
        select count(*)
        from public.admin_customer_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        join public.admin_customer_usage_summaries u
          on u.user_id = s.user_id and u.period_start = date_trunc('month', now())::date
        where s.status in ('active', 'trialing')
          and p.credit_limit > 0
          and u.total_credits >= p.credit_limit * 0.8
      ),
      'unverified', (
        select count(*) from public.admin_customer_users
        where email_confirmed_at is null and created_at < now() - interval '1 day'
      ),
      'dormant_paying', (
        select count(*)
        from public.admin_customer_subscriptions s
        join public.subscription_plans p on p.id = s.plan_id
        where s.status = 'active' and p.price_usd_cents > 0
          and not exists (
            select 1 from public.admin_customer_usage_logs l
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
$function$;

-- admin_plan_breakdown
CREATE OR REPLACE FUNCTION public.admin_plan_breakdown()
 RETURNS TABLE(plan_id text, plan_name text, price_usd_cents integer, subscribers bigint, mrr_cents bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    p.id,
    p.name,
    p.price_usd_cents,
    count(s.id)::bigint,
    (count(s.id) * p.price_usd_cents)::bigint
  from public.subscription_plans p
  left join public.admin_customer_subscriptions s
    on s.plan_id = p.id and s.status in ('active', 'trialing')
  group by p.id, p.name, p.price_usd_cents, p.sort_order
  order by p.sort_order;
end;
$function$;

-- admin_recent_signups_v2
CREATE OR REPLACE FUNCTION public.admin_recent_signups_v2(p_limit integer DEFAULT 8)
 RETURNS TABLE(user_id uuid, email text, full_name text, created_at timestamp with time zone, verified boolean, country_code text, plan_name text, paid boolean, onboarded boolean, requests bigint, sessions bigint, signup_channel text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
    select r.*, a.channel from public.admin_recent_signups(p_limit) r
    left join public.signup_acquisition a on a.user_id = r.user_id
    order by r.created_at desc;
end;
$function$;

-- admin_request_mix
CREATE OR REPLACE FUNCTION public.admin_request_mix(p_days integer DEFAULT 30)
 RETURNS TABLE(request_type text, lane text, requests bigint, users bigint, credits numeric, cost_usd numeric, audio_minutes numeric, avg_latency_ms integer, tokens bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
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
  from public.admin_customer_usage_logs l
  where l.created_at >= now() - make_interval(days => v_days)
  group by 1, 2
  order by 6 desc nulls last;
end;
$function$;

-- admin_retention_cohorts
CREATE OR REPLACE FUNCTION public.admin_retention_cohorts(p_weeks integer DEFAULT 6)
 RETURNS TABLE(cohort date, size bigint, w0 bigint, w1 bigint, w2 bigint, w3 bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_weeks integer := least(greatest(coalesce(p_weeks, 6), 1), 26);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with members as (
    select date_trunc('week', u.created_at)::date as cohort, u.id as user_id
    from public.admin_customer_users u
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
    join public.admin_customer_usage_logs l on l.user_id = m.user_id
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
$function$;

-- admin_revenue_by_currency
CREATE OR REPLACE FUNCTION public.admin_revenue_by_currency(p_days integer DEFAULT 30)
 RETURNS TABLE(currency text, subscribers bigint, recurring_mrr_cents bigint, pack_cents bigint, pack_prev_cents bigint, pack_orders bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
  v_from timestamptz := now() - make_interval(days => v_days);
  v_prev timestamptz := now() - make_interval(days => v_days * 2);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with subscription_revenue as (
    select
      upper(coalesce(nullif(pr.currency, ''), 'USD')) as currency,
      count(*)::bigint as subscribers,
      coalesce(sum(
        case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
          then pl.price_bdt_cents else pl.price_usd_cents end
      ), 0)::bigint as recurring_mrr_cents
    from public.admin_customer_subscriptions s
    join public.subscription_plans pl on pl.id = s.plan_id
    left join public.admin_customer_profiles pr on pr.id = s.user_id
    where s.status in ('active', 'trialing')
      and case when upper(coalesce(nullif(pr.currency, ''), 'USD')) = 'BDT'
        then pl.price_bdt_cents else pl.price_usd_cents end > 0
    group by 1
  ), pack_revenue as (
    select
      upper(coalesce(nullif(p.currency, ''), 'USD')) as currency,
      coalesce(sum(p.amount_cents) filter (where p.created_at >= v_from), 0)::bigint as pack_cents,
      coalesce(sum(p.amount_cents) filter (
        where p.created_at >= v_prev and p.created_at < v_from
      ), 0)::bigint as pack_prev_cents,
      count(*) filter (where p.created_at >= v_from)::bigint as pack_orders
    from public.admin_customer_pack_purchases p
    where p.created_at >= v_prev
    group by 1
  ), currencies as (
    select sr.currency from subscription_revenue sr
    union
    select pr.currency from pack_revenue pr
  )
  select
    c.currency,
    coalesce(sr.subscribers, 0),
    coalesce(sr.recurring_mrr_cents, 0),
    coalesce(pr.pack_cents, 0),
    coalesce(pr.pack_prev_cents, 0),
    coalesce(pr.pack_orders, 0)
  from currencies c
  left join subscription_revenue sr on sr.currency = c.currency
  left join pack_revenue pr on pr.currency = c.currency
  order by c.currency;
end;
$function$;

-- admin_top_accounts
CREATE OR REPLACE FUNCTION public.admin_top_accounts(p_days integer DEFAULT 30, p_limit integer DEFAULT 8)
 RETURNS TABLE(user_id uuid, email text, full_name text, plan_name text, requests bigint, credits numeric, cost_usd numeric, plan_cents integer, margin_usd numeric, last_seen timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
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
      l.user_id as uid,
      count(*) as requests,
      round(coalesce(sum(l.credit_cost), 0)::numeric, 1) as credits,
      round(sum(public.usage_log_cost_usd(
        l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
      )), 4) as cost_usd,
      max(l.created_at) as last_seen
    from public.admin_customer_usage_logs l
    where l.created_at >= now() - make_interval(days => v_days)
    group by l.user_id
  )
  select
    sp.uid,
    coalesce(pr.email, u.email, '-'),
    pr.full_name,
    coalesce(pl.name, 'No plan'),
    sp.requests,
    sp.credits,
    sp.cost_usd,
    coalesce(pl.price_usd_cents, 0),
    round(coalesce(pl.price_usd_cents, 0) / 100.0 - sp.cost_usd, 4),
    sp.last_seen
  from spend sp
  left join public.admin_customer_users u on u.id = sp.uid
  left join public.admin_customer_profiles pr on pr.id = sp.uid
  left join public.admin_customer_subscriptions s
    on s.user_id = sp.uid and s.status in ('active', 'trialing')
  left join public.subscription_plans pl on pl.id = s.plan_id
  order by sp.cost_usd desc
  limit v_limit;
end;
$function$;

-- admin_usage_timeseries_v2
CREATE OR REPLACE FUNCTION public.admin_usage_timeseries_v2(p_days integer DEFAULT 30)
 RETURNS TABLE(day date, credits numeric, minutes numeric, requests bigint, sessions bigint, signups bigint, active_users bigint, cogs_usd numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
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
    from public.admin_customer_usage_logs
    where created_at >= current_date - (v_days - 1)
    group by 1
  ),
  se as (
    select created_at::date as day, count(*) as sessions
    from public.admin_customer_sessions where created_at >= current_date - (v_days - 1) group by 1
  ),
  su as (
    select created_at::date as day, count(*) as signups
    from public.admin_customer_users where created_at >= current_date - (v_days - 1) group by 1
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
$function$;

-- admin_recent_signups
CREATE OR REPLACE FUNCTION public.admin_recent_signups(p_limit integer DEFAULT 8)
 RETURNS TABLE(user_id uuid, email text, full_name text, created_at timestamp with time zone, verified boolean, country_code text, plan_name text, paid boolean, onboarded boolean, requests bigint, sessions bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public', 'pg_catalog'
AS $function$
declare
  v_limit integer := least(greatest(coalesce(p_limit, 8), 1), 50);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    u.id,
    coalesce(pr.email, u.email, '-'),
    pr.full_name,
    u.created_at,
    u.email_confirmed_at is not null,
    pr.country_code,
    coalesce(pl.name, 'Free'),
    coalesce(pl.price_usd_cents, 0) > 0,
    exists (select 1 from public.user_setup_profiles sp where sp.user_id = u.id),
    (select count(*) from public.admin_customer_usage_logs l where l.user_id = u.id),
    (select count(*) from public.admin_customer_sessions se where se.user_id = u.id)
  from public.admin_customer_users u
  left join public.admin_customer_profiles pr on pr.id = u.id
  left join public.admin_customer_subscriptions s
    on s.user_id = u.id and s.status in ('active', 'trialing')
  left join public.subscription_plans pl on pl.id = s.plan_id
  order by u.created_at desc
  limit v_limit;
end;
$function$;

-- ---------------------------------------------------------------------------
-- Staff usage: what the people running the panel consume themselves.
-- ---------------------------------------------------------------------------

create or replace function public.admin_staff_usage(p_days integer default 30)
returns table(
  user_id uuid,
  email text,
  full_name text,
  role text,
  requests bigint,
  credits numeric,
  cost_usd numeric,
  audio_minutes numeric,
  sessions bigint,
  last_seen timestamptz
)
language plpgsql
stable
security definer
set search_path to 'public', 'pg_catalog'
as $function$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  select
    r.user_id,
    coalesce(pr.email, u.email::text, '-'),
    pr.full_name,
    r.role::text,
    coalesce(l.requests, 0)::bigint,
    coalesce(l.credits, 0)::numeric,
    coalesce(l.cost_usd, 0)::numeric,
    coalesce(l.audio_minutes, 0)::numeric,
    (select count(*) from public.user_sessions se
      where se.user_id = r.user_id
        and se.created_at >= now() - make_interval(days => v_days))::bigint,
    l.last_seen
  from public.user_roles r
  left join auth.users u on u.id = r.user_id
  left join public.profiles pr on pr.id = r.user_id
  left join lateral (
    select
      count(*) as requests,
      round(coalesce(sum(x.credit_cost), 0)::numeric, 1) as credits,
      round(coalesce(sum(public.usage_log_cost_usd(
        x.request_type, x.ai_model, x.tokens_in, x.tokens_out,
        x.duration_seconds, x.credit_cost
      )), 0), 4) as cost_usd,
      round((coalesce(sum(x.duration_seconds) filter (
        where x.request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
      ), 0) / 60)::numeric, 1) as audio_minutes,
      max(x.created_at) as last_seen
    from public.usage_logs x
    where x.user_id = r.user_id
      and x.created_at >= now() - make_interval(days => v_days)
  ) l on true
  order by l.cost_usd desc nulls last, r.user_id;
end;
$function$;

revoke all on function public.admin_staff_usage(integer) from public, anon;
grant execute on function public.admin_staff_usage(integer) to authenticated, service_role;
