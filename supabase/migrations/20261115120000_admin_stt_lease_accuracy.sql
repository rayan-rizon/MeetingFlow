-- Telemetry accuracy fixes.
--
-- 1. Leases that timed out ('expired') were counted as settled, which hid them.
--    They are the ones billed the full reservation because the app never sent a
--    final usage figure. Settled now means finalized only; stranded means
--    expired or still open past its deadline.
-- 2. admin_request_mix read the customer-only view while the model cost table
--    read usage_logs directly, so with only staff accounts the lane card was
--    empty and its total never matched the cost table. Both now read
--    usage_logs. Lanes are re-cut so live transcription is not mixed with
--    answer streaming: streaming = live speech-to-text, transcription = batch,
--    generation = answers.
-- 3. admin_stt_lease_summary: one-row roll-up with real peak concurrency.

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

create or replace function public.admin_request_mix(p_days integer default 30)
returns table(request_type text, lane text, requests bigint, users bigint, credits numeric,
              cost_usd numeric, audio_minutes numeric, avg_latency_ms integer, tokens bigint)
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
  select
    l.request_type,
    case
      when l.request_type in ('deepgram_flux', 'deepgram_nova', 'soniox_stream', 'assemblyai_stream') then 'streaming'
      when l.request_type in ('openrouter_stt', 'openai_stt') then 'transcription'
      else 'generation'
    end,
    count(*)::bigint,
    count(distinct l.user_id)::bigint,
    round(coalesce(sum(l.credit_cost), 0)::numeric, 1),
    round(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
    )), 5),
    case when l.request_type in ('deepgram_flux', 'deepgram_nova', 'soniox_stream', 'assemblyai_stream',
                                 'openrouter_stt', 'openai_stt')
      then round((coalesce(sum(l.duration_seconds), 0) / 60)::numeric, 1) end,
    case when l.request_type not in ('deepgram_flux', 'deepgram_nova', 'soniox_stream', 'assemblyai_stream',
                                     'openrouter_stt', 'openai_stt')
      then round(avg(l.duration_seconds) * 1000)::integer end,
    (coalesce(sum(l.tokens_in), 0) + coalesce(sum(l.tokens_out), 0))::bigint
  from public.usage_logs l
  where l.created_at >= now() - make_interval(days => v_days)
  group by 1, 2
  order by 6 desc nulls last;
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
    union all
    select f.created_at, f.status, f.expires_at, f.reserved_credits, f.billed_credits, f.billed_seconds
    from public.flux_usage_leases f
    where f.created_at >= now() - make_interval(days => v_days)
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
