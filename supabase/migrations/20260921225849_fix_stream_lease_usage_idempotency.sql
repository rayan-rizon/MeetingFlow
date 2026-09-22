-- The idempotency migration removed the seven-argument
-- record_reserved_usage_v2 overload.  The historical Flux and Deepgram lease
-- functions still called that overload, which makes the linked schema fail
-- lint and would break lease expiry/finalization at runtime.  Use each lease
-- UUID as the usage-log idempotency key: a retry of the same lease transition
-- can never create a second usage row or summary increment.

begin;

create or replace function public.start_flux_usage_lease(
    p_user_id uuid, p_model text, p_lane_count integer, p_lane text
)
returns table (
    allowed boolean, lease_id uuid, reserved_credits double precision,
    expires_at timestamptz, credits_used double precision, credit_limit integer
)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_existing public.flux_usage_leases%rowtype;
    v_model text;
    v_lane_count integer;
    v_lane text;
    v_reserved_seconds constant integer := 120;
    v_credits_per_stream_minute double precision;
    v_reserved_credits double precision;
    v_reservation record;
    v_lease_id uuid;
    v_expires_at timestamptz := now() + interval '130 seconds';
begin
    if p_user_id is null then raise exception 'user is required'; end if;

    v_model := case when p_model = 'flux-general-multi' then 'flux-general-multi' else 'flux-general-en' end;
    v_lane_count := greatest(1, least(coalesce(p_lane_count, 1), 2));
    v_lane := case when p_lane = 'system-audio' then 'system-audio' else 'microphone' end;

    perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_lane, 0));

    select * into v_existing
    from public.flux_usage_leases
    where user_id = p_user_id and lane = v_lane and status = 'active'
    for update;

    if found and v_existing.expires_at > now()
       and v_existing.started_at > now() - interval '10 seconds' then
        raise exception using
            errcode = 'P0001',
            message = 'A Flux stream is already active for this account';
    elsif found and v_existing.expires_at > now() then
        perform public.finalize_flux_usage_lease(p_user_id, v_existing.id);
    elsif found then
        update public.flux_usage_leases
        set status = 'expired', billed_seconds = v_existing.reserved_seconds,
            billed_credits = v_existing.reserved_credits, finalized_at = now()
        where id = v_existing.id;
        perform public.record_reserved_usage_v2(
            p_user_id, 'deepgram_flux', v_existing.model, 0, 0,
            v_existing.reserved_seconds, v_existing.reserved_credits,
            v_existing.id
        );
    end if;

    v_credits_per_stream_minute := case
        when v_model = 'flux-general-multi' then 9.36 else 7.8 end;
    v_reserved_credits := round(
        (v_credits_per_stream_minute * v_lane_count * v_reserved_seconds / 60.0)::numeric, 1
    )::double precision;

    select * into v_reservation
    from public.reserve_usage_credits_v2(p_user_id, v_reserved_credits);

    if not coalesce(v_reservation.allowed, false) then
        return query select false, null::uuid, v_reserved_credits, null::timestamptz,
            coalesce(v_reservation.credits_used, 0)::double precision,
            coalesce(v_reservation.credit_limit, 0)::integer;
        return;
    end if;

    insert into public.flux_usage_leases (
        user_id, lane, model, lane_count, reserved_seconds, reserved_credits, expires_at
    ) values (
        p_user_id, v_lane, v_model, v_lane_count, v_reserved_seconds, v_reserved_credits, v_expires_at
    ) returning id into v_lease_id;

    return query select true, v_lease_id, v_reserved_credits, v_expires_at,
        v_reservation.credits_used::double precision,
        v_reservation.credit_limit::integer;
end;
$$;

create or replace function public.finalize_flux_usage_lease(
    p_user_id uuid, p_lease_id uuid
)
returns table (
    finalized boolean,
    billed_seconds integer,
    billed_credits double precision,
    refunded_credits double precision,
    provider_key_id text
)
language plpgsql security definer set search_path = public, pg_temp as $$
declare
    v_lease public.flux_usage_leases%rowtype;
    v_elapsed integer;
    v_actual double precision;
    v_refund double precision;
begin
    perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

    select * into v_lease
    from public.flux_usage_leases
    where id = p_lease_id and user_id = p_user_id
    for update;

    if not found then
        return query select false, 0, 0::double precision, 0::double precision, null::text;
        return;
    end if;

    if v_lease.status <> 'active' then
        return query select true,
            coalesce(v_lease.billed_seconds, v_lease.reserved_seconds),
            coalesce(v_lease.billed_credits, v_lease.reserved_credits),
            greatest(0, v_lease.reserved_credits - coalesce(v_lease.billed_credits, v_lease.reserved_credits)),
            v_lease.provider_key_id;
        return;
    end if;

    v_elapsed := greatest(1, least(
        v_lease.reserved_seconds,
        ceil(extract(epoch from (now() - v_lease.started_at)))::integer
    ));
    v_actual := round((v_lease.reserved_credits * v_elapsed / v_lease.reserved_seconds)::numeric, 1)::double precision;
    v_actual := greatest(0.1, least(v_lease.reserved_credits, v_actual));
    v_refund := greatest(0, v_lease.reserved_credits - v_actual);

    update public.flux_usage_leases
    set status = case when now() >= expires_at then 'expired' else 'finalized' end,
        billed_seconds = v_elapsed,
        billed_credits = v_actual,
        finalized_at = now()
    where id = v_lease.id;

    perform public.refund_usage_credits_v2(p_user_id, v_refund);
    perform public.record_reserved_usage_v2(
        p_user_id, 'deepgram_flux', v_lease.model,
        0, 0, v_elapsed, v_actual, v_lease.id
    );

    return query select true, v_elapsed, v_actual, v_refund, v_lease.provider_key_id;
end;
$$;

create or replace function public.start_deepgram_stream_usage_lease(
    p_user_id uuid, p_model text, p_lane_count integer, p_lane text
)
returns table (
    allowed boolean, lease_id uuid, reserved_credits double precision,
    expires_at timestamptz, credits_used double precision, credit_limit integer
)
language plpgsql security definer set search_path = public, pg_temp as $$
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
begin
    if p_user_id is null then raise exception 'user is required'; end if;

    v_model := case
        when p_model = 'nova-3' then 'nova-3'
        when p_model = 'flux-general-multi' then 'flux-general-multi'
        else 'flux-general-en'
    end;
    v_lane_count := greatest(1, least(coalesce(p_lane_count, 1), 2));
    v_lane := case when p_lane = 'system-audio' then 'system-audio' else 'microphone' end;

    perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_lane, 0));

    select * into v_existing
    from public.deepgram_stream_usage_leases
    where user_id = p_user_id and lane = v_lane and status = 'active'
    for update;

    if found and v_existing.expires_at > now()
       and v_existing.started_at > now() - interval '85 seconds' then
        raise exception using
            errcode = 'P0001',
            message = 'A Deepgram stream is already active for this account';
    elsif found and v_existing.expires_at > now() then
        perform public.finalize_deepgram_stream_usage_lease(p_user_id, v_existing.id);
    elsif found then
        update public.deepgram_stream_usage_leases
        set status = 'expired', billed_seconds = v_existing.reserved_seconds,
            billed_credits = v_existing.reserved_credits, finalized_at = now()
        where id = v_existing.id;
        perform public.record_reserved_usage_v2(
            p_user_id,
            case when v_existing.model = 'nova-3' then 'deepgram_nova' else 'deepgram_flux' end,
            v_existing.model, 0, 0, v_existing.reserved_seconds, v_existing.reserved_credits,
            v_existing.id
        );
    end if;

    v_credits_per_stream_minute := case
        when v_model = 'nova-3' then 5.76
        when v_model = 'flux-general-multi' then 9.36
        else 7.8
    end;
    v_reserved_credits := round(
        (v_credits_per_stream_minute * v_lane_count * v_reserved_seconds / 60.0)::numeric, 1
    )::double precision;

    select * into v_reservation
    from public.reserve_usage_credits_v2(p_user_id, v_reserved_credits);

    if not coalesce(v_reservation.allowed, false) then
        return query select false, null::uuid, v_reserved_credits, null::timestamptz,
            coalesce(v_reservation.credits_used, 0)::double precision,
            coalesce(v_reservation.credit_limit, 0)::integer;
        return;
    end if;

    insert into public.deepgram_stream_usage_leases (
        user_id, lane, model, lane_count, reserved_seconds, reserved_credits, expires_at
    ) values (
        p_user_id, v_lane, v_model, v_lane_count, v_reserved_seconds, v_reserved_credits, v_expires_at
    ) returning id into v_lease_id;

    return query select true, v_lease_id, v_reserved_credits, v_expires_at,
        v_reservation.credits_used::double precision,
        v_reservation.credit_limit::integer;
end;
$$;

create or replace function public.finalize_deepgram_stream_usage_lease(
    p_user_id uuid, p_lease_id uuid
)
returns void
language plpgsql security definer set search_path = public, pg_temp as $$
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
        case when v_lease.model = 'nova-3' then 'deepgram_nova' else 'deepgram_flux' end,
        v_lease.model, 0, 0, v_elapsed, v_actual, v_lease.id
    );
end;
$$;

revoke all on function public.start_flux_usage_lease(uuid, text, integer, text)
  from public, anon, authenticated;
revoke all on function public.finalize_flux_usage_lease(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.start_deepgram_stream_usage_lease(uuid, text, integer, text)
  from public, anon, authenticated;
revoke all on function public.finalize_deepgram_stream_usage_lease(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.start_flux_usage_lease(uuid, text, integer, text)
  to service_role;
grant execute on function public.finalize_flux_usage_lease(uuid, uuid)
  to service_role;
grant execute on function public.start_deepgram_stream_usage_lease(uuid, text, integer, text)
  to service_role;
grant execute on function public.finalize_deepgram_stream_usage_lease(uuid, uuid)
  to service_role;

commit;
