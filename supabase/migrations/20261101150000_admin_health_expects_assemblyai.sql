-- A silent AssemblyAI lane was absent from the health table rather than shown
-- idle: admin_system_health seeds the providers it expects under flux-relay,
-- and AssemblyAI (a live engine since 20261101130000) was not among them.
-- Only the expected list changes.

create or replace function public.admin_system_health()
 returns table(component text, provider text, status text, success_rate numeric, p95_latency_ms integer, last_checked_at timestamp with time zone, last_error_code text)
 language plpgsql
 stable security definer
 set search_path to 'public', 'pg_catalog'
as $function$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  return query
  with expected(component, provider) as (values
    ('database','Supabase'), ('ai-proxy','OpenRouter'), ('nova-stt','OpenRouter'),
    ('flux-relay','Deepgram'), ('flux-relay','Soniox'), ('flux-relay','AssemblyAI'), ('vision','OpenAI'),
    ('stripe-webhook','Stripe')
  ), stats as (
    select
      e.component as comp,
      e.provider as prov,
      count(*) as events,
      count(*) filter (where e.status = 'ok') as ok_events,
      percentile_disc(.95) within group (order by e.latency_ms)
        filter (where e.latency_ms is not null)::integer as p95,
      max(e.created_at) as checked_at,
      (array_agg(e.error_code order by e.created_at desc)
        filter (where e.error_code is not null))[1] as error_code,
      (array_agg(e.status order by e.created_at desc))[1] as latest_status,
      (array_agg(e.error_code order by e.created_at desc))[1] as latest_code
    from public.provider_health_events e
    where e.created_at >= now() - interval '24 hours'
    group by e.component, e.provider
  )
  select
    s.comp, s.prov,
    case
      -- An account that is out of credit or has lost its key stays down until
      -- a request succeeds, however good the day's average looks.
      when s.latest_status = 'error'
        and s.latest_code in ('PROVIDER_OUT_OF_CREDIT', 'PROVIDER_AUTH_FAILED') then 'down'
      when s.ok_events::numeric / greatest(s.events, 1) >= .95 then 'ok'
      else 'degraded'
    end::text,
    round(100 * s.ok_events::numeric / greatest(s.events, 1), 1),
    s.p95, s.checked_at, s.error_code
  from stats s

  union all

  select
    x.component, x.provider,
    (case when x.component = 'database' then 'ok' else 'idle' end)::text,
    (case when x.component = 'database' then 100 else 0 end)::numeric,
    null::integer,
    case when x.component = 'database' then now() end,
    null::text
  from expected x
  where not exists (
    select 1 from stats s2 where s2.comp = x.component and s2.prov = x.provider
  )

  order by 1, 2;
end;
$function$;
