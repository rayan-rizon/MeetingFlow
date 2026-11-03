-- Shared admission protects macOS, Windows and direct API callers.
begin;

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
  if p_request_type not in ('openrouter_stt','openrouter_generate','openrouter_stream','openrouter_vision','openrouter_decision','openrouter_warmup','openrouter_embed_query','openrouter_embed_document')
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
    if p_request_type not in ('openrouter_embed_query','openrouter_embed_document') then
      insert into public.saved_profile_slots(user_id,profile_id)
        values(p_user_id,coalesce(p_profile_id,'00000000-0000-0000-0000-000000000000'::uuid)) on conflict do nothing;
    end if;
  end if;
  return jsonb_build_object('allowed',true,'plan',v_plan,'budget',v_budget);
end $function$;

create or replace function public.reserve_ai_usage(p_request_id uuid,p_user_id uuid,p_request_type text,p_model text,p_credits double precision)
returns table(allowed boolean,credits_used double precision,credit_limit integer,plan_id text)
language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.ai_usage_reservations; e record; a record; v_capture_limit integer; v_captures bigint;
begin
  if p_request_id is null or p_credits is null or p_credits<=0 or p_credits>='Infinity'::float8 then raise exception 'invalid reservation'; end if;
  perform pg_advisory_xact_lock(hashtextextended('ai-request:'||p_request_id::text,0));
  select * into r from public.ai_usage_reservations where request_id=p_request_id;
  if found then
    if r.user_id<>p_user_id or r.request_type<>p_request_type or r.model<>p_model or r.reserved_credits<>p_credits then raise exception 'reservation conflict'; end if;
    select * into e from public.billing_entitlement(p_user_id);
    return query select r.state='reserved',coalesce((select s.total_credits from public.usage_summaries s where s.user_id=p_user_id and s.period_start=r.period_start),0),r.credit_limit,e.plan_id;
    return;
  end if;
  select * into e from public.billing_entitlement(p_user_id);
  if p_request_type='openrouter_vision' then
    -- The hold itself claims the slot. Admission's earlier count cannot see
    -- provider work that has not yet produced a usage log.
    perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,0));
    select sp.monthly_capture_limit into v_capture_limit from public.subscription_plans sp where sp.id=e.plan_id;
    if coalesce(v_capture_limit,-1)>=0 then
      select count(*) into v_captures from (
        select l.idempotency_key from public.usage_logs l
          where l.user_id=p_user_id and l.request_type='openrouter_vision' and l.created_at>=e.period_start
        union all
        select h.request_id from public.ai_usage_reservations h
          where h.user_id=p_user_id and h.request_type='openrouter_vision' and h.period_start=e.period_start
            and h.state in ('reserved','dispatched','ready')
      ) captures;
      if v_captures>=v_capture_limit then
        raise exception 'Monthly screen capture limit reached' using errcode='P0005';
      end if;
    end if;
  end if;
  select * into a from public.reserve_usage_credits_v2(p_user_id,p_credits);
  if a.allowed then
    insert into public.ai_usage_reservations(request_id,user_id,request_type,model,period_start,credit_limit,reserved_credits,next_attempt_at)
      values(p_request_id,p_user_id,p_request_type,p_model,e.period_start,e.credit_limit,p_credits,now()+interval '15 minutes');
  end if;
  return query select a.allowed,a.credits_used,a.credit_limit,a.plan_id;
end $$;

create or replace function public.has_recent_authentication()
returns boolean language sql stable security invoker set search_path=public,pg_temp as $$
  select exists (
    select 1 from jsonb_array_elements(
      case when jsonb_typeof(auth.jwt()->'amr')='array' then auth.jwt()->'amr' else '[]'::jsonb end
    ) entry
    where entry->>'method' in ('password','oauth','otp','totp','sso/saml','webauthn','passkey')
      and jsonb_typeof(entry->'timestamp')='number'
      and (entry->>'timestamp')::numeric between extract(epoch from now())-900 and extract(epoch from now())
  );
$$;
revoke all on function public.has_recent_authentication() from public,anon;
grant execute on function public.has_recent_authentication() to authenticated,service_role;

create or replace function public.delete_own_account()
returns void
language plpgsql
security definer
set search_path = public, pg_catalog, auth
as $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;

  if not public.has_recent_authentication() then
    raise exception 'recent authentication required' using errcode = 'PT403';
  end if;

  if public.is_admin(v_user) then
    raise exception 'remove your admin role before deleting this account'
      using errcode = '42501';
  end if;

  if exists (
    select 1 from public.user_subscriptions us
    where us.user_id = v_user
      and us.plan_id <> 'free'
      and us.stripe_subscription_id is not null
      and us.status in ('active', 'trialing', 'past_due', 'unpaid')
      and not coalesce(us.cancel_at_period_end, false)
  ) then
    raise exception 'cancel your subscription before deleting this account'
      using errcode = 'P0004';
  end if;

  delete from auth.users where id = v_user;
end;
$$;

commit;
