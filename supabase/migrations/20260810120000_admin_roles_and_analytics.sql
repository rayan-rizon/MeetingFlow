-- ============================================================================
-- Admin panel: role table, guards, RLS policies and analytics RPCs.
--
-- Design notes
--   * Roles live in their own table rather than a column on `profiles` so that
--     `is_admin()` never has to read a table the caller can update.
--   * `user_roles` is writable by `service_role` only. Nobody can escalate
--     themselves to admin through the anon/authenticated API — the first admin
--     is granted from the SQL editor or a server-side key.
--   * Every RPC is SECURITY DEFINER *and* re-checks `is_admin()` in its body,
--     so being callable by `authenticated` is not the same as being usable.
--   * `search_path` is pinned on every SECURITY DEFINER function.
-- ============================================================================

create table if not exists public.user_roles (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  role       text not null check (role in ('admin', 'support')),
  granted_by uuid references auth.users (id) on delete set null,
  created_at timestamptz not null default now()
);

comment on table public.user_roles is
  'Staff roles. Writable by service_role only; see is_admin()/is_staff().';

alter table public.user_roles enable row level security;

-- ---------------------------------------------------------------------------
-- Guards
-- ---------------------------------------------------------------------------

create or replace function public.is_admin(p_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public, pg_catalog
as $$
  select exists (
    select 1 from public.user_roles
    where user_id = p_user and role = 'admin'
  );
$$;

create or replace function public.is_staff(p_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public, pg_catalog
as $$
  select exists (
    select 1 from public.user_roles
    where user_id = p_user and role in ('admin', 'support')
  );
$$;

revoke all on function public.is_admin(uuid) from public;
revoke all on function public.is_staff(uuid) from public;
grant execute on function public.is_admin(uuid) to authenticated, service_role;
grant execute on function public.is_staff(uuid) to authenticated, service_role;

-- ---------------------------------------------------------------------------
-- RLS: staff read across tenant data, admin writes where it makes sense.
-- These are additive; the existing "own row" policies are untouched.
-- ---------------------------------------------------------------------------

drop policy if exists "Users can view own role" on public.user_roles;
create policy "Users can view own role"
  on public.user_roles for select to authenticated
  using ((select auth.uid()) = user_id);

drop policy if exists "Admins can view all roles" on public.user_roles;
create policy "Admins can view all roles"
  on public.user_roles for select to authenticated
  using (public.is_admin());

drop policy if exists "Service role manages roles" on public.user_roles;
create policy "Service role manages roles"
  on public.user_roles for all to service_role
  using (true) with check (true);

drop policy if exists "Staff can view all profiles" on public.profiles;
create policy "Staff can view all profiles"
  on public.profiles for select to authenticated
  using (public.is_staff());

drop policy if exists "Staff can view all subscriptions" on public.user_subscriptions;
create policy "Staff can view all subscriptions"
  on public.user_subscriptions for select to authenticated
  using (public.is_staff());

drop policy if exists "Admins can update subscriptions" on public.user_subscriptions;
create policy "Admins can update subscriptions"
  on public.user_subscriptions for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Staff can view all usage logs" on public.usage_logs;
create policy "Staff can view all usage logs"
  on public.usage_logs for select to authenticated
  using (public.is_staff());

drop policy if exists "Staff can view all usage summaries" on public.usage_summaries;
create policy "Staff can view all usage summaries"
  on public.usage_summaries for select to authenticated
  using (public.is_staff());

drop policy if exists "Staff can view all sessions" on public.user_sessions;
create policy "Staff can view all sessions"
  on public.user_sessions for select to authenticated
  using (public.is_staff());

-- Plans: everyone already reads active plans. Admins read inactive ones too
-- (so they can re-activate a retired tier) and are the only ones who can write.
drop policy if exists "Admins can view all plans" on public.subscription_plans;
create policy "Admins can view all plans"
  on public.subscription_plans for select to authenticated
  using (public.is_admin());

drop policy if exists "Admins can insert plans" on public.subscription_plans;
create policy "Admins can insert plans"
  on public.subscription_plans for insert to authenticated
  with check (public.is_admin());

drop policy if exists "Admins can update plans" on public.subscription_plans;
create policy "Admins can update plans"
  on public.subscription_plans for update to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- Promo codes: full CRUD for admins (previously service_role only).
drop policy if exists "Admins can manage promo codes" on public.promo_codes;
create policy "Admins can manage promo codes"
  on public.promo_codes for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Staff can view all redemptions" on public.promo_redemptions;
create policy "Staff can view all redemptions"
  on public.promo_redemptions for select to authenticated
  using (public.is_staff());

-- Support-facing context; deliberately staff-read-only (contains resume text).
drop policy if exists "Admins can view setup profiles" on public.user_setup_profiles;
create policy "Admins can view setup profiles"
  on public.user_setup_profiles for select to authenticated
  using (public.is_admin());

-- ---------------------------------------------------------------------------
-- Indexes for the admin queries below
-- ---------------------------------------------------------------------------

create index if not exists usage_logs_created_at_idx
  on public.usage_logs (created_at desc);
create index if not exists usage_logs_user_created_idx
  on public.usage_logs (user_id, created_at desc);
create index if not exists user_sessions_created_at_idx
  on public.user_sessions (created_at desc);
create index if not exists user_subscriptions_plan_status_idx
  on public.user_subscriptions (plan_id, status);
create index if not exists profiles_created_at_idx
  on public.profiles (created_at desc);

-- ---------------------------------------------------------------------------
-- Analytics RPCs
-- ---------------------------------------------------------------------------

-- Headline KPIs for /admin.
create or replace function public.admin_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_result jsonb;
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'total_users', (select count(*) from auth.users),
    'new_users_7d', (
      select count(*) from auth.users where created_at >= now() - interval '7 days'
    ),
    'new_users_30d', (
      select count(*) from auth.users where created_at >= now() - interval '30 days'
    ),
    'paying_subscribers', (
      select count(*)
      from public.user_subscriptions s
      join public.subscription_plans p on p.id = s.plan_id
      where s.status in ('active', 'trialing') and p.price_usd_cents > 0
    ),
    -- Monthly recurring revenue in cents, from list price on the active plan.
    'mrr_cents', (
      select coalesce(sum(p.price_usd_cents), 0)
      from public.user_subscriptions s
      join public.subscription_plans p on p.id = s.plan_id
      where s.status in ('active', 'trialing')
    ),
    'past_due', (
      select count(*) from public.user_subscriptions where status = 'past_due'
    ),
    'canceling', (
      select count(*)
      from public.user_subscriptions
      where cancel_at_period_end = true and status = 'active'
    ),
    'credits_30d', (
      select coalesce(sum(credit_cost), 0)::numeric
      from public.usage_logs where created_at >= now() - interval '30 days'
    ),
    'requests_30d', (
      select count(*) from public.usage_logs
      where created_at >= now() - interval '30 days'
    ),
    'minutes_30d', (
      select coalesce(sum(duration_seconds), 0)::numeric / 60
      from public.usage_logs where created_at >= now() - interval '30 days'
    ),
    'sessions_30d', (
      select count(*) from public.user_sessions
      where created_at >= now() - interval '30 days'
    ),
    'active_users_30d', (
      select count(distinct user_id) from public.usage_logs
      where created_at >= now() - interval '30 days'
    )
  ) into v_result;

  return v_result;
end;
$$;

-- Subscriber count and revenue per plan, including empty plans.
create or replace function public.admin_plan_breakdown()
returns table (
  plan_id          text,
  plan_name        text,
  price_usd_cents  integer,
  subscribers      bigint,
  mrr_cents        bigint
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
    p.id,
    p.name,
    p.price_usd_cents,
    count(s.id)::bigint,
    (count(s.id) * p.price_usd_cents)::bigint
  from public.subscription_plans p
  left join public.user_subscriptions s
    on s.plan_id = p.id and s.status in ('active', 'trialing')
  group by p.id, p.name, p.price_usd_cents, p.sort_order
  order by p.sort_order;
end;
$$;

-- Daily usage series. `generate_series` keeps zero-days in the result so the
-- chart has no gaps.
create or replace function public.admin_usage_timeseries(p_days integer default 30)
returns table (
  day       date,
  credits   numeric,
  minutes   numeric,
  requests  bigint,
  sessions  bigint,
  signups   bigint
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
      (current_date - (v_days - 1))::date,
      current_date,
      interval '1 day'
    )::date as day
  )
  select
    span.day,
    coalesce(u.credits, 0)::numeric,
    coalesce(u.minutes, 0)::numeric,
    coalesce(u.requests, 0)::bigint,
    coalesce(se.sessions, 0)::bigint,
    coalesce(su.signups, 0)::bigint
  from span
  left join (
    select
      created_at::date as day,
      sum(credit_cost) as credits,
      sum(duration_seconds) / 60 as minutes,
      count(*) as requests
    from public.usage_logs
    where created_at >= current_date - (v_days - 1)
    group by 1
  ) u on u.day = span.day
  left join (
    select created_at::date as day, count(*) as sessions
    from public.user_sessions
    where created_at >= current_date - (v_days - 1)
    group by 1
  ) se on se.day = span.day
  left join (
    select created_at::date as day, count(*) as signups
    from auth.users
    where created_at >= current_date - (v_days - 1)
    group by 1
  ) su on su.day = span.day
  order by span.day;
end;
$$;

-- Paginated, searchable user directory joined with plan and current usage.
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
      -- Qualified: this function's RETURNS TABLE declares an OUT parameter
      -- also named `user_id`, so an unqualified `user_id` here is ambiguous
      -- between that parameter and usage_summaries.user_id.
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

-- Full detail for one account, for the admin user drawer.
create or replace function public.admin_user_detail(p_user uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_result jsonb;
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'user', (
      select jsonb_build_object(
        'id', u.id,
        'email', u.email,
        'created_at', u.created_at,
        'last_sign_in_at', u.last_sign_in_at,
        'email_confirmed_at', u.email_confirmed_at,
        'full_name', pr.full_name,
        'country_code', pr.country_code,
        'currency', pr.currency,
        'stripe_customer_id', pr.stripe_customer_id
      )
      from auth.users u
      left join public.profiles pr on pr.id = u.id
      where u.id = p_user
    ),
    'subscription', (
      select to_jsonb(s) from public.user_subscriptions s where s.user_id = p_user
    ),
    'usage', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.period_start desc), '[]'::jsonb)
      from (
        select * from public.usage_summaries
        where user_id = p_user order by period_start desc limit 6
      ) x
    ),
    'sessions', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]'::jsonb)
      from (
        select id, meeting_type, question_count, duration_minutes, created_at
        from public.user_sessions
        where user_id = p_user order by created_at desc limit 10
      ) x
    ),
    'recent_requests', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]'::jsonb)
      from (
        select request_type, model_used, credit_cost, duration_seconds, created_at
        from public.usage_logs
        where user_id = p_user order by created_at desc limit 15
      ) x
    ),
    'role', (select role from public.user_roles where user_id = p_user)
  ) into v_result;

  return v_result;
end;
$$;

-- Manual plan override (comped accounts, support fixes, refunds).
-- Admin-only: `is_staff` is not enough to move money-adjacent state.
create or replace function public.admin_set_user_plan(
  p_user   uuid,
  p_plan   text,
  p_status text default 'active'
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_catalog
as $$
declare
  v_row public.user_subscriptions;
begin
  if not public.is_admin() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if not exists (select 1 from public.subscription_plans where id = p_plan) then
    raise exception 'unknown plan %', p_plan using errcode = '22023';
  end if;

  if p_status not in ('active', 'past_due', 'canceled', 'trialing', 'incomplete') then
    raise exception 'unknown status %', p_status using errcode = '22023';
  end if;

  insert into public.user_subscriptions (user_id, plan_id, status, updated_at)
  values (p_user, p_plan, p_status, now())
  on conflict (user_id) do update
    set plan_id = excluded.plan_id,
        status = excluded.status,
        updated_at = now()
  returning * into v_row;

  return to_jsonb(v_row);
end;
$$;

-- Grant or revoke staff access. Admin-only, and an admin cannot demote
-- themselves — that would let the last admin lock everyone out.
create or replace function public.admin_set_user_role(
  p_user uuid,
  p_role text -- 'admin' | 'support' | null to revoke
)
returns jsonb
language plpgsql
volatile
security definer
set search_path = public, pg_catalog
as $$
begin
  if not public.is_admin() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  if p_user = auth.uid() then
    raise exception 'cannot change your own role' using errcode = '42501';
  end if;

  if p_role is null then
    delete from public.user_roles where user_id = p_user;
    return jsonb_build_object('user_id', p_user, 'role', null);
  end if;

  if p_role not in ('admin', 'support') then
    raise exception 'unknown role %', p_role using errcode = '22023';
  end if;

  insert into public.user_roles (user_id, role, granted_by)
  values (p_user, p_role, auth.uid())
  on conflict (user_id) do update
    set role = excluded.role, granted_by = excluded.granted_by;

  return jsonb_build_object('user_id', p_user, 'role', p_role);
end;
$$;

-- ---------------------------------------------------------------------------
-- Grants. Callable by `authenticated`; each body re-checks the role.
-- ---------------------------------------------------------------------------

revoke all on function public.admin_overview() from public;
revoke all on function public.admin_plan_breakdown() from public;
revoke all on function public.admin_usage_timeseries(integer) from public;
revoke all on function public.admin_list_users(text, text, integer, integer) from public;
revoke all on function public.admin_user_detail(uuid) from public;
revoke all on function public.admin_set_user_plan(uuid, text, text) from public;
revoke all on function public.admin_set_user_role(uuid, text) from public;

grant execute on function public.admin_overview() to authenticated, service_role;
grant execute on function public.admin_plan_breakdown() to authenticated, service_role;
grant execute on function public.admin_usage_timeseries(integer) to authenticated, service_role;
grant execute on function public.admin_list_users(text, text, integer, integer) to authenticated, service_role;
grant execute on function public.admin_user_detail(uuid) to authenticated, service_role;
grant execute on function public.admin_set_user_plan(uuid, text, text) to authenticated, service_role;
grant execute on function public.admin_set_user_role(uuid, text) to authenticated, service_role;

grant select on public.user_roles to authenticated;
grant all on public.user_roles to service_role;

-- ---------------------------------------------------------------------------
-- Self-service account deletion.
--
-- Every user-owned table has ON DELETE CASCADE from auth.users, so removing the
-- auth row removes profile, subscription, usage, sessions and setup profile in
-- one statement. Exposed as an RPC so the web app never needs a service-role
-- key in its environment.
-- ---------------------------------------------------------------------------

create or replace function public.delete_own_account()
returns void
language plpgsql
volatile
security definer
set search_path = public, pg_catalog, auth
as $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  -- An admin deleting themselves could strand the panel with no operator.
  if public.is_admin(v_user) then
    raise exception 'remove your admin role before deleting this account'
      using errcode = '42501';
  end if;

  delete from auth.users where id = v_user;
end;
$$;

revoke all on function public.delete_own_account() from public;
grant execute on function public.delete_own_account() to authenticated;
