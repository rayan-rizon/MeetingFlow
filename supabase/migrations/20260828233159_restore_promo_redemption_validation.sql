-- Restore the validation invariants that were unintentionally omitted when
-- this function was optimized for reservation-index use. The service-role-only
-- checkout path remains the authoritative caller.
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

  if not found
      or coalesce(v_promo.is_active, false) = false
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

  -- Expired reservations no longer consume capacity. A retry by the same user
  -- supersedes its pending reservation instead of artificially occupying it.
  update public.promo_redemption_reservations
  set status = 'released', released_at = now()
  where promo_code_id = p_promo_code_id
    and status = 'pending'
    and expires_at <= now();

  update public.promo_redemption_reservations
  set status = 'released', released_at = now()
  where user_id = p_user_id
    and promo_code_id = p_promo_code_id
    and status = 'pending';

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
    return null;
end;
$$;

revoke all on function public.reserve_promo_redemption(uuid, uuid, text)
  from public, anon, authenticated;
grant execute on function public.reserve_promo_redemption(uuid, uuid, text)
  to service_role;
