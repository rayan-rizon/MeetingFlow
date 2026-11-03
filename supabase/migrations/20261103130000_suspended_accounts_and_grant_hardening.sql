-- 1. A suspended account must stop spending at once.
--
-- Suspension sets auth.users.banned_until and deletes the sessions, but
-- ai-proxy and flux-relay verify the access token locally, so a suspended
-- user's token kept working until it expired (up to an hour). The database now
-- refuses suspended accounts where spending is decided:
--   * admit_ai_request / start_admitted_stream_usage_lease: a clear refusal;
--   * reserve_usage_credits_v3: the backstop every credit hold, embedding and
--     stream lease passes through.
begin;

create or replace function public.account_is_suspended(p_user_id uuid)
returns boolean
language sql
stable
security definer
set search_path to 'public', 'pg_temp'
as $$
  select exists (
    select 1 from auth.users u
    where u.id = p_user_id and u.banned_until is not null and u.banned_until > now()
  );
$$;
revoke all on function public.account_is_suspended(uuid) from public, anon, authenticated;
grant execute on function public.account_is_suspended(uuid) to service_role;

create or replace function public.reserve_usage_credits_v3(p_user_id uuid, p_credits_cost double precision, p_allow_overdraft boolean)
 returns table(allowed boolean, credits_used double precision, credit_limit integer, plan_id text)
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_ent record;
  v_current double precision := 0;
  v_overdraft double precision := 0;
  v_pack_available double precision := 0;
  v_over_before double precision;
  v_over_needed double precision;
  v_from_pack double precision;
  v_from_overdraft double precision;
begin
  if p_credits_cost is null or p_credits_cost <= 0 then
    raise exception 'p_credits_cost must be positive';
  end if;
  if not public.account_is_verified(p_user_id) then
    raise exception 'account email is not verified' using errcode = 'P0002';
  end if;

  select * into v_ent from public.billing_entitlement(p_user_id);

  if public.account_is_suspended(p_user_id) then
    return query select false, 0::double precision, v_ent.credit_limit, v_ent.plan_id;
    return;
  end if;

  insert into public.usage_summaries (user_id, period_start, total_minutes, total_requests, total_tokens_in, total_tokens_out, total_credits, updated_at)
  values (p_user_id, v_ent.period_start, 0, 0, 0, 0, 0, now()) on conflict (user_id, period_start) do nothing;
  insert into public.credit_pack_balances (user_id, available_credits) values (p_user_id, 0) on conflict do nothing;
  select us.total_credits, us.overdraft_credits into v_current, v_overdraft from public.usage_summaries us
    where us.user_id = p_user_id and us.period_start = v_ent.period_start for update;
  select b.available_credits into v_pack_available from public.credit_pack_balances b
    where b.user_id = p_user_id for update;

  if v_ent.credit_limit >= 0 then
    -- Only the part of *this* request that lands past the allowance is paid
    -- from elsewhere; what was already past it was paid for already.
    v_over_before := greatest(0, v_current - v_ent.credit_limit);
    v_over_needed := greatest(0, v_current + p_credits_cost - v_ent.credit_limit) - v_over_before;
    v_from_pack := least(v_over_needed, v_pack_available);
    v_from_overdraft := v_over_needed - v_from_pack;

    if v_from_overdraft > 0 and not (
      coalesce(p_allow_overdraft, false)
      and v_overdraft + v_from_overdraft <= v_ent.overdraft_limit
    ) then
      return query select false, v_current, v_ent.credit_limit, v_ent.plan_id; return;
    end if;

    if v_from_pack > 0 then
      update public.credit_pack_balances set available_credits = available_credits - v_from_pack, updated_at = now()
      where user_id = p_user_id;
    end if;
    if v_from_overdraft > 0 then
      update public.usage_summaries set overdraft_credits = overdraft_credits + v_from_overdraft
      where user_id = p_user_id and period_start = v_ent.period_start;
    end if;
  end if;

  update public.usage_summaries us set total_credits = us.total_credits + p_credits_cost, updated_at = now()
    where us.user_id = p_user_id and us.period_start = v_ent.period_start returning us.total_credits into v_current;
  return query select true, v_current, v_ent.credit_limit, v_ent.plan_id;
end;
$function$;

create or replace function public.admit_ai_request(p_user_id uuid, p_request_type text, p_priority text, p_profile_id uuid, p_device_id text, p_capability text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  p record; b record; v_free text; v_plan jsonb; v_budget jsonb;
  v_capture_limit integer; v_window_start timestamptz; v_captures integer;
begin
  if p_request_type not in ('openrouter_stt','openrouter_generate','openrouter_stream','openrouter_vision','openrouter_decision','openrouter_warmup')
    or p_request_type is null then raise exception 'unsupported request type'; end if;
  if public.account_is_suspended(p_user_id) then
    return jsonb_build_object('allowed',false,'reason','suspended','plan','{}'::jsonb);
  end if;
  select * into p from public.check_usage_limit_v2(p_user_id);
  if not found then raise exception 'plan unavailable'; end if;
  v_plan:=to_jsonb(p);
  if not p.allowed then return jsonb_build_object('allowed',false,'reason','credits','plan',v_plan); end if;
  if not p.is_verified then return jsonb_build_object('allowed',false,'reason','verification','plan',v_plan); end if;
  if p.plan_id='free' then
    v_free:=public.admit_free_usage(p_user_id,left(coalesce(p_device_id,''),200));
    if v_free is not null then return jsonb_build_object('allowed',false,'reason','free','free_reason',v_free,'plan',v_plan); end if;
  end if;
  if p_request_type='openrouter_vision' then
    if coalesce(p.vision_tier,'none')='none' then
      return jsonb_build_object('allowed',false,'reason','vision','plan',v_plan);
    end if;
    select sp.monthly_capture_limit into v_capture_limit from public.subscription_plans sp where sp.id=p.plan_id;
    if coalesce(v_capture_limit,-1)>=0 then
      -- Serialise concurrent captures so two parallel requests cannot both
      -- take the last one.
      perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,0));
      select e.period_start into v_window_start from public.billing_entitlement(p_user_id) e;
      select count(*) into v_captures from public.usage_logs l
        where l.user_id=p_user_id and l.request_type='openrouter_vision'
          and l.created_at>=coalesce(v_window_start,date_trunc('month',now()));
      if v_captures>=v_capture_limit then
        return jsonb_build_object('allowed',false,'reason','capture_limit','plan',v_plan,'capture_limit',v_capture_limit);
      end if;
    end if;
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

create or replace function public.start_admitted_stream_usage_lease(p_user_id uuid, p_device_id text, p_model text, p_lane_count integer, p_lane text)
 returns table(refusal text, allowed boolean, lease_id uuid, reserved_credits double precision, expires_at timestamp with time zone, credits_used double precision, credit_limit integer)
 language plpgsql
 security definer
 set search_path to 'public', 'pg_temp'
as $function$
declare
  v_refusal text;
begin
  if public.account_is_suspended(p_user_id) then
    return query select 'suspended'::text, false, null::uuid, null::double precision,
      null::timestamp with time zone, null::double precision, null::integer;
    return;
  end if;

  v_refusal := public.admit_free_usage(p_user_id, left(coalesce(p_device_id, ''), 200));
  if v_refusal is not null then
    return query select v_refusal, false, null::uuid, null::double precision,
      null::timestamp with time zone, null::double precision, null::integer;
    return;
  end if;

  return query
    select null::text, l.allowed, l.lease_id, l.reserved_credits, l.expires_at,
           l.credits_used, l.credit_limit
    from public.start_deepgram_stream_usage_lease(p_user_id, p_model, p_lane_count, p_lane) l;
end;
$function$;

commit;

-- 2. Table grants nobody needs.
--
-- Plans, credit packs and subscriptions are written by SECURITY DEFINER admin
-- functions and by service-role edge functions only; the row policies already
-- refuse everyone else, so the grants were a second lock left open. Staff
-- editing promo codes writes the table directly from the admin pages, so
-- promo_codes keeps its (admin-only by policy) write grants.
begin;

revoke insert, update, delete on public.credit_packs, public.subscription_plans, public.user_subscriptions
  from anon, authenticated;
revoke select on public.auto_top_up_settings from anon;
revoke truncate, references, trigger on all tables in schema public from anon, authenticated;
alter default privileges in schema public revoke truncate, references, trigger on tables from anon, authenticated;

commit;
