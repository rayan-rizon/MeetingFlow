-- Soniox stt-rt-v5 is retired; keep it out of the live transcription lease views.

create or replace function public.admin_flux_lane_health(p_days integer default 30)
returns table(lane text, model text, leases bigint, finalized bigint, stranded bigint,
              reserved_credits numeric, billed_credits numeric, drift_pct numeric,
              billed_minutes numeric)
language plpgsql stable security definer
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
      and l.model is distinct from 'soniox/stt-rt-v5'
    union all
    select f.lane, f.model, f.status, f.expires_at, f.reserved_credits,
           f.billed_credits, f.billed_seconds
    from public.flux_usage_leases f
    where f.created_at >= now() - make_interval(days => v_days)
      and f.model is distinct from 'soniox/stt-rt-v5'
  )
  select
    coalesce(x.lane, 'unknown'),
    coalesce(x.model, 'unknown'),
    count(*)::bigint,
    count(*) filter (where x.status = 'finalized')::bigint,
    count(*) filter (
      where x.status = 'expired' or (x.status = 'active' and x.expires_at < now())
    )::bigint,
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

create or replace function public.admin_stt_lease_summary(p_days integer default 30)
returns table(leases bigint, settled bigint, timed_out bigint, timed_out_credits numeric,
              stuck_open bigint, reserved_credits numeric, billed_credits numeric,
              drift_pct numeric, peak_open integer, peak_at timestamptz)
language plpgsql stable security definer
set search_path to 'public', 'pg_catalog'
as $function$
declare
  v_days integer := least(greatest(coalesce(p_days, 30), 1), 365);
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with l as (
    select s.started_at, s.status, s.expires_at, s.reserved_credits as rc, s.billed_credits as bc, s.billed_seconds as bs
    from public.deepgram_stream_usage_leases s
    where s.started_at >= now() - make_interval(days => v_days)
      and s.model is distinct from 'soniox/stt-rt-v5'
    union all
    select f.created_at, f.status, f.expires_at, f.reserved_credits, f.billed_credits, f.billed_seconds
    from public.flux_usage_leases f
    where f.created_at >= now() - make_interval(days => v_days)
      and f.model is distinct from 'soniox/stt-rt-v5'
  ),
  totals as (
    select
      count(*)::bigint n,
      count(*) filter (where status = 'finalized')::bigint settled,
      count(*) filter (where status = 'expired')::bigint timed_out,
      coalesce(sum(bc) filter (where status = 'expired'), 0) timed_out_credits,
      count(*) filter (where status = 'active' and expires_at < now())::bigint stuck_open,
      coalesce(sum(rc), 0) reserved,
      coalesce(sum(bc), 0) billed
    from l
  ),
  ev as (
    select started_at t, 1 d from l
    union all
    select started_at + make_interval(secs => coalesce(bs, 0)), -1 from l
  ),
  running as (
    select t, sum(d) over (order by t, d rows unbounded preceding)::integer c from ev
  ),
  peak as (
    select r.c, r.t from running r order by r.c desc, r.t limit 1
  )
  select
    totals.n, totals.settled, totals.timed_out,
    round(totals.timed_out_credits::numeric, 2), totals.stuck_open,
    round(totals.reserved::numeric, 2), round(totals.billed::numeric, 2),
    case when totals.reserved > 0
      then round(100 * (totals.reserved - totals.billed)::numeric / totals.reserved::numeric, 1) end,
    coalesce((select c from peak), 0), (select t from peak)
  from totals;
end;
$function$;

revoke all on function public.admin_stt_lease_summary(integer) from public, anon;
grant execute on function public.admin_stt_lease_summary(integer) to authenticated, service_role;
