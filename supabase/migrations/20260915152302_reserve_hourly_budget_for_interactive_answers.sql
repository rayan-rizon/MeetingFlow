-- Give the hourly budget the background reserve the burst budget already has.
--
-- `consume_request_budget` shed background work only against the *burst* bucket.
-- The hourly bucket had no such reserve, and its check runs first, so background
-- work — speculative pre-answers, follow-up prefetch, alternatives — spent the
-- hourly allowance at full rate and the user's own answers were denied once it
-- ran dry.
--
-- Measured against the deployed algorithm, one spoken question fans out into
-- four proxy calls, only one of which is the answer the user is waiting for. On
-- the free plan that exhausted the hourly bucket 31 minutes into an ordinary
-- 1.5-questions-per-minute meeting, after which 17% of real answers were
-- refused; an active 3/min meeting lost 45%. Every one of those denials was
-- `hourly` — the burst limiter, which is what users actually saw blamed, never
-- rejected a single interactive request.
--
-- This is deliberately not a limit increase. The reserve only changes *who* gets
-- the remaining hourly capacity when it runs low: background nice-to-haves stand
-- down so the answer on screen still arrives. Credits remain the spend cap, so
-- this cannot raise anyone's bill.

begin;

create or replace function public.consume_request_budget(
    p_user_id uuid,
    p_priority text default 'interactive',
    p_cost double precision default 1.0
)
returns table(
    allowed boolean,
    scope text,
    burst_remaining double precision,
    hourly_remaining double precision,
    retry_after_seconds integer,
    shed_background boolean
)
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_plan text := 'free';
  v_burst_cap double precision;
  v_burst_refill double precision;
  v_hourly_cap double precision;
  v_row public.request_budgets%rowtype;
  v_now timestamptz := now();
  v_burst double precision;
  v_hourly double precision;
  v_background_floor double precision;
  v_hourly_background_floor double precision;
  v_is_background boolean := (p_priority = 'background');
  v_cost double precision := greatest(0.1, coalesce(p_cost, 1.0));
begin
  select us.plan_id into v_plan
  from public.user_subscriptions us
  where us.user_id = p_user_id and us.status in ('active', 'trialing')
  order by us.created_at desc
  limit 1;
  v_plan := coalesce(v_plan, 'free');

  select
    coalesce(sp.burst_capacity, greatest(sp.max_rpm, 8)),
    coalesce(sp.burst_refill_per_min, greatest(sp.max_rpm, 8)) / 60.0,
    coalesce(sp.hourly_capacity, greatest(sp.max_rpm, 8) * 10)
  into v_burst_cap, v_burst_refill, v_hourly_cap
  from public.subscription_plans sp
  where sp.id = v_plan;

  v_burst_cap    := coalesce(v_burst_cap, 12);
  v_burst_refill := coalesce(v_burst_refill, 10.0 / 60.0);
  v_hourly_cap   := coalesce(v_hourly_cap, 120);
  v_background_floor := v_burst_cap * 0.4;
  -- A quarter of the hourly allowance is held for work the user is watching.
  -- Smaller than the burst reserve (40%) on purpose: the hourly bucket refills
  -- slowly, so holding too much of it back would starve background work for the
  -- whole meeting rather than only under pressure.
  v_hourly_background_floor := v_hourly_cap * 0.25;

  insert into public.request_budgets (user_id, burst_tokens, hourly_tokens)
  values (p_user_id, v_burst_cap, v_hourly_cap)
  on conflict (user_id) do nothing;

  select * into v_row from public.request_budgets
  where user_id = p_user_id for update;

  v_burst := least(
    v_burst_cap,
    coalesce(v_row.burst_tokens, v_burst_cap)
      + extract(epoch from (v_now - coalesce(v_row.burst_updated_at, v_now))) * v_burst_refill
  );
  v_hourly := least(
    v_hourly_cap,
    coalesce(v_row.hourly_tokens, v_hourly_cap)
      + extract(epoch from (v_now - coalesce(v_row.hourly_updated_at, v_now))) * (v_hourly_cap / 3600.0)
  );

  -- Hard stop: nothing runs, interactive included.
  if v_hourly < v_cost then
    update public.request_budgets set
      burst_tokens = v_burst, burst_updated_at = v_now,
      hourly_tokens = v_hourly, hourly_updated_at = v_now,
      hourly_rejections = hourly_rejections + 1, last_rejected_at = v_now
    where user_id = p_user_id;
    return query select false, 'hourly', v_burst, v_hourly,
      ceil((v_cost - v_hourly) / (v_hourly_cap / 3600.0))::integer, true;
    return;
  end if;

  -- NEW: shed background against the hourly reserve. Without this the three
  -- background calls per question drained the hourly bucket and the fourth —
  -- the actual answer — was refused.
  if v_is_background and (v_hourly - v_cost) < v_hourly_background_floor then
    update public.request_budgets set
      burst_tokens = v_burst, burst_updated_at = v_now,
      hourly_tokens = v_hourly, hourly_updated_at = v_now
    where user_id = p_user_id;
    return query select false, 'background_shed', v_burst, v_hourly,
      ceil((v_hourly_background_floor + v_cost - v_hourly) / (v_hourly_cap / 3600.0))::integer, true;
    return;
  end if;

  if v_is_background and (v_burst - v_cost) < v_background_floor then
    update public.request_budgets set
      burst_tokens = v_burst, burst_updated_at = v_now,
      hourly_tokens = v_hourly, hourly_updated_at = v_now
    where user_id = p_user_id;
    return query select false, 'background_shed', v_burst, v_hourly,
      ceil((v_background_floor + v_cost - v_burst) / v_burst_refill)::integer, true;
    return;
  end if;

  if v_burst < v_cost then
    update public.request_budgets set
      burst_tokens = v_burst, burst_updated_at = v_now,
      hourly_tokens = v_hourly, hourly_updated_at = v_now,
      burst_rejections = burst_rejections + 1, last_rejected_at = v_now
    where user_id = p_user_id;
    return query select false, 'burst', v_burst, v_hourly,
      greatest(1, ceil((v_cost - v_burst) / v_burst_refill)::integer), true;
    return;
  end if;

  update public.request_budgets set
    burst_tokens = v_burst - v_cost, burst_updated_at = v_now,
    hourly_tokens = v_hourly - v_cost, hourly_updated_at = v_now
  where user_id = p_user_id;

  -- `shed_background` tells the client to stand down speculation before it is
  -- rejected. It now reflects pressure on either bucket, not just burst.
  return query select true, 'ok', v_burst - v_cost, v_hourly - v_cost, 0,
    ((v_burst - v_cost) < v_background_floor)
      or ((v_hourly - v_cost) < v_hourly_background_floor);
end;
$function$;

revoke execute on function public.consume_request_budget(uuid, text, double precision) from anon, authenticated;

commit;
