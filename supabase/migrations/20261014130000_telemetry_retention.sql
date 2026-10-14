-- Telemetry retention (2026-10-14). Two tables grew without bound:
--  * provider_health_events: the lifecycle worker wrote an "ok" row every minute
--    (7,163 of 8,992 rows). The worker now records idle runs at most hourly; this
--    trims the backlog and keeps the table bounded going forward. Error rows are
--    kept far longer because they are the incident history.
--  * lifecycle_email_delivery_events: the shared Resend account posts every
--    product's events to our webhook, so rows with no outbox email are foreign
--    (305 of 305 today). The webhook now drops them; this clears what is stored.
--    Events for our own mail are matched to the outbox within seconds, so three
--    days is far beyond the reconcile window.
begin;

create or replace function public.prune_telemetry()
returns void
language sql
security definer
set search_path = public, pg_temp
as $$
  -- The worker's healthy runs carry no information beyond "it ran"; two days
  -- covers every admin window (24 hours at most).
  delete from public.provider_health_events
  where component = 'lifecycle-email-worker' and status = 'ok'
    and created_at < now() - interval '2 days';

  delete from public.provider_health_events
  where status = 'ok' and created_at < now() - interval '14 days';

  delete from public.provider_health_events
  where created_at < now() - interval '180 days';

  delete from public.lifecycle_email_delivery_events e
  where e.created_at < now() - interval '3 days'
    and not exists (
      select 1 from public.lifecycle_email_outbox o
      where o.resend_email_id = e.email_id
    );

  delete from public.lifecycle_email_delivery_events
  where created_at < now() - interval '180 days';
$$;

revoke all on function public.prune_telemetry() from public, anon, authenticated;
grant execute on function public.prune_telemetry() to service_role;

-- Daily, off-peak, no HTTP involved.
select cron.unschedule('meeting-flow-prune-telemetry')
where exists (select 1 from cron.job where jobname = 'meeting-flow-prune-telemetry');
select cron.schedule('meeting-flow-prune-telemetry', '17 3 * * *',
  $$ select public.prune_telemetry(); $$);

-- Index the prune and the worker's heartbeat lookup.
create index if not exists provider_health_events_component_status_created_idx
  on public.provider_health_events (component, status, created_at desc);

commit;
