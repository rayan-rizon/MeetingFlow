-- Additive rollout: old clients and streaming leases keep their existing RPCs.
begin;

create or replace function public.get_my_usage_dashboard(p_since timestamptz, p_until timestamptz)
returns jsonb language plpgsql stable security definer set search_path = public, pg_temp as $$
declare v_user uuid := auth.uid(); v_result jsonb;
begin
  if v_user is null then raise exception 'not authenticated' using errcode='42501'; end if;
  if p_since is null or p_until is null or p_until < p_since or p_until-p_since > interval '90 days' then
    raise exception 'invalid usage window' using errcode='22023';
  end if;
  -- Explicit ownership is required even for staff. One statement/snapshot;
  -- never transfer an unbounded raw history through PostgREST or the Worker.
  with window_logs as materialized (
    select id,request_type,credit_cost,duration_seconds,tokens_in,tokens_out,created_at
    from public.usage_logs where user_id=v_user and created_at>=p_since and created_at<=p_until
  ), daily as (
    select (created_at at time zone 'UTC')::date as day,request_type,count(*) requests,
      coalesce(sum(credit_cost),0) credits,coalesce(sum(duration_seconds),0) duration_seconds,
      coalesce(sum(tokens_out),0) tokens_out,max(created_at) last_at
    from window_logs group by 1,2
  ), latest as (select * from window_logs order by created_at desc,id desc limit 12)
  select jsonb_build_object('groups',coalesce((select jsonb_agg(to_jsonb(d) order by day,request_type) from daily d),'[]'::jsonb),
    'latest',coalesce((select jsonb_agg(to_jsonb(l) order by created_at desc,id desc) from latest l),'[]'::jsonb)) into v_result;
  return v_result;
end $$;
revoke all on function public.get_my_usage_dashboard(timestamptz,timestamptz) from public,anon;
grant execute on function public.get_my_usage_dashboard(timestamptz,timestamptz) to authenticated;

-- Admission stays before paid work; reservation stays after input moderation.
-- Reuse the existing policy functions so plan/grace/overdraft and priority
-- semantics remain identical. No provider call occurs inside a transaction.
create or replace function public.admit_ai_request(p_user_id uuid,p_request_type text,
  p_priority text,p_profile_id uuid,p_device_id text,p_capability text)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare p record; b record; v_free text; v_plan jsonb; v_budget jsonb;
begin
  if p_request_type not in ('openai_stt','openrouter_stt','openrouter_generate','openrouter_stream','openrouter_vision','openrouter_decision','openrouter_warmup')
    or p_request_type is null then raise exception 'unsupported request type'; end if;
  select * into p from public.check_usage_limit_v2(p_user_id);
  if not found then raise exception 'plan unavailable'; end if;
  v_plan:=to_jsonb(p);
  if not p.allowed then return jsonb_build_object('allowed',false,'reason','credits','plan',v_plan); end if;
  if not p.is_verified then return jsonb_build_object('allowed',false,'reason','verification','plan',v_plan); end if;
  if p.plan_id='free' then
    v_free:=public.admit_free_usage(p_user_id,left(coalesce(p_device_id,''),200));
    if v_free is not null then return jsonb_build_object('allowed',false,'reason','free','free_reason',v_free,'plan',v_plan); end if;
  end if;
  if p_request_type='openrouter_vision' and coalesce(p.vision_tier,'none')='none' then
    return jsonb_build_object('allowed',false,'reason','vision','plan',v_plan);
  end if;
  if p_capability='meeting_insights' and p.plan_id not in ('pro','unlimited') then
    return jsonb_build_object('allowed',false,'reason','insights','plan',v_plan);
  end if;
  if p_request_type not in ('openai_stt','openrouter_stt') then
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
end $$;
revoke all on function public.admit_ai_request(uuid,text,text,uuid,text,text) from public,anon,authenticated;
grant execute on function public.admit_ai_request(uuid,text,text,uuid,text,text) to service_role;

create table public.ai_usage_reservations (
  request_id uuid primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  request_type text not null,
  model text not null,
  period_start timestamptz not null,
  credit_limit integer not null,
  reserved_credits double precision not null check(reserved_credits>0 and reserved_credits<'Infinity'::float8),
  state text not null default 'reserved' check(state in ('reserved','dispatched','ready','settled','refunded','unknown')),
  outcome text check(outcome in ('settled','refunded','unknown')),
  measured_credits double precision,
  tokens_in bigint not null default 0,
  tokens_out bigint not null default 0,
  duration_seconds double precision not null default 0,
  created_at timestamptz not null default now(),
  dispatched_at timestamptz,
  completed_at timestamptz,
  next_attempt_at timestamptz not null default now(),
  attempts integer not null default 0,
  last_error text
);
alter table public.ai_usage_reservations enable row level security;
revoke all on public.ai_usage_reservations from public,anon,authenticated;
grant all on public.ai_usage_reservations to service_role;
create index ai_usage_reservations_user_created_idx on public.ai_usage_reservations(user_id,created_at desc);
create index ai_usage_reservations_pending_idx on public.ai_usage_reservations(next_attempt_at)
  where state in ('reserved','dispatched','ready');

create or replace function public.reserve_ai_usage(p_request_id uuid,p_user_id uuid,p_request_type text,p_model text,p_credits double precision)
returns table(allowed boolean,credits_used double precision,credit_limit integer,plan_id text)
language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.ai_usage_reservations; e record; a record;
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
  select * into a from public.reserve_usage_credits_v2(p_user_id,p_credits);
  if a.allowed then
    insert into public.ai_usage_reservations(request_id,user_id,request_type,model,period_start,credit_limit,reserved_credits,next_attempt_at)
      values(p_request_id,p_user_id,p_request_type,p_model,e.period_start,e.credit_limit,p_credits,now()+interval '15 minutes');
  end if;
  return query select a.allowed,a.credits_used,a.credit_limit,a.plan_id;
end $$;

create or replace function public.dispatch_ai_usage(p_request_id uuid,p_user_id uuid)
returns boolean language plpgsql security definer set search_path=public,pg_temp as $$
begin
  update public.ai_usage_reservations set state='dispatched',dispatched_at=now(),next_attempt_at=now()+interval '15 minutes'
    where request_id=p_request_id and user_id=p_user_id and state='reserved';
  return found;
end $$;

-- Internal settlement primitive; caller must have persisted the provider result.
-- The original billing period owns the hold, even across a month/plan boundary.
create or replace function public.finalize_ai_usage(p_request_id uuid)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.ai_usage_reservations; v_delta float8; v_used float8; v_overdraft float8;
  v_pack float8; v_over float8:=0; v_pack_change float8:=0; v_over_change float8:=0;
begin
  select * into r from public.ai_usage_reservations where request_id=p_request_id for update;
  if not found or r.state<>'ready' then return; end if;
  select s.total_credits,s.overdraft_credits into strict v_used,v_overdraft from public.usage_summaries s
    where s.user_id=r.user_id and s.period_start=r.period_start for update;
  select b.available_credits into strict v_pack from public.credit_pack_balances b where b.user_id=r.user_id for update;
  v_delta:=r.measured_credits-r.reserved_credits;
  if v_delta<0 then
    if r.credit_limit>=0 then
      v_over:=least(-v_delta,greatest(0,v_used-r.credit_limit));
      v_over_change:=-least(v_over,v_overdraft);
      v_pack_change:=v_over+v_over_change;
    end if;
  elsif v_delta>0 and r.credit_limit>=0 then
    v_over:=greatest(0,v_used+v_delta-r.credit_limit)-greatest(0,v_used-r.credit_limit);
    v_pack_change:=-least(v_over,v_pack);
    v_over_change:=v_over+v_pack_change;
  end if;
  if v_delta<>0 then
    update public.usage_summaries set total_credits=greatest(0,total_credits+v_delta),
      overdraft_credits=greatest(0,overdraft_credits+v_over_change),updated_at=now()
      where user_id=r.user_id and period_start=r.period_start;
    if v_pack_change<>0 then
      update public.credit_pack_balances set available_credits=available_credits+v_pack_change,updated_at=now() where user_id=r.user_id;
    end if;
  end if;
  if r.outcome<>'refunded' then
    insert into public.usage_logs(user_id,request_type,ai_model,tokens_in,tokens_out,duration_seconds,credit_cost,idempotency_key,created_at)
      values(r.user_id,r.request_type,r.model,r.tokens_in,r.tokens_out,r.duration_seconds,r.measured_credits,r.request_id,r.created_at);
    update public.usage_summaries set total_minutes=total_minutes+r.duration_seconds/60.0,
      total_requests=total_requests+1,total_tokens_in=total_tokens_in+r.tokens_in,total_tokens_out=total_tokens_out+r.tokens_out,
      updated_at=now() where user_id=r.user_id and period_start=r.period_start;
  end if;
  update public.ai_usage_reservations set state=r.outcome,completed_at=now(),last_error=null where request_id=r.request_id;
end $$;

-- Persist the result OUTSIDE the settlement savepoint. A failed settlement
-- leaves a ready job which cron can replay, including after process termination.
create or replace function public.complete_ai_usage(p_request_id uuid,p_user_id uuid,p_outcome text,p_model text,
  p_credits double precision,p_tokens_in bigint,p_tokens_out bigint,p_duration_seconds double precision)
returns jsonb language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.ai_usage_reservations;
begin
  if p_outcome is null or p_outcome not in ('settled','refunded','unknown') or p_credits is null
    or p_credits<0 or p_credits>='Infinity'::float8 or p_duration_seconds is null
    or p_duration_seconds<0 or p_duration_seconds>='Infinity'::float8 or p_tokens_in<0 or p_tokens_out<0 then raise exception 'invalid usage result'; end if;
  select * into r from public.ai_usage_reservations where request_id=p_request_id and user_id=p_user_id for update;
  if not found then raise exception 'reservation not found'; end if;
  if r.state in ('reserved','dispatched') then
    if p_outcome<>'refunded' and r.state<>'dispatched' then raise exception 'request not dispatched'; end if;
    update public.ai_usage_reservations set state='ready',outcome=p_outcome,
      model=coalesce(nullif(p_model,''),model),measured_credits=case when p_outcome='refunded' then 0 when p_outcome='unknown' then reserved_credits else greatest(0.1,p_credits) end,
      tokens_in=coalesce(p_tokens_in,0),tokens_out=coalesce(p_tokens_out,0),duration_seconds=p_duration_seconds,next_attempt_at=now()
      where request_id=p_request_id;
  end if;
  begin
    perform public.finalize_ai_usage(p_request_id);
  exception when others then
    update public.ai_usage_reservations set attempts=attempts+1,last_error=left(sqlstate||':'||sqlerrm,300),next_attempt_at=now()+interval '1 minute'
      where request_id=p_request_id;
  end;
  select * into r from public.ai_usage_reservations where request_id=p_request_id;
  return jsonb_build_object('pending',r.state='ready','state',r.state,'credits',r.measured_credits);
end $$;

create or replace function public.reconcile_ai_usage(p_limit integer default 100)
returns integer language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.ai_usage_reservations; v_count integer:=0;
begin
  for r in select * from public.ai_usage_reservations where state in ('reserved','dispatched','ready') and next_attempt_at<=now()
    order by next_attempt_at for update skip locked limit least(greatest(p_limit,1),500)
  loop
    -- No dispatch checkpoint: safely refund. Ambiguous dispatch: keep/log the
    -- conservative hold, never invent zero provider cost or repeat generation.
    perform public.complete_ai_usage(r.request_id,r.user_id,
      case when r.state='reserved' then 'refunded' when r.state='dispatched' then 'unknown' else r.outcome end,
      r.model,coalesce(r.measured_credits,r.reserved_credits),r.tokens_in,r.tokens_out,r.duration_seconds);
    v_count:=v_count+1;
  end loop;
  return v_count;
end $$;

revoke all on function public.reserve_ai_usage(uuid,uuid,text,text,float8),public.dispatch_ai_usage(uuid,uuid),
  public.finalize_ai_usage(uuid),public.complete_ai_usage(uuid,uuid,text,text,float8,bigint,bigint,float8),public.reconcile_ai_usage(integer)
  from public,anon,authenticated;
grant execute on function public.reserve_ai_usage(uuid,uuid,text,text,float8),public.dispatch_ai_usage(uuid,uuid),
  public.finalize_ai_usage(uuid),public.complete_ai_usage(uuid,uuid,text,text,float8,bigint,bigint,float8),public.reconcile_ai_usage(integer) to service_role;

do $$ begin
  if exists(select 1 from pg_extension where extname='pg_cron') then
    perform cron.schedule('meeting-flow-reconcile-ai-usage','* * * * *','select public.reconcile_ai_usage(100);');
  end if;
end $$;
commit;
