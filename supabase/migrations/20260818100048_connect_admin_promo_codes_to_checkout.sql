-- Connect admin-managed promo codes to the authenticated desktop validator and
-- give the Stripe webhook one idempotent, concurrency-safe redemption writer.

create or replace function public.validate_promo_code(
  p_code text,
  p_user_id uuid,
  p_currency text
)
returns table (
  is_valid boolean,
  discount_percent integer,
  error_message text
)
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_promo public.promo_codes%rowtype;
begin
  if auth.uid() is null or p_user_id is distinct from auth.uid() then
    return query select false, null::integer, 'Not authenticated'::text;
    return;
  end if;

  select * into v_promo
  from public.promo_codes
  where code = upper(trim(coalesce(p_code, '')))
    and is_active = true;

  if not found then
    return query select false, null::integer, 'Invalid promo code'::text;
  elsif v_promo.valid_from is not null and v_promo.valid_from > now() then
    return query select false, null::integer, 'Promo code is not active yet'::text;
  elsif v_promo.valid_until is not null and v_promo.valid_until < now() then
    return query select false, null::integer, 'Promo code has expired'::text;
  elsif v_promo.max_redemptions is not null
      and coalesce(v_promo.current_redemptions, 0) >= v_promo.max_redemptions then
    return query select false, null::integer, 'Promo code has been fully redeemed'::text;
  elsif exists (
    select 1 from public.promo_redemptions
    where user_id = p_user_id and promo_code_id = v_promo.id
  ) then
    return query select false, null::integer, 'You have already used this code'::text;
  elsif coalesce(v_promo.discount_percent, 0) <= 0 then
    return query select false, null::integer, 'Promo code has no valid discount'::text;
  else
    return query select true, v_promo.discount_percent, null::text;
  end if;
end;
$$;

revoke all on function public.validate_promo_code(text, uuid, text) from public, anon;
grant execute on function public.validate_promo_code(text, uuid, text) to authenticated, service_role;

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

  insert into public.promo_redemptions (user_id, promo_code_id)
  values (p_user_id, p_promo_code_id);

  update public.promo_codes
  set current_redemptions = coalesce(current_redemptions, 0) + 1
  where id = p_promo_code_id;

  return true;
end;
$$;

revoke all on function public.record_promo_redemption(uuid, uuid) from public, anon, authenticated;
grant execute on function public.record_promo_redemption(uuid, uuid) to service_role;
