-- AssemblyAI streaming STT as a metered live engine (2026-11-01).
--
-- Universal-3.6 Pro Realtime ($0.45 per session hour) and Universal-Streaming
-- English ($0.15) ride the same lease as Deepgram and Soniox, at the usual
-- 1.20 buffer over $0.001 per credit: 9.0 and 3.0 credits per lane-minute.
-- Streaming is billed on session wall time, which is what the lease already
-- settles on (finalize never bills below wall time).

alter table public.deepgram_stream_usage_leases
  drop constraint deepgram_stream_usage_leases_model_check;
alter table public.deepgram_stream_usage_leases
  add constraint deepgram_stream_usage_leases_model_check
  check (model = any (array['nova-3', 'nova-3-multi', 'flux-general-en', 'flux-general-multi', 'soniox/stt-rt-v5',
    'assemblyai/universal-3-6-pro', 'assemblyai/universal-streaming-english']));

alter table public.usage_logs drop constraint usage_logs_request_type_check;
alter table public.usage_logs add constraint usage_logs_request_type_check
  check (request_type = any (array['gemini_stream', 'gemini_generate', 'gemini_vision', 'openai_vision',
    'openrouter_stream', 'openrouter_generate', 'openrouter_vision', 'openrouter_decision',
    'openrouter_stt', 'deepgram_flux', 'deepgram_nova', 'soniox_stream', 'assemblyai_stream']));

create or replace function public.stream_lease_request_type(p_model text)
returns text language sql immutable set search_path to '' as $$
  select case
    when p_model like 'nova-3%' then 'deepgram_nova'
    when p_model like 'soniox/%' then 'soniox_stream'
    when p_model like 'assemblyai/%' then 'assemblyai_stream'
    else 'deepgram_flux'
  end;
$$;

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
    when p_model = 'assemblyai/universal-3-6-pro' then 'assemblyai/universal-3-6-pro'
    when p_model = 'assemblyai/universal-streaming-english' then 'assemblyai/universal-streaming-english'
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
  -- Soniox is $0.12 per audio HOUR. AssemblyAI streaming bills the session's
  -- wall time: Universal-3.6 Pro Realtime $0.45/hr ($0.0075/min), Universal-
  -- Streaming English $0.15/hr ($0.0025/min).
  v_credits_per_stream_minute := case
    when v_model = 'nova-3' then 9.24
    when v_model = 'nova-3-multi' then 11.04
    when v_model = 'flux-general-multi' then 9.36
    when v_model = 'soniox/stt-rt-v5' then 2.4
    when v_model = 'assemblyai/universal-3-6-pro' then 9.0
    when v_model = 'assemblyai/universal-streaming-english' then 3.0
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
    -- AssemblyAI streaming is billed per session hour (assemblyai.com/pricing,
    -- checked 2026-11-01), so the division stays visible.
    when p_request_type = 'assemblyai_stream' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'assemblyai/universal-streaming-english' then 0.15 / 60 else 0.45 / 60 end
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

create or replace function public.admin_ai_usage_breakdown(p_days integer default 30)
returns table(provider text, model text, requests bigint, tokens_in bigint, tokens_out bigint, audio_minutes numeric, credits numeric, estimated_cost_usd numeric)
language plpgsql stable security definer set search_path to 'public', 'pg_catalog' as $function$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  return query select
    case when l.request_type in ('deepgram_flux', 'deepgram_nova') then 'Deepgram'
         when l.request_type = 'soniox_stream' then 'Soniox'
         when l.request_type = 'assemblyai_stream' then 'AssemblyAI'
         when l.ai_model like 'gemini-%' then 'Google'
         else 'OpenRouter' end,
    coalesce(l.ai_model, 'unknown'), count(*), coalesce(sum(l.tokens_in),0), coalesce(sum(l.tokens_out),0),
    round((sum(case when l.request_type in ('deepgram_flux','deepgram_nova','soniox_stream','assemblyai_stream','openrouter_stt') then l.duration_seconds else 0 end)/60)::numeric,2),
    round(coalesce(sum(l.credit_cost),0)::numeric,2),
    round(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
    ))::numeric, 6)
  from public.usage_logs l where l.created_at >= now() - make_interval(days => least(greatest(p_days,1),365))
  group by 1,2 order by 8 desc;
end;
$function$;
