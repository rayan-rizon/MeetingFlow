begin;

-- Session telemetry is analytics input, not user-authored content.  Remove the
-- direct table write surface and expose one bounded, idempotent RPC instead.
alter table public.user_sessions
  add column if not exists client_session_id uuid;

create unique index if not exists user_sessions_user_client_session_uniq
  on public.user_sessions (user_id, client_session_id)
  where client_session_id is not null;

drop policy if exists "Users can insert own sessions" on public.user_sessions;
revoke insert on table public.user_sessions from authenticated;
grant select on table public.user_sessions to authenticated;

create or replace function public.record_user_session(
  p_client_session_id uuid,
  p_meeting_type text,
  p_question_count integer,
  p_duration_minutes integer,
  p_started_at timestamptz,
  p_ended_at timestamptz,
  p_summary text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_existing_id uuid;
  v_session_id uuid;
begin
  if v_user_id is null then
    raise exception using errcode = '42501', message = 'Authentication required';
  end if;
  if p_client_session_id is null then
    raise exception using errcode = '22023', message = 'client_session_id is required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_user_id::text || ':session', 0));

  select id into v_existing_id
  from public.user_sessions
  where user_id = v_user_id and client_session_id = p_client_session_id;
  if found then return v_existing_id; end if;

  if p_meeting_type is null or char_length(btrim(p_meeting_type)) not between 1 and 80
     or p_question_count is null or p_question_count not between 0 and 10000
     or p_duration_minutes is null or p_duration_minutes not between 0 and 1440
     or p_ended_at is null or p_ended_at > now() + interval '5 minutes'
     or p_ended_at < now() - interval '25 hours'
     or (p_started_at is not null and (
       p_started_at > p_ended_at or
       p_started_at < p_ended_at - interval '24 hours'
     ))
     or char_length(coalesce(p_summary, '')) > 500 then
    raise exception using errcode = '22023', message = 'Invalid session telemetry';
  end if;

  if (select count(*) from public.user_sessions
      where user_id = v_user_id and created_at >= now() - interval '24 hours') >= 120 then
    raise exception using errcode = 'P0001', message = 'Session telemetry rate limit exceeded';
  end if;

  insert into public.user_sessions (
    user_id, client_session_id, meeting_type, question_count,
    duration_minutes, started_at, ended_at, summary
  ) values (
    v_user_id, p_client_session_id, btrim(p_meeting_type), p_question_count,
    p_duration_minutes, p_started_at, p_ended_at, coalesce(p_summary, '')
  )
  on conflict (user_id, client_session_id) where client_session_id is not null
  do update set client_session_id = excluded.client_session_id
  returning id into v_session_id;

  return v_session_id;
end;
$$;

revoke all on function public.record_user_session(
  uuid, text, integer, integer, timestamptz, timestamptz, text
) from public, anon;
grant execute on function public.record_user_session(
  uuid, text, integer, integer, timestamptz, timestamptz, text
) to authenticated, service_role;

-- Checkout admission is kept server-only.  It serializes attempts per user,
-- bounds frequency, and lets the Edge Function replay an already-created
-- Stripe Checkout/Portal URL after an ambiguous network retry.
create table if not exists public.checkout_intents (
  user_id uuid not null references auth.users(id) on delete cascade,
  request_id uuid not null,
  intent_fingerprint text not null check (intent_fingerprint ~ '^[0-9a-f]{64}$'),
  status text not null default 'pending' check (status in ('pending', 'completed', 'failed')),
  stripe_session_id text,
  checkout_url text,
  promo_reservation_id uuid,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (user_id, request_id)
);

create index if not exists checkout_intents_user_created_idx
  on public.checkout_intents (user_id, created_at desc);

alter table public.checkout_intents enable row level security;
revoke all on table public.checkout_intents from public, anon, authenticated;
grant all on table public.checkout_intents to service_role;

create or replace function public.claim_checkout_intent(
  p_user_id uuid,
  p_request_id uuid,
  p_intent_fingerprint text
)
returns table (
  allowed boolean,
  replay boolean,
  reason text,
  retry_after_seconds integer,
  checkout_url text,
  stripe_session_id text,
  promo_reservation_id uuid
)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_existing public.checkout_intents%rowtype;
  v_retry integer;
begin
  if p_user_id is null or p_request_id is null
     or p_intent_fingerprint !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'Invalid checkout intent';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':checkout', 0));

  select * into v_existing
  from public.checkout_intents
  where user_id = p_user_id and request_id = p_request_id
  for update;

  if found then
    if v_existing.intent_fingerprint <> p_intent_fingerprint then
      raise exception using errcode = '22023', message = 'Idempotency key reused with different checkout parameters';
    end if;
    if v_existing.status = 'completed' and v_existing.checkout_url is not null then
      return query select false, true, 'completed'::text, 0,
        v_existing.checkout_url, v_existing.stripe_session_id,
        v_existing.promo_reservation_id;
      return;
    end if;
    if v_existing.status = 'pending'
       and v_existing.updated_at >= now() - interval '30 seconds' then
      v_retry := greatest(1, ceil(extract(epoch from (
        v_existing.updated_at + interval '30 seconds' - now()
      )))::integer);
      return query select false, false, 'in_progress'::text, v_retry,
        null::text, null::text, v_existing.promo_reservation_id;
      return;
    end if;
    update public.checkout_intents
    set status = 'pending', updated_at = now()
    where user_id = p_user_id and request_id = p_request_id;
    return query select true, false, 'retry'::text, 0,
      null::text, null::text, v_existing.promo_reservation_id;
    return;
  end if;

  if exists (
    select 1 from public.checkout_intents
    where user_id = p_user_id and status = 'pending'
      and updated_at >= now() - interval '30 seconds'
  ) then
    select greatest(1, ceil(extract(epoch from (
      max(updated_at) + interval '30 seconds' - now()
    )))::integer) into v_retry
    from public.checkout_intents
    where user_id = p_user_id and status = 'pending';
    return query select false, false, 'in_progress'::text, v_retry,
      null::text, null::text, null::uuid;
    return;
  end if;

  update public.checkout_intents
  set status = 'failed', updated_at = now()
  where user_id = p_user_id and status = 'pending';

  if (select count(*) from public.checkout_intents
      where user_id = p_user_id and created_at >= now() - interval '10 minutes') >= 8 then
    return query select false, false, 'rate_limited'::text, 600,
      null::text, null::text, null::uuid;
    return;
  end if;

  insert into public.checkout_intents (user_id, request_id, intent_fingerprint)
  values (p_user_id, p_request_id, p_intent_fingerprint);
  return query select true, false, 'created'::text, 0,
    null::text, null::text, null::uuid;
end;
$$;

create or replace function public.set_checkout_intent_promo_reservation(
  p_user_id uuid,
  p_request_id uuid,
  p_intent_fingerprint text,
  p_promo_reservation_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.checkout_intents
  set promo_reservation_id = p_promo_reservation_id, updated_at = now()
  where user_id = p_user_id and request_id = p_request_id
    and intent_fingerprint = p_intent_fingerprint and status = 'pending'
    and (promo_reservation_id is null or promo_reservation_id = p_promo_reservation_id);
  return found;
end;
$$;

create or replace function public.complete_checkout_intent(
  p_user_id uuid,
  p_request_id uuid,
  p_intent_fingerprint text,
  p_stripe_session_id text,
  p_checkout_url text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_checkout_url is null or char_length(p_checkout_url) > 4096
     or p_stripe_session_id is null or char_length(p_stripe_session_id) > 255 then
    raise exception using errcode = '22023', message = 'Invalid checkout completion';
  end if;

  update public.checkout_intents
  set status = 'completed', stripe_session_id = p_stripe_session_id,
      checkout_url = p_checkout_url, updated_at = now()
  where user_id = p_user_id and request_id = p_request_id
    and intent_fingerprint = p_intent_fingerprint;
  return found;
end;
$$;

create or replace function public.fail_checkout_intent(
  p_user_id uuid,
  p_request_id uuid,
  p_intent_fingerprint text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.checkout_intents
  set status = 'failed', updated_at = now()
  where user_id = p_user_id and request_id = p_request_id
    and intent_fingerprint = p_intent_fingerprint and status = 'pending';
  return found;
end;
$$;

revoke all on function public.claim_checkout_intent(uuid, uuid, text) from public, anon, authenticated;
revoke all on function public.set_checkout_intent_promo_reservation(uuid, uuid, text, uuid) from public, anon, authenticated;
revoke all on function public.complete_checkout_intent(uuid, uuid, text, text, text) from public, anon, authenticated;
revoke all on function public.fail_checkout_intent(uuid, uuid, text) from public, anon, authenticated;
grant execute on function public.claim_checkout_intent(uuid, uuid, text) to service_role;
grant execute on function public.set_checkout_intent_promo_reservation(uuid, uuid, text, uuid) to service_role;
grant execute on function public.complete_checkout_intent(uuid, uuid, text, text, text) to service_role;
grant execute on function public.fail_checkout_intent(uuid, uuid, text) to service_role;

commit;
