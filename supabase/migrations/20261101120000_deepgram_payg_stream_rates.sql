-- Deepgram streaming rates moved to the current Pay-as-you-go list price
-- (deepgram.com/pricing, checked 2026-11-01): Nova-3 $0.0077, Nova-3 multi
-- $0.0092, Flux English $0.0077, Flux multi $0.0078 per minute. The lease was
-- reserving at older, lower rates (Nova-3 $0.0048 / $0.0058, Flux $0.0065).
-- Credits per lane-minute = USD x 1.20 buffer / $0.001.

create or replace function public.start_deepgram_stream_usage_lease(p_user_id uuid, p_model text, p_lane_count integer, p_lane text)
returns table(allowed boolean, lease_id uuid, reserved_credits double precision, expires_at timestamp with time zone, credits_used double precision, credit_limit integer)
language plpgsql security definer set search_path to 'public', 'pg_temp' as $function$
declare
  v_existing public.deepgram_stream_usage_leases%rowtype;
  v_model text;
  v_lane_count integer;
  v_lane text;
  v_reserved_seconds constant integer := 120;
  v_credits_per_stream_minute double precision;
  v_reserved_credits double precision;
  v_reservation record;
  v_lease_id uuid;
  v_expires_at timestamptz := now() + interval '130 seconds';
  v_meeting_in_progress boolean;
begin
  if p_user_id is null then raise exception 'user is required'; end if;

  v_model := case
    when p_model = 'nova-3' then 'nova-3'
    when p_model = 'nova-3-multi' then 'nova-3-multi'
    when p_model = 'flux-general-multi' then 'flux-general-multi'
    when p_model = 'soniox/stt-rt-v5' then 'soniox/stt-rt-v5'
    else 'flux-general-en'
  end;
  v_lane_count := greatest(1, least(coalesce(p_lane_count, 1), 2));
  v_lane := case when p_lane = 'system-audio' then 'system-audio' else 'microphone' end;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_lane, 0));

  v_meeting_in_progress := exists (
    select 1 from public.deepgram_stream_usage_leases l
    where l.user_id = p_user_id and l.status = 'active'
      and l.expires_at > now() - interval '30 seconds'
  );

  select * into v_existing
  from public.deepgram_stream_usage_leases l
  where l.user_id = p_user_id and l.lane = v_lane and l.status = 'active'
  for update;

  if found and v_existing.expires_at > now()
     and v_existing.started_at > now() - interval '85 seconds' then
    raise exception using errcode = 'P0001', message = 'A Deepgram stream is already active for this account';
  elsif found and v_existing.expires_at > now() then
    perform public.finalize_deepgram_stream_usage_lease(p_user_id, v_existing.id);
  elsif found then
    update public.deepgram_stream_usage_leases
    set status = 'expired', billed_seconds = v_existing.reserved_seconds,
        billed_credits = v_existing.reserved_credits, finalized_at = now()
    where id = v_existing.id;
    perform public.record_reserved_usage_v2(
      p_user_id,
      public.stream_lease_request_type(v_existing.model),
      v_existing.model, 0, 0, v_existing.reserved_seconds, v_existing.reserved_credits, v_existing.id
    );
  end if;

  -- Provider USD per minute x 1.20 buffer / $0.001 per credit. Deepgram:
  -- Nova-3 $0.0077, Nova-3 multi $0.0092, Flux $0.0077, Flux multi $0.0078.
  -- Soniox is $0.12 per audio HOUR.
  v_credits_per_stream_minute := case
    when v_model = 'nova-3' then 9.24
    when v_model = 'nova-3-multi' then 11.04
    when v_model = 'flux-general-multi' then 9.36
    when v_model = 'soniox/stt-rt-v5' then 2.4
    else 9.24
  end;
  v_reserved_credits := round((v_credits_per_stream_minute * v_lane_count * v_reserved_seconds / 60.0)::numeric, 1)::double precision;

  select * into v_reservation
  from public.reserve_usage_credits_v3(p_user_id, v_reserved_credits, v_meeting_in_progress);

  if not coalesce(v_reservation.allowed, false) then
    return query select false, null::uuid, v_reserved_credits, null::timestamptz,
      coalesce(v_reservation.credits_used, 0)::double precision,
      coalesce(v_reservation.credit_limit, 0)::integer;
    return;
  end if;

  insert into public.deepgram_stream_usage_leases (user_id, lane, model, lane_count, reserved_seconds, reserved_credits, expires_at)
  values (p_user_id, v_lane, v_model, v_lane_count, v_reserved_seconds, v_reserved_credits, v_expires_at)
  returning id into v_lease_id;

  return query select true, v_lease_id, v_reserved_credits, v_expires_at,
    v_reservation.credits_used::double precision, v_reservation.credit_limit::integer;
end;
$function$;

create or replace function public.usage_log_cost_usd(p_request_type text, p_model text, p_tokens_in integer, p_tokens_out integer, p_duration_seconds double precision, p_credit_cost double precision)
returns numeric language sql immutable set search_path to '' as $$
  select case
    when p_request_type = 'deepgram_flux' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'flux-general-multi' then 0.0078 else 0.0077 end
    when p_request_type = 'deepgram_nova' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'nova-3-multi' then 0.0092 else 0.0077 end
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
    when p_model like 'typesafe/jev-%' then
      coalesce(p_tokens_in, 0) * 0.042 / 1000000 * 1.055
    -- Answers settle on OpenRouter's billed usage.cost (cache discounts
    -- included) times the 1.20 buffer, so the settled credits are the truth.
    when p_request_type in ('openrouter_stream', 'openrouter_generate', 'openrouter_vision') then
      coalesce(p_credit_cost, 0) * 0.001 / 1.20
    else coalesce(p_credit_cost, 0) * 0.001
  end::numeric;
$$;
