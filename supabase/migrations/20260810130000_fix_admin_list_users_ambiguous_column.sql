-- Fix: admin_list_users raised "column reference user_id is ambiguous".
--
-- The function's RETURNS TABLE declares an OUT parameter named `user_id`,
-- which PL/pgSQL treats as an in-scope variable throughout the function body.
-- The lateral subquery's `where user_id = u.id` was unqualified, so Postgres
-- could not tell whether `user_id` meant that OUT parameter or
-- usage_summaries.user_id. Qualifying the column reference resolves it.

create or replace function public.admin_list_users(
  p_search text default null,
  p_plan   text default null,
  p_limit  integer default 25,
  p_offset integer default 0
)
returns table (
  user_id          uuid,
  email            text,
  full_name        text,
  created_at       timestamptz,
  last_sign_in_at  timestamptz,
  plan_id          text,
  plan_name        text,
  status           text,
  cancel_at_period_end boolean,
  current_period_end timestamptz,
  credits_used     numeric,
  credit_limit     integer,
  minutes_used     numeric,
  usage_limit_minutes integer,
  is_staff         boolean,
  total_count      bigint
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
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with matched as (
    select
      u.id,
      u.email::text            as email,
      pr.full_name,
      u.created_at,
      u.last_sign_in_at,
      s.plan_id,
      pl.name                  as plan_name,
      s.status,
      s.cancel_at_period_end,
      s.current_period_end,
      coalesce(us.total_credits, 0)::numeric as credits_used,
      coalesce(pl.credit_limit, 0)           as credit_limit,
      coalesce(us.total_minutes, 0)::numeric as minutes_used,
      coalesce(pl.usage_limit_minutes, 0)    as usage_limit_minutes,
      (r.user_id is not null)                as is_staff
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
    where
      (v_search is null
        or u.email ilike '%' || v_search || '%'
        or coalesce(pr.full_name, '') ilike '%' || v_search || '%')
      and (p_plan is null or s.plan_id = p_plan)
  )
  select
    m.id, m.email, m.full_name, m.created_at, m.last_sign_in_at,
    m.plan_id, m.plan_name, m.status, m.cancel_at_period_end,
    m.current_period_end, m.credits_used, m.credit_limit,
    m.minutes_used, m.usage_limit_minutes, m.is_staff,
    (select count(*) from matched)::bigint
  from matched m
  order by m.created_at desc
  limit v_limit offset v_offset;
end;
$$;

revoke all on function public.admin_list_users(text, text, integer, integer) from public;
grant execute on function public.admin_list_users(text, text, integer, integer) to authenticated, service_role;
