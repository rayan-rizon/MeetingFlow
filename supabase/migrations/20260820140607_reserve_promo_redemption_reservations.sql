-- Reserve promo capacity before creating a Stripe Checkout Session. The
-- checkout validator is intentionally advisory; this table and the functions
-- below are the authoritative concurrency boundary.

create table if not exists public.promo_redemption_reservations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  promo_code_id uuid not null references public.promo_codes(id) on delete restrict,
  plan_id text not null,
  checkout_session_id text unique,
  status text not null default 'pending'
    check (status in ('pending', 'completed', 'released')),
  expires_at timestamptz not null default (now() + interval '30 minutes'),
  created_at timestamptz not null default now(),
  completed_at timestamptz,
  released_at timestamptz
);

create index if not exists promo_redemption_reservations_capacity_idx
  on public.promo_redemption_reservations (promo_code_id, status, expires_at);

create unique index if not exists promo_redemption_reservations_user_code_pending_idx
  on public.promo_redemption_reservations (user_id, promo_code_id)
  where status = 'pending';

alter table public.promo_redemption_reservations enable row level security;
revoke all on table public.promo_redemption_reservations from public, anon, authenticated;
grant all on table public.promo_redemption_reservations to service_role;

-- Return a reservation id only while the promo row is locked. Existing
-- finalized redemptions and live reservations both consume capacity.
create or replace function public.reserve_promo_redemption(
  p_user_id uuid,
  p_promo_code_id uuid,
  p_plan_id text
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_promo public.promo_codes%rowtype;
  v_active_reservations integer;
  v_reservation_id uuid;
begin
  if p_plan_id is null or length(trim(p_plan_id)) = 0 then
    return null;
  end if;

  select * into v_promo
  from public.promo_codes
  where id = p_promo_code_id
  for update;

  if not found then
    return null;
  end if;

  -- Expired reservations stop counting against the cap on the next attempt.
  update public.promo_redemption_reservations
  set status = 'released', released_at = now()
  where promo_code_id = p_promo_code_id
    and status = 'pending'
    and expires_at <= now();

  if coalesce(v_promo.is_active, false) = false
      or (v_promo.valid_from is not null and v_promo.valid_from > now())
      or (v_promo.valid_until is not null and v_promo.valid_until < now())
      or coalesce(v_promo.discount_percent, 0) not between 1 and 100
      or (v_promo.applicable_plans is not null
          and cardinality(v_promo.applicable_plans) > 0
          and not (p_plan_id = any(v_promo.applicable_plans))) then
    return null;
  end if;

  if exists (
    select 1
    from public.promo_redemptions
    where user_id = p_user_id and promo_code_id = p_promo_code_id
  ) then
    return null;
  end if;

  select count(*)::integer into v_active_reservations
  from public.promo_redemption_reservations
  where promo_code_id = p_promo_code_id
    and status = 'pending'
    and expires_at > now();

  if v_promo.max_redemptions is not null
      and coalesce(v_promo.current_redemptions, 0) + v_active_reservations
          >= v_promo.max_redemptions then
    return null;
  end if;

  insert into public.promo_redemption_reservations (user_id, promo_code_id, plan_id)
  values (p_user_id, p_promo_code_id, p_plan_id)
  returning id into v_reservation_id;

  return v_reservation_id;
exception
  when unique_violation then
    -- A second checkout attempt by the same user/code is not a new claim.
    return null;
end;
$$;

revoke all on function public.reserve_promo_redemption(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.reserve_promo_redemption(uuid, uuid, text)
  to service_role;

create or replace function public.release_promo_redemption_reservation(
  p_reservation_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  update public.promo_redemption_reservations
  set status = 'released', released_at = now()
  where id = p_reservation_id
    and status = 'pending';
  return found;
end;
$$;

revoke all on function public.release_promo_redemption_reservation(uuid)
  from public, anon, authenticated;
grant execute on function public.release_promo_redemption_reservation(uuid)
  to service_role;

-- Keep the existing two-argument writer safe for legacy Stripe sessions while
-- new sessions use finalize_promo_redemption below. Its row lock is still the
-- final cap check for sessions created before reservation support was deployed.
create or replace function public.record_promo_redemption(
  p_user_id uuid,
  p_promo_code_id uuid
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_promo public.promo_codes%rowtype;
begin
  select * into v_promo
  from public.promo_codes
  where id = p_promo_code_id
  for update;

  if not found then
    raise exception 'Promo code not found';
  end if;

  if exists (
    select 1 from public.promo_redemptions
    where user_id = p_user_id and promo_code_id = p_promo_code_id
  ) then
    return false;
  end if;

  if coalesce(v_promo.is_active, false) = false
      or (v_promo.valid_from is not null and v_promo.valid_from > now())
      or (v_promo.valid_until is not null and v_promo.valid_until < now())
      or coalesce(v_promo.discount_percent, 0) not between 1 and 100
      or (v_promo.max_redemptions is not null
          and coalesce(v_promo.current_redemptions, 0) >= v_promo.max_redemptions) then
    return false;
  end if;

  insert into public.promo_redemptions (user_id, promo_code_id)
  values (p_user_id, p_promo_code_id);

  update public.promo_codes
  set current_redemptions = coalesce(current_redemptions, 0) + 1
  where id = p_promo_code_id;

  return true;
end;
$$;

revoke all on function public.record_promo_redemption(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.record_promo_redemption(uuid, uuid)
  to service_role;

-- Finalize a reservation and redemption in one transaction. The promo row is
-- locked first, matching reserve_promo_redemption, so capacity cannot be
-- exceeded by concurrent webhook deliveries.
create or replace function public.finalize_promo_redemption(
  p_user_id uuid,
  p_promo_code_id uuid,
  p_plan_id text,
  p_reservation_id uuid,
  p_checkout_session_id text
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_promo public.promo_codes%rowtype;
  v_reservation public.promo_redemption_reservations%rowtype;
begin
  select * into v_promo
  from public.promo_codes
  where id = p_promo_code_id
  for update;

  if not found then
    raise exception 'Promo code not found';
  end if;

  if exists (
    select 1 from public.promo_redemptions
    where user_id = p_user_id and promo_code_id = p_promo_code_id
  ) then
    update public.promo_redemption_reservations
    set status = 'completed', completed_at = coalesce(completed_at, now()),
        checkout_session_id = coalesce(checkout_session_id, p_checkout_session_id)
    where id = p_reservation_id and status = 'pending';
    return false;
  end if;

  -- Legacy sessions do not have a reservation id. Keep their final write
  -- inside the same plan/cap boundary, without granting a new reservation.
  if p_reservation_id is null then
    if p_plan_id is null or length(trim(p_plan_id)) = 0
        or coalesce(v_promo.is_active, false) = false
        or (v_promo.valid_from is not null and v_promo.valid_from > now())
        or (v_promo.valid_until is not null and v_promo.valid_until < now())
        or coalesce(v_promo.discount_percent, 0) not between 1 and 100
        or (v_promo.applicable_plans is not null
            and cardinality(v_promo.applicable_plans) > 0
            and not (p_plan_id = any(v_promo.applicable_plans)))
        or (v_promo.max_redemptions is not null
            and coalesce(v_promo.current_redemptions, 0) >= v_promo.max_redemptions) then
      return false;
    end if;

    insert into public.promo_redemptions (user_id, promo_code_id)
    values (p_user_id, p_promo_code_id);

    update public.promo_codes
    set current_redemptions = coalesce(current_redemptions, 0) + 1
    where id = p_promo_code_id;

    return true;
  end if;

  select * into v_reservation
  from public.promo_redemption_reservations
  where id = p_reservation_id
    and user_id = p_user_id
    and promo_code_id = p_promo_code_id
  for update;

  if not found or v_reservation.status <> 'pending' then
    raise exception 'Promo redemption reservation is missing or already finalized';
  end if;
  if v_reservation.expires_at <= now() then
    update public.promo_redemption_reservations
    set status = 'released', released_at = now()
    where id = p_reservation_id;
    raise exception 'Promo redemption reservation expired';
  end if;
  if v_reservation.plan_id is distinct from p_plan_id then
    raise exception 'Promo redemption plan mismatch';
  end if;
  if p_checkout_session_id is null or length(trim(p_checkout_session_id)) = 0 then
    raise exception 'Promo redemption is missing the checkout session';
  end if;
  if v_promo.max_redemptions is not null
      and coalesce(v_promo.current_redemptions, 0) >= v_promo.max_redemptions then
    raise exception 'Promo code has been fully redeemed';
  end if;

  insert into public.promo_redemptions (user_id, promo_code_id)
  values (p_user_id, p_promo_code_id);

  update public.promo_codes
  set current_redemptions = coalesce(current_redemptions, 0) + 1
  where id = p_promo_code_id;

  update public.promo_redemption_reservations
  set status = 'completed', completed_at = now(), checkout_session_id = p_checkout_session_id
  where id = p_reservation_id;

  return true;
end;
$$;

revoke all on function public.finalize_promo_redemption(uuid, uuid, text, uuid, text)
  from public, anon, authenticated;
grant execute on function public.finalize_promo_redemption(uuid, uuid, text, uuid, text)
  to service_role;
