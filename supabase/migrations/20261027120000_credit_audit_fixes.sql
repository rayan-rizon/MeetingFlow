-- Credit audit fixes (2026-10-27).
--
-- 1. Nova-3 `multi` is billed by Deepgram at the Multilingual rate. The relay
--    sends `language=multi` for English and most meeting languages, but every
--    Nova-3 lease was priced as monolingual ($0.0048/min), which ate the whole
--    20% buffer. Multilingual Nova-3 now has its own lease model.
-- 2. Free has no overdraft. A running meeting on Free stops at the allowance
--    instead of drawing up to 40 credits (a third of the plan) that are never
--    repaid, since Free cannot buy packs.
-- 3. Premium allowance 5500 -> 5000 credits. The only Premium row today is a
--    staff grant; no paying subscriber's allowance changes mid-period.
-- 4. `openai_stt` (gpt-4o-mini-transcribe) is retired: no client sends it and
--    no usage row has ever used it. Batch STT is MAI-Transcribe 2 only.
-- 5. The cost view drops the retired Gemini and direct-Luna token rates. Luna
--    always settles through OpenRouter's billed cost, and the one historical
--    Gemini row is priced from its credits like any other unlisted model.

-- 1. Multilingual Nova-3 lease model ---------------------------------------

alter table public.deepgram_stream_usage_leases
  drop constraint deepgram_stream_usage_leases_model_check;
alter table public.deepgram_stream_usage_leases
  add constraint deepgram_stream_usage_leases_model_check
  check (model = any (array['nova-3', 'nova-3-multi', 'flux-general-en', 'flux-general-multi', 'soniox/stt-rt-v5']));

create or replace function public.stream_lease_request_type(p_model text)
returns text language sql immutable set search_path to '' as $$
  select case
    when p_model like 'nova-3%' then 'deepgram_nova'
    when p_model like 'soniox/%' then 'soniox_stream'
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
  -- Nova-3 $0.0048, Nova-3 multi $0.0058, Flux $0.0065, Flux multi $0.0078.
  -- Soniox is $0.12 per audio HOUR.
  v_credits_per_stream_minute := case
    when v_model = 'nova-3' then 5.76
    when v_model = 'nova-3-multi' then 6.96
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

-- 1 + 4 + 5. Provider cost view ----------------------------------------------

create or replace function public.usage_log_cost_usd(p_request_type text, p_model text, p_tokens_in integer, p_tokens_out integer, p_duration_seconds double precision, p_credit_cost double precision)
returns numeric language sql immutable set search_path to '' as $$
  select case
    when p_request_type = 'deepgram_flux' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'flux-general-multi' then 0.0078 else 0.0065 end
    when p_request_type = 'deepgram_nova' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'nova-3-multi' then 0.0058 else 0.0048 end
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
    when p_model = 'typesafe/jev-1.13' then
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
         when l.ai_model like 'gemini-%' then 'Google'
         else 'OpenRouter' end,
    coalesce(l.ai_model, 'unknown'), count(*), coalesce(sum(l.tokens_in),0), coalesce(sum(l.tokens_out),0),
    round((sum(case when l.request_type in ('deepgram_flux','deepgram_nova','soniox_stream','openrouter_stt') then l.duration_seconds else 0 end)/60)::numeric,2),
    round(coalesce(sum(l.credit_cost),0)::numeric,2),
    round(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out, l.duration_seconds, l.credit_cost
    ))::numeric, 6)
  from public.usage_logs l where l.created_at >= now() - make_interval(days => least(greatest(p_days,1),365))
  group by 1,2 order by 8 desc;
end;
$function$;

-- 4. Retire openai_stt ---------------------------------------------------------

alter table public.usage_logs drop constraint usage_logs_request_type_check;
alter table public.usage_logs add constraint usage_logs_request_type_check
  check (request_type = any (array['gemini_stream', 'gemini_generate', 'gemini_vision', 'openai_vision',
    'openrouter_stream', 'openrouter_generate', 'openrouter_vision', 'openrouter_decision',
    'openrouter_stt', 'deepgram_flux', 'deepgram_nova', 'soniox_stream']));

create or replace function public.admit_ai_request(p_user_id uuid, p_request_type text, p_priority text, p_profile_id uuid, p_device_id text, p_capability text)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $function$
declare p record; b record; v_free text; v_plan jsonb; v_budget jsonb;
begin
  if p_request_type not in ('openrouter_stt','openrouter_generate','openrouter_stream','openrouter_vision','openrouter_decision','openrouter_warmup')
    or p_request_type is null then raise exception 'unsupported request type'; end if;
  select * into p from public.check_usage_limit_v2(p_user_id);
  if not found then raise exception 'plan unavailable'; end if;
  v_plan:=to_jsonb(p);
  if not p.allowed then return jsonb_build_object('allowed',false,'reason','credits','plan',v_plan); end if;
  if not p.is_verified then return jsonb_build_object('allowed',false,'reason','verification','plan',v_plan); end if;
  if p.plan_id='free' then
    v_free:=public.admit_free_usage(p_user_id,left(coalesce(p_device_id,''),200));
    if v_free is not null then return jsonb_build_object('allowed',false,'reason','free','free_reason',v_free,'plan',v_plan); end if;
  end if;
  if p_request_type='openrouter_vision' and coalesce(p.vision_tier,'none')='none' then
    return jsonb_build_object('allowed',false,'reason','vision','plan',v_plan);
  end if;
  if p_capability='meeting_insights' and p.plan_id not in ('pro','unlimited') then
    return jsonb_build_object('allowed',false,'reason','insights','plan',v_plan);
  end if;
  if p_request_type<>'openrouter_stt' then
    -- Match the existing profile trigger's lock before taking the budget row
    -- lock, avoiding an inverted order with concurrent profile claims.
    perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,0));
    select * into b from public.consume_request_budget(p_user_id,p_priority,1.0);
    if not b.allowed then return jsonb_build_object('allowed',false,'reason','budget','plan',v_plan,'budget',to_jsonb(b)); end if;
    v_budget:=to_jsonb(b);
    insert into public.saved_profile_slots(user_id,profile_id)
      values(p_user_id,coalesce(p_profile_id,'00000000-0000-0000-0000-000000000000'::uuid)) on conflict do nothing;
  end if;
  return jsonb_build_object('allowed',true,'plan',v_plan,'budget',v_budget);
end $function$;

-- 2. No overdraft on Free ------------------------------------------------------

create or replace function public.billing_entitlement(p_user_id uuid)
returns table(plan_id text, subscription_status text, in_payment_grace boolean, grace_ends_at timestamp with time zone, period_start timestamp with time zone, period_end timestamp with time zone, credit_limit integer, overdraft_limit double precision)
language plpgsql stable security definer set search_path to 'public', 'pg_temp' as $function$
declare
  c_payment_grace constant interval := interval '7 days';
  c_renewal_silence constant interval := interval '3 days';
  v_currency text;
  v_sub record;
  v_has_sub boolean := false;
  v_entitled boolean := false;
  v_grace boolean := false;
  v_grace_ends timestamptz;
  v_plan text := 'free';
  v_anchor timestamptz;
  v_months integer;
  v_start timestamptz;
  v_end timestamptz;
  v_limit integer;
  v_prev_limit integer;
  v_remaining_share double precision;
  v_grace_share double precision;
begin
  select coalesce(upper(p.currency), 'USD') into v_currency
  from public.profiles p where p.id = p_user_id;
  v_currency := coalesce(v_currency, 'USD');

  select us.plan_id, us.status, us.current_period_start, us.current_period_end, us.updated_at,
         us.previous_plan_id, us.plan_changed_at
    into v_sub
  from public.user_subscriptions us
  where us.user_id = p_user_id
  order by us.created_at desc
  limit 1;
  v_has_sub := found;

  if v_has_sub then
    if v_sub.status in ('active', 'trialing') then
      v_entitled := v_sub.current_period_end is null
        or now() < v_sub.current_period_end + c_renewal_silence;
    elsif v_sub.status = 'past_due' then
      v_grace_ends := coalesce(v_sub.current_period_start, v_sub.updated_at) + c_payment_grace;
      v_grace := now() < v_grace_ends;
      v_entitled := v_grace;
    end if;
  end if;
  if v_entitled then v_plan := coalesce(v_sub.plan_id, 'free'); end if;

  v_anchor := case when v_entitled and v_plan <> 'free' then v_sub.current_period_start end;
  if v_anchor is not null and v_anchor <= now() then
    v_months := (extract(year from age(now(), v_anchor)) * 12
      + extract(month from age(now(), v_anchor)))::integer;
    while v_anchor + make_interval(months => v_months + 1) <= now() loop
      v_months := v_months + 1;
    end loop;
    while v_months > 0 and v_anchor + make_interval(months => v_months) > now() loop
      v_months := v_months - 1;
    end loop;
    v_start := v_anchor + make_interval(months => v_months);
    v_end := v_anchor + make_interval(months => v_months + 1);
    if v_sub.current_period_end is not null
       and v_sub.current_period_end > now()
       and v_sub.current_period_end < v_end then
      v_end := v_sub.current_period_end;
    end if;
  else
    v_start := date_trunc('month', now());
    v_end := v_start + interval '1 month';
  end if;

  select case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
    into v_limit
  from public.subscription_plans sp where sp.id = v_plan;
  v_limit := coalesce(v_limit, 200);

  -- Mid-window upgrade between two metered plans: only the remaining share of
  -- the window earns the new plan's extra allowance.
  if v_entitled and v_limit >= 0
     and v_sub.previous_plan_id is not null
     and v_sub.plan_changed_at > v_start and v_sub.plan_changed_at < v_end then
    select case when v_currency = 'BDT' then coalesce(sp.credit_limit_bdt, sp.credit_limit) else sp.credit_limit end
      into v_prev_limit
    from public.subscription_plans sp where sp.id = v_sub.previous_plan_id;
    if v_prev_limit is not null and v_prev_limit >= 0 and v_prev_limit < v_limit then
      v_remaining_share := extract(epoch from (v_end - v_sub.plan_changed_at))
        / nullif(extract(epoch from (v_end - v_start)), 0);
      v_limit := (v_prev_limit + (v_limit - v_prev_limit) * least(1, greatest(0, coalesce(v_remaining_share, 1))))::integer;
    end if;
  end if;

  -- Unpaid renewal: the grace days, not the whole unpaid window.
  if v_grace and v_limit >= 0 then
    v_grace_share := extract(epoch from c_payment_grace)
      / nullif(extract(epoch from (v_end - v_start)), 0);
    v_limit := ceil(v_limit * least(1, greatest(0, coalesce(v_grace_share, 1))))::integer;
  end if;

  return query select
    v_plan,
    case when v_has_sub then v_sub.status else null end,
    v_grace,
    v_grace_ends,
    v_start,
    v_end,
    v_limit,
    -- Free cannot buy the pack that repays an overdraft, so it gets none.
    case when v_limit < 0 or v_plan = 'free' then 0::double precision
         else least(250, greatest(40, v_limit * 0.10))::double precision end;
end;
$function$;

-- 3. Premium 5000 credits ------------------------------------------------------

update public.subscription_plans
set credit_limit = 5000,
    credit_limit_bdt = 5000,
    usage_limit_minutes = public.plan_minutes_estimate(5000)
where id = 'unlimited';
