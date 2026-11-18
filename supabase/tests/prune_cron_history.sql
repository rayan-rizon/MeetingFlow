-- Run after 20261118160000_prune_stale_cron_runs.sql. Synthetic rows are rolled back.
-- pg_cron leaves a run with end_time NULL when the server restarts mid-run (status
-- 'connecting' or 'failed'/'server restarted'). The old nightly prune only matched
-- end_time < cutoff, so those rows lived forever.
begin;
do $$
declare r jsonb; r2 jsonb;
begin
  insert into cron.job_run_details(jobid, runid, status, return_message, start_time, end_time) values
    (6, 9000001, 'succeeded',  null,               now() - interval '8 days',    now() - interval '8 days'),     -- A old finished: delete
    (6, 9000002, 'succeeded',  null,               now() - interval '1 day',     now() - interval '1 day'),      -- B recent finished: keep
    (6, 9000003, 'connecting', null,               null,                         null),                          -- C abandoned, never connected: delete
    (6, 9000004, 'failed',     'server restarted', now() - interval '20 days',   null),                          -- D abandoned by restart: delete
    (6, 9000005, 'running',    null,               now() - interval '30 minutes', null),                         -- G started 30 min ago: keep
    (6, 9000100, 'succeeded',  null,               now() - interval '2 hours',   now() - interval '2 hours'),    -- W watermark: finished >1h ago
    (6, 9000200, 'running',    null,               now(),                        null),                          -- E in flight now: keep
    (6, 9000201, 'connecting', null,               null,                         null);                          -- F launching now (newer than watermark): keep

  r := public.prune_cron_history();

  if exists (select 1 from cron.job_run_details where runid = 9000001) then raise exception 'A: old finished run kept'; end if;
  if not exists (select 1 from cron.job_run_details where runid = 9000002) then raise exception 'B: recent finished run deleted'; end if;
  if exists (select 1 from cron.job_run_details where runid = 9000003) then raise exception 'C: abandoned connecting run kept'; end if;
  if exists (select 1 from cron.job_run_details where runid = 9000004) then raise exception 'D: run killed by server restart kept'; end if;
  if not exists (select 1 from cron.job_run_details where runid = 9000005) then raise exception 'G: run started 30 min ago deleted'; end if;
  if not exists (select 1 from cron.job_run_details where runid = 9000100) then raise exception 'W: recent finished run deleted'; end if;
  if not exists (select 1 from cron.job_run_details where runid = 9000200) then raise exception 'E: in-flight run deleted'; end if;
  if not exists (select 1 from cron.job_run_details where runid = 9000201) then raise exception 'F: launching run deleted'; end if;
  if (r->>'finished_deleted')::int < 1 or (r->>'abandoned_deleted')::int < 2 then raise exception 'Counts wrong: %', r; end if;

  r2 := public.prune_cron_history();
  if (r2->>'finished_deleted')::int <> 0 or (r2->>'abandoned_deleted')::int <> 0 then raise exception 'Not idempotent: %', r2; end if;

  if has_function_privilege('anon', 'public.prune_cron_history(interval)', 'execute')
     or has_function_privilege('authenticated', 'public.prune_cron_history(interval)', 'execute') then
    raise exception 'Cron pruning is callable by app users';
  end if;

  raise notice 'prune_cron_history OK: %', r;
end $$;
rollback;
