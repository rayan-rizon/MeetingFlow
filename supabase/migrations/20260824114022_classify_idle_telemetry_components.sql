-- Health events are emitted only when a provider request or webhook happens;
-- they are not heartbeats. An empty 24-hour window therefore says that a
-- component was idle, not that it is unavailable. Keep real provider errors
-- and sub-95% success rates actionable, but report absent traffic neutrally.
create or replace function public.admin_system_health()
returns table (
  component text,
  provider text,
  status text,
  success_rate numeric,
  p95_latency_ms integer,
  last_checked_at timestamptz,
  last_error_code text
)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with expected(component, provider) as (values
    ('database','Supabase'), ('ai-proxy','AI providers'), ('nova-stt','OpenRouter'),
    ('flux-relay','Deepgram'), ('vision','OpenAI'), ('stripe-webhook','Stripe')
  ), stats as (
    select
      e.component,
      max(e.provider) provider,
      count(*) events,
      count(*) filter (where e.status = 'ok') ok_events,
      percentile_disc(.95) within group (order by e.latency_ms)
        filter (where e.latency_ms is not null)::integer p95,
      max(e.created_at) checked_at,
      (array_agg(e.error_code order by e.created_at desc)
        filter (where e.error_code is not null))[1] error_code
    from public.provider_health_events e
    where e.created_at >= now() - interval '24 hours'
    group by e.component
  )
  select
    x.component,
    coalesce(s.provider, x.provider),
    case
      when x.component = 'database' then 'ok'
      when s.events is null then 'idle'
      when s.ok_events::numeric / greatest(s.events, 1) >= .95 then 'ok'
      else 'degraded'
    end,
    case
      when x.component = 'database' then 100::numeric
      when s.events is null then 0::numeric
      else round(100 * s.ok_events::numeric / greatest(s.events, 1), 1)
    end,
    s.p95,
    coalesce(s.checked_at, case when x.component = 'database' then now() end),
    s.error_code
  from expected x
  left join stats s using (component)
  order by x.component;
end;
$$;

revoke all on function public.admin_system_health() from public, anon;
grant execute on function public.admin_system_health() to authenticated, service_role;
