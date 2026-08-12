-- Allow the desktop's planned 90-second Flux socket rotation to replace its
-- own metered lease even if an Edge Runtime close callback is delayed. Older
-- usage is finalized from server time before the new reservation is created;
-- early duplicate sockets remain rejected.

create or replace function public.start_flux_usage_lease(
    p_user_id uuid,
    p_model text,
    p_lane_count integer,
    p_lane text
)
returns table (
    allowed boolean,
    lease_id uuid,
    reserved_credits double precision,
    expires_at timestamptz,
    credits_used double precision,
    credit_limit integer
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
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
    if p_user_id is null then
        raise exception 'user is required';
    end if;

    v_model := case when p_model = 'flux-general-multi'
        then 'flux-general-multi' else 'flux-general-en' end;
    v_lane_count := greatest(1, least(coalesce(p_lane_count, 1), 2));
    v_lane := case when p_lane = 'system-audio' then 'system-audio' else 'microphone' end;

    perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_lane, 0));

    select * into v_existing
    from public.flux_usage_leases
    where user_id = p_user_id and lane = v_lane and status = 'active'
    for update;

    if found and v_existing.expires_at > now()
       and v_existing.started_at > now() - interval '85 seconds' then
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
            v_existing.reserved_seconds, v_existing.reserved_credits
        );
    end if;

    v_credits_per_stream_minute := case
        when v_model = 'flux-general-multi' then 9.36 else 7.8 end;
    v_reserved_credits := round(
        (v_credits_per_stream_minute * v_lane_count * v_reserved_seconds / 60.0)::numeric,
        1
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

revoke all on function public.start_flux_usage_lease(uuid, text, integer, text)
    from public, anon, authenticated;
grant execute on function public.start_flux_usage_lease(uuid, text, integer, text)
    to service_role;
