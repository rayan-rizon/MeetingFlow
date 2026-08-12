-- Meter each server-owned Flux relay lane without trusting client-reported
-- duration. The provider credential never leaves the Edge Function, so the
-- database lease and relay lifetime are an enforceable concurrency/spend cap.

create table if not exists public.flux_usage_leases (
    id uuid primary key default gen_random_uuid(),
    user_id uuid not null references auth.users(id) on delete cascade,
    lane text not null check (lane in ('microphone', 'system-audio')),
    model text not null check (model in ('flux-general-en', 'flux-general-multi')),
    lane_count smallint not null check (lane_count between 1 and 2),
    reserved_seconds integer not null check (reserved_seconds between 60 and 600),
    reserved_credits double precision not null check (reserved_credits > 0),
    billed_seconds integer,
    billed_credits double precision,
    status text not null default 'active' check (status in ('active', 'finalized', 'expired')),
    provider_key_id text,
    started_at timestamptz not null default now(),
    expires_at timestamptz not null,
    finalized_at timestamptz,
    created_at timestamptz not null default now()
);

create unique index if not exists flux_usage_leases_one_active_per_user_lane
    on public.flux_usage_leases (user_id, lane)
    where status = 'active';

create index if not exists flux_usage_leases_expiry_idx
    on public.flux_usage_leases (expires_at)
    where status = 'active';

alter table public.flux_usage_leases enable row level security;
revoke all on table public.flux_usage_leases from public, anon, authenticated;
grant all on table public.flux_usage_leases to service_role;

alter table public.usage_logs
    drop constraint if exists usage_logs_request_type_check;
alter table public.usage_logs
    add constraint usage_logs_request_type_check
    check (request_type = any (array[
        'gemini_stream', 'gemini_generate', 'gemini_vision', 'openai_vision',
        'openrouter_stream', 'openrouter_generate',
        'openai_stt', 'openrouter_stt', 'deepgram_flux'
    ]));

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

    -- Serializes relay admission per account and lane, including concurrent devices.
    perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':' || v_lane, 0));

    select * into v_existing
    from public.flux_usage_leases
    where user_id = p_user_id and lane = v_lane and status = 'active'
    for update;

    -- A normal desktop renewal closes its socket at 90 seconds. Edge runtime
    -- shutdown can race the async close/finalize callback, so a replacement
    -- from the same metered account/lane may retire an old lease after 85s.
    -- Younger duplicates remain blocked. The old lease is billed from server
    -- time before the new reservation is admitted, so this cannot create free
    -- concurrent provider usage.
    if found and v_existing.expires_at > now()
       and v_existing.started_at > now() - interval '85 seconds' then
        raise exception using
            errcode = 'P0001',
            message = 'A Flux stream is already active for this account';
    elsif found and v_existing.expires_at > now() then
        perform public.finalize_flux_usage_lease(p_user_id, v_existing.id);
    elsif found then
        -- Expired leases are charged at the already-reserved ceiling. This is
        -- the fail-closed path when neither endpoint delivered a close event.
        update public.flux_usage_leases
        set status = 'expired', billed_seconds = v_existing.reserved_seconds,
            billed_credits = v_existing.reserved_credits, finalized_at = now()
        where id = v_existing.id;
        perform public.record_reserved_usage_v2(
            p_user_id, 'deepgram_flux', v_existing.model, 0, 0,
            v_existing.reserved_seconds, v_existing.reserved_credits
        );
    end if;

    -- One display credit represents $0.001 buffered provider cost. Current
    -- PAYG rates plus a 20% reserve: English 7.8 cr/stream-minute,
    -- multilingual 9.36 cr/stream-minute.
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

create or replace function public.attach_flux_provider_key(
    p_user_id uuid,
    p_lease_id uuid,
    p_provider_key_id text
)
returns boolean
language sql
security definer
set search_path = public, pg_temp
as $$
    update public.flux_usage_leases
    set provider_key_id = nullif(left(p_provider_key_id, 200), '')
    where id = p_lease_id and user_id = p_user_id and status = 'active'
    returning true;
$$;

create or replace function public.finalize_flux_usage_lease(
    p_user_id uuid,
    p_lease_id uuid
)
returns table (
    finalized boolean,
    billed_seconds integer,
    billed_credits double precision,
    refunded_credits double precision,
    provider_key_id text
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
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

    -- Server time is authoritative. A modified client cannot claim a shorter
    -- duration to manufacture a refund.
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
        0, 0, v_elapsed, v_actual
    );

    return query select true, v_elapsed, v_actual, v_refund, v_lease.provider_key_id;
end;
$$;

revoke all on function public.start_flux_usage_lease(uuid, text, integer, text) from public, anon, authenticated;
revoke all on function public.attach_flux_provider_key(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.finalize_flux_usage_lease(uuid, uuid) from public, anon, authenticated;
grant execute on function public.start_flux_usage_lease(uuid, text, integer, text) to service_role;
grant execute on function public.attach_flux_provider_key(uuid, uuid, text) to service_role;
grant execute on function public.finalize_flux_usage_lease(uuid, uuid) to service_role;
