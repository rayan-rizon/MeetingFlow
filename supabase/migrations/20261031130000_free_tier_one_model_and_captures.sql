-- Free tier: one answer model (GPT-6 Luna, plus the hidden fallback the apps
-- retry on) and five screen captures a month. Paid plans are unchanged; Claude
-- Sonnet 5.5 stays on Premium (`unlimited`) only.
--
-- `monthly_capture_limit` caps `openrouter_vision` requests inside the plan's
-- monthly window on top of `vision_tier`: -1 means no cap, 0 or more is the cap.
-- Free moves from vision_tier 'none' to 'basic' so the apps enable the capture
-- controls; the cap is what keeps it to five.

alter table public.subscription_plans
  add column if not exists monthly_capture_limit integer not null default -1;

alter table public.subscription_plans
  drop constraint if exists subscription_plans_monthly_capture_limit_check;
alter table public.subscription_plans
  add constraint subscription_plans_monthly_capture_limit_check
  check (monthly_capture_limit >= -1);

update public.subscription_plans
set allowed_models = array['openai/gpt-6-luna', 'deepseek/deepseek-v4-flash-0731']::text[],
    vision_tier = 'basic',
    monthly_capture_limit = 5
where id = 'free';

update public.subscription_plans
set monthly_capture_limit = -1
where id <> 'free';

create index if not exists usage_logs_user_type_created_idx
  on public.usage_logs (user_id, request_type, created_at desc);

create or replace function public.admit_ai_request(p_user_id uuid, p_request_type text, p_priority text, p_profile_id uuid, p_device_id text, p_capability text)
returns jsonb language plpgsql security definer set search_path to 'public', 'pg_temp' as $function$
declare
  p record; b record; v_free text; v_plan jsonb; v_budget jsonb;
  v_capture_limit integer; v_window_start timestamptz; v_captures integer;
begin
  if p_request_type not in ('openrouter_stt','openrouter_generate','openrouter_stream','openrouter_vision','openrouter_decision','openrouter_warmup')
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
