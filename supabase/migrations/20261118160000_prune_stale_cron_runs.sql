-- Prune cron run history, including runs abandoned by a server restart.
--
-- When Postgres restarts while pg_cron is mid-run (compute change, maintenance),
-- pg_cron never writes the final status. The row stays with end_time NULL and
-- status 'connecting' or 'failed' / 'server restarted' forever. The nightly prune
-- matched only `end_time < cutoff`, so 24 such rows (back to 18 Oct) survived.
-- They block nothing (cron.max_running_jobs counts live workers, not rows) but
-- they never leave and they hide real failures in monitoring.
--
-- A run is abandoned when it has no end_time, started (or has no start) more than
-- an hour ago, and a newer run has already finished more than an hour ago. Jobs
-- here take milliseconds up to a 240 s HTTP timeout, so nothing legitimate is
-- still running after an hour.

create or replace function public.prune_cron_history(retention interval default interval '7 days')
returns jsonb
language plpgsql
set search_path = ''
as $$
declare
  finished_n integer;
  abandoned_n integer;
  watermark bigint;
begin
  delete from cron.job_run_details where end_time < now() - retention;
  get diagnostics finished_n = row_count;

  select max(runid) into watermark
  from cron.job_run_details
  where end_time is not null and end_time < now() - interval '1 hour';

  if watermark is null then
    abandoned_n := 0;
  else
    delete from cron.job_run_details
    where end_time is null
      and runid < watermark
      and (start_time is null or start_time < now() - interval '1 hour');
    get diagnostics abandoned_n = row_count;
  end if;

  return jsonb_build_object('finished_deleted', finished_n, 'abandoned_deleted', abandoned_n);
end $$;

revoke all on function public.prune_cron_history(interval) from public, anon, authenticated;

do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    perform cron.schedule('meeting-flow-prune-cron-history', '47 3 * * *',
      $job$select public.prune_cron_history()$job$);
  end if;
end $$;
