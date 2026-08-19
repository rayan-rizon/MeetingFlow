-- Lifetime economics for one account.
--
-- `generated_at` is here so the account lifespan timeline can position its
-- marks against the same clock that produced first_seen/last_seen; reading the
-- web server's clock instead would put the "today" tick on a different
-- timebase than the marks beside it.
--
-- `admin_user_detail` returns the last few billing periods and the last 15
-- calls, which answers "what is this account doing right now" but never "is
-- this account worth having". This does: total spend against plan price, the
-- lane mix behind that spend, and how long the account has been active.
create or replace function public.admin_user_economics(p_user uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_catalog
as $$
declare
  v_plan_cents integer;
  v_cost       numeric;
  v_result     jsonb;
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select coalesce(p.price_usd_cents, 0)
    into v_plan_cents
  from public.user_subscriptions s
  join public.subscription_plans p on p.id = s.plan_id
  where s.user_id = p_user and s.status in ('active', 'trialing')
  limit 1;

  v_plan_cents := coalesce(v_plan_cents, 0);

  select coalesce(sum(public.usage_log_cost_usd(
      l.request_type, l.ai_model, l.tokens_in, l.tokens_out,
      l.duration_seconds, l.credit_cost
    )), 0)
    into v_cost
  from public.usage_logs l
  where l.user_id = p_user;

  select jsonb_build_object(
    'generated_at', now(),
    'lifetime_cost_usd', round(v_cost, 4),
    'plan_cents', v_plan_cents,
    'requests', (select count(*) from public.usage_logs where user_id = p_user),
    'credits', (
      select round(coalesce(sum(credit_cost), 0)::numeric, 1)
      from public.usage_logs where user_id = p_user
    ),
    -- Audio lanes only: folding model latency into "minutes" would make a
    -- chatty account look like a heavy transcription user.
    'audio_minutes', (
      select round((coalesce(sum(duration_seconds), 0) / 60)::numeric, 1)
      from public.usage_logs
      where user_id = p_user
        and request_type in ('deepgram_flux', 'openrouter_stt', 'openai_stt')
    ),
    'sessions', (select count(*) from public.user_sessions where user_id = p_user),
    'meeting_minutes', (
      select coalesce(sum(duration_minutes), 0)
      from public.user_sessions where user_id = p_user
    ),
    'first_seen', (select min(created_at) from public.usage_logs where user_id = p_user),
    'last_seen', (select max(created_at) from public.usage_logs where user_id = p_user),
    -- Distinct days used, not days since signup: the honest measure of whether
    -- an account has a habit or just one long session.
    'active_days', (
      select count(distinct created_at::date) from public.usage_logs where user_id = p_user
    ),
    'requests_30d', (
      select count(*) from public.usage_logs
      where user_id = p_user and created_at >= now() - interval '30 days'
    ),
    'cost_30d', (
      select round(coalesce(sum(public.usage_log_cost_usd(
        l.request_type, l.ai_model, l.tokens_in, l.tokens_out,
        l.duration_seconds, l.credit_cost
      )), 0), 4)
      from public.usage_logs l
      where l.user_id = p_user and l.created_at >= now() - interval '30 days'
    ),
    'has_context_profile', exists (
      select 1 from public.user_setup_profiles where user_id = p_user
    ),
    'pack_credits', (
      select coalesce(available_credits, 0)
      from public.credit_pack_balances where user_id = p_user
    ),
    'pack_spend_cents', (
      select coalesce(sum(amount_cents), 0)
      from public.credit_pack_purchases where user_id = p_user
    ),
    'lanes', (
      select coalesce(jsonb_agg(lane order by cost desc), '[]'::jsonb)
      from (
        select jsonb_build_object(
          'request_type', l.request_type,
          'requests', count(*),
          'cost_usd', round(sum(public.usage_log_cost_usd(
            l.request_type, l.ai_model, l.tokens_in, l.tokens_out,
            l.duration_seconds, l.credit_cost
          )), 5)
        ) as lane,
        sum(public.usage_log_cost_usd(
          l.request_type, l.ai_model, l.tokens_in, l.tokens_out,
          l.duration_seconds, l.credit_cost
        )) as cost
        from public.usage_logs l
        where l.user_id = p_user
        group by l.request_type
      ) lanes
    )
  ) into v_result;

  return v_result;
end;
$$;

revoke all on function public.admin_user_economics(uuid) from public, anon;
grant execute on function public.admin_user_economics(uuid) to authenticated, service_role;
