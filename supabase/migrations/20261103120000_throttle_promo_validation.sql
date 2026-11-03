-- Promo validation is callable by every signed-in user through PostgREST and
-- answers "valid" or "invalid", so unthrottled it lets one account guess codes.
-- Checkout still enforces single use and redemption limits; this only stops
-- enumeration. One check per 2 seconds per user covers both validators.
begin;

create or replace function public.validate_promo_code(p_code text, p_user_id uuid, p_currency text)
 returns table(is_valid boolean, discount_percent integer, error_message text)
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_promo public.promo_codes%rowtype;
begin
  if auth.uid() is null or p_user_id is distinct from auth.uid() then
    return query select false, null::integer, 'Not authenticated'::text;
    return;
  end if;

  if public.throttle_user_action(p_user_id, 'validate_promo', 2) > 0 then
    return query select false, null::integer, 'Too many attempts. Wait a moment and try again.'::text;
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
$function$;

create or replace function public.validate_signup_promo(p_code text, p_user_id uuid, p_plan_id text default null::text)
 returns table(is_valid boolean, discount_percent integer, error_message text)
 language plpgsql
 security definer
 set search_path to ''
as $function$
declare v public.promo_codes%rowtype;
begin
  if auth.uid() is null or p_user_id is distinct from auth.uid() then
    return query select false,null::integer,'Sign in to check this code.'::text; return;
  end if;
  if public.throttle_user_action(p_user_id, 'validate_promo', 2) > 0 then
    return query select false,null::integer,'Too many attempts. Wait a moment and try again.'::text; return;
  end if;
  select * into v from public.promo_codes where code=upper(trim(p_code)) and is_active;
  if not found then return query select false,null::integer,'Invalid promo code.'::text;
  elsif exists(select 1 from public.user_subscriptions where user_id=p_user_id
    and stripe_subscription_id is not null and status in ('active','trialing','past_due','unpaid')) then
    return query select false,null::integer,'Promo codes apply to new subscriptions only.'::text;
  elsif v.valid_from>now() then return query select false,null::integer,'Promo code is not active yet.'::text;
  elsif v.valid_until<now() then return query select false,null::integer,'Promo code has expired.'::text;
  elsif coalesce(v.discount_percent,0) not between 1 and 100 then
    return query select false,null::integer,'Promo code has no valid discount.'::text;
  elsif v.max_redemptions is not null and coalesce(v.current_redemptions,0)
    +(select count(*) from public.promo_redemption_reservations where promo_code_id=v.id and status='pending')>=v.max_redemptions then
    return query select false,null::integer,'Promo code is no longer available.'::text;
  elsif exists(select 1 from public.promo_redemptions where user_id=p_user_id and promo_code_id=v.id) then
    return query select false,null::integer,'You have already used this code.'::text;
  elsif p_plan_id is not null and cardinality(v.applicable_plans)>0 and not(p_plan_id=any(v.applicable_plans)) then
    return query select false,null::integer,'Promo code does not apply to this plan.'::text;
  else return query select true,v.discount_percent,null::text;
  end if;
end;
$function$;

commit;
