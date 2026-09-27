-- Soniox stt-rt-v5 as a third live-transcription engine behind flux-relay.
--
-- List price $0.12 per audio HOUR (streaming), billed like every other lane at
-- cost * 1.20 / 0.001 credits: 0.12 / 60 * 1.20 / 0.001 = 2.4 credits per
-- lane-minute, against 7.8 for Flux English and 5.76 for Nova-3.
--
-- Soniox leases reuse deepgram_stream_usage_leases: the lease mechanics
-- (reserve 120s, finalize pro-rata, one active lease per lane) are provider
-- neutral, and a second table would split the per-lane duplicate guard.
-- Usage is logged as its own request type so cost reporting never prices a
-- Soniox minute at a Deepgram rate.

alter table public.deepgram_stream_usage_leases
  drop constraint deepgram_stream_usage_leases_model_check;
alter table public.deepgram_stream_usage_leases
  add constraint deepgram_stream_usage_leases_model_check
  check (model = any (array['nova-3', 'flux-general-en', 'flux-general-multi', 'soniox/stt-rt-v5']));

alter table public.usage_logs drop constraint usage_logs_request_type_check;
alter table public.usage_logs add constraint usage_logs_request_type_check
  check (request_type = any (array[
    'gemini_stream', 'gemini_generate', 'gemini_vision', 'openai_vision',
    'openrouter_stream', 'openrouter_generate', 'openrouter_vision', 'openrouter_decision',
    'openai_stt', 'openrouter_stt', 'deepgram_flux', 'deepgram_nova', 'soniox_stream'
  ]));

-- One mapping from lease model to usage request type, shared by start's
-- expired-lease branch and finalize.
create or replace function public.stream_lease_request_type(p_model text)
returns text
language sql
immutable
set search_path to ''
as $$
  select case
    when p_model = 'nova-3' then 'deepgram_nova'
    when p_model like 'soniox/%' then 'soniox_stream'
    else 'deepgram_flux'
  end;
$$;

create or replace function public.finalize_deepgram_stream_usage_lease(p_user_id uuid, p_lease_id uuid)
 returns void
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
    v_lease public.deepgram_stream_usage_leases%rowtype;
    v_elapsed integer;
    v_actual double precision;
    v_refund double precision;
begin
    select * into v_lease
    from public.deepgram_stream_usage_leases
    where id = p_lease_id and user_id = p_user_id
    for update;
    if not found or v_lease.status <> 'active' then return; end if;

    v_elapsed := greatest(1, least(
        v_lease.reserved_seconds,
        ceil(extract(epoch from (now() - v_lease.started_at)))::integer
    ));
    v_actual := round((v_lease.reserved_credits * v_elapsed / v_lease.reserved_seconds)::numeric, 1)::double precision;
    v_actual := greatest(0.1, least(v_lease.reserved_credits, v_actual));
    v_refund := greatest(0, v_lease.reserved_credits - v_actual);

    update public.deepgram_stream_usage_leases
    set status = case when now() >= expires_at then 'expired' else 'finalized' end,
        billed_seconds = v_elapsed, billed_credits = v_actual, finalized_at = now()
    where id = v_lease.id;

    perform public.refund_usage_credits_v2(p_user_id, v_refund);
    perform public.record_reserved_usage_v2(
        p_user_id,
        public.stream_lease_request_type(v_lease.model),
        v_lease.model, 0, 0, v_elapsed, v_actual, v_lease.id
    );
end;
$function$;

create or replace function public.start_deepgram_stream_usage_lease(p_user_id uuid, p_model text, p_lane_count integer, p_lane text)
 returns table(allowed boolean, lease_id uuid, reserved_credits double precision, expires_at timestamp with time zone, credits_used double precision, credit_limit integer)
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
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
    when p_model = 'flux-general-multi' then 'flux-general-multi'
    when p_model = 'soniox/stt-rt-v5' then 'soniox/stt-rt-v5'
    else 'flux-general-en'
  end;
  v_lane_count := greatest(1, least(coalesce(p_lane_count, 1), 2));
  v_lane := case when p_lane = 'system-audio' then 'system-audio' else 'microphone' end;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_lane, 0));

  -- Decided before the existing lease is finalized below, which would hide it.
  -- A lease that lapsed moments ago is still the same meeting reconnecting.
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

  v_credits_per_stream_minute := case
    when v_model = 'nova-3' then 5.76
    when v_model = 'flux-general-multi' then 9.36
    when v_model = 'soniox/stt-rt-v5' then 2.4
    else 7.8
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
 returns numeric
 language sql
 immutable
 set search_path to ''
as $function$
  select case
    when p_request_type = 'deepgram_flux' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'flux-general-multi' then 0.0078 else 0.0065 end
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
    when p_model = 'openai/gpt-6-luna' then
      (coalesce(p_tokens_in, 0) * 0.10 + coalesce(p_tokens_out, 0) * 0.50) / 1000000 * 1.055
    when p_model = 'deepseek/deepseek-v4-flash-0731' then
      coalesce(p_tokens_in, 0) * 0.08 / 1000000
        + coalesce(p_tokens_out, 0) * 0.252 / 1000000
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
    round(sum(case
      when l.request_type = 'deepgram_nova' then l.duration_seconds/60 * 0.0048
      when l.request_type = 'deepgram_flux' then l.duration_seconds/60 * case when l.ai_model='flux-general-multi' then 0.0078 else 0.0065 end
      when l.request_type = 'soniox_stream' then l.duration_seconds/60 * (0.12/60)
      when l.request_type = 'openrouter_stt' then l.duration_seconds/60 * case when l.ai_model = 'microsoft/mai-transcribe-2' then 0.10/60 else 0.0043 end * 1.055
      when l.ai_model = 'typesafe/jev-1.13' then l.tokens_in*0.042/1000000 * 1.055
      when l.ai_model = 'openai/gpt-6-luna' then (l.tokens_in*0.10 + l.tokens_out*0.50)/1000000 * 1.055
      when l.ai_model = 'deepseek/deepseek-v4-flash-0731' then (l.tokens_in*0.065 + l.tokens_out*0.18)/1000000 * 1.055
      when l.ai_model = 'gemini-2.5-flash-lite' then (l.tokens_in*0.10 + l.tokens_out*0.40)/1000000
      when l.ai_model = 'gemini-2.5-flash' then (l.tokens_in*0.30 + l.tokens_out*2.50)/1000000
      when l.ai_model = 'gemini-2.5-pro' then (l.tokens_in*1.25 + l.tokens_out*10.0)/1000000
      when lower(coalesce(l.ai_model, '')) like '%luna%' then (l.tokens_in*0.20 + l.tokens_out*1.20)/1000000
      else coalesce(l.credit_cost,0)*0.000833 end)::numeric,6)
  from public.usage_logs l where l.created_at >= now() - make_interval(days => least(greatest(p_days,1),365))
  group by 1,2 order by 8 desc;
end;
$function$;

revoke all on function public.stream_lease_request_type(text) from public, anon, authenticated;
