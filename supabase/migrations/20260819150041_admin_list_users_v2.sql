-- Richer user directory.
--
-- Adds three things `admin_list_users` could not do, each of which the
-- redesigned panel needs:
--   * a `status` filter, so the action queue's "N past due" can link straight
--     at the accounts in question instead of dropping the operator into an
--     unfiltered list and asking them to find them;
--   * lifetime request/session/cost counters, so a row says whether an account
--     is worth anything rather than only what it is entitled to;
--   * an explicit sort, so "who is burning the most" is one click and not a
--     manual scan of every page.
--
-- The original stays in place: it is a narrower contract and nothing is served
-- by breaking a working function to save a name.
create or replace function public.admin_list_users_v2(
  p_search text default null,
  p_plan   text default null,
  p_status text default null,
  p_sort   text default 'recent',
  p_limit  integer default 25,
  p_offset integer default 0
)
returns table (
  user_id              uuid,
  email                text,
  full_name            text,
  created_at           timestamptz,
  last_sign_in_at      timestamptz,
  verified             boolean,
  country_code         text,
  plan_id              text,
  plan_name            text,
  plan_cents           integer,
  status               text,
  cancel_at_period_end boolean,
  current_period_end   timestamptz,
  credits_used         numeric,
  credit_limit         integer,
  minutes_used         numeric,
  usage_limit_minutes  integer,
  is_staff             boolean,
  lifetime_requests    bigint,
  lifetime_sessions    bigint,
  lifetime_cost_usd    numeric,
  last_active_at       timestamptz,
  total_count          bigint
)
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_limit  integer := least(greatest(coalesce(p_limit, 25), 1), 200);
  v_offset integer := greatest(coalesce(p_offset, 0), 0);
  v_search text := nullif(trim(coalesce(p_search, '')), '');
  v_status text := nullif(trim(coalesce(p_status, '')), '');
  v_sort   text := coalesce(nullif(trim(coalesce(p_sort, '')), ''), 'recent');
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with matched as (
    select
      u.id,
      u.email::text as email,
      pr.full_name,
      u.created_at,
      u.last_sign_in_at,
      (u.email_confirmed_at is not null) as verified,
      pr.country_code,
      s.plan_id,
      pl.name as plan_name,
      coalesce(pl.price_usd_cents, 0) as plan_cents,
      s.status,
      s.cancel_at_period_end,
      s.current_period_end,
      coalesce(us.total_credits, 0)::numeric as credits_used,
      coalesce(pl.credit_limit, 0) as credit_limit,
      coalesce(us.total_minutes, 0)::numeric as minutes_used,
      coalesce(pl.usage_limit_minutes, 0) as usage_limit_minutes,
      (r.user_id is not null) as is_staff,
      coalesce(sp.requests, 0)::bigint as lifetime_requests,
      coalesce(se.sessions, 0)::bigint as lifetime_sessions,
      coalesce(sp.cost_usd, 0)::numeric as lifetime_cost_usd,
      sp.last_active_at
    from auth.users u
    left join public.profiles pr on pr.id = u.id
    left join public.user_subscriptions s on s.user_id = u.id
    left join public.subscription_plans pl on pl.id = s.plan_id
    left join public.user_roles r on r.user_id = u.id
    left join lateral (
      select su.total_credits, su.total_minutes
      from public.usage_summaries su
      where su.user_id = u.id
      order by su.period_start desc
      limit 1
    ) us on true
    left join lateral (
      select
        count(*) as requests,
        round(sum(public.usage_log_cost_usd(
          l.request_type, l.ai_model, l.tokens_in, l.tokens_out,
          l.duration_seconds, l.credit_cost
        )), 4) as cost_usd,
        max(l.created_at) as last_active_at
      from public.usage_logs l
      where l.user_id = u.id
    ) sp on true
    left join lateral (
      select count(*) as sessions
      from public.user_sessions ss
      where ss.user_id = u.id
    ) se on true
    where
      (v_search is null
        or u.email ilike '%' || v_search || '%'
        or coalesce(pr.full_name, '') ilike '%' || v_search || '%')
      and (p_plan is null or s.plan_id = p_plan)
      and (
        v_status is null
        -- Three of the filters are not subscription statuses at all, so they
        -- are matched explicitly before falling through to `status = ?`.
        or (v_status = 'canceling'
              and s.cancel_at_period_end = true and s.status = 'active')
        or (v_status = 'unverified' and u.email_confirmed_at is null)
        or (v_status = 'staff' and r.user_id is not null)
        or (v_status not in ('canceling', 'unverified', 'staff')
              and s.status = v_status)
      )
  )
  select
    m.id, m.email, m.full_name, m.created_at, m.last_sign_in_at, m.verified,
    m.country_code, m.plan_id, m.plan_name, m.plan_cents, m.status,
    m.cancel_at_period_end, m.current_period_end, m.credits_used,
    m.credit_limit, m.minutes_used, m.usage_limit_minutes, m.is_staff,
    m.lifetime_requests, m.lifetime_sessions, m.lifetime_cost_usd,
    m.last_active_at,
    (select count(*) from matched)::bigint
  from matched m
  order by
    case when v_sort = 'cost'   then m.lifetime_cost_usd end desc nulls last,
    case when v_sort = 'usage'  then m.credits_used      end desc nulls last,
    case when v_sort = 'active' then m.last_active_at    end desc nulls last,
    case when v_sort = 'value'  then m.plan_cents        end desc nulls last,
    m.created_at desc
  limit v_limit offset v_offset;
end;
$$;

revoke all on function public.admin_list_users_v2(text, text, text, text, integer, integer) from public, anon;
grant execute on function public.admin_list_users_v2(text, text, text, text, integer, integer) to authenticated, service_role;
