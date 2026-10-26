-- Stop background jobs from spending the Disk IO budget.
--
-- Supabase archives WAL with archive_timeout = 120s. Postgres closes and ships
-- a whole 16 MB segment only when something was written in the last two
-- minutes. Two jobs ran every minute and always wrote something:
-- reconcile_ai_usage (its cron.job_run_details row) and the lifecycle email
-- worker (a pg_net request and response row, every minute, even with nothing
-- to send). The database was therefore never quiet for two minutes. It
-- archived 2,474 segments in 82 hours, one every 2 minutes or ~11 GB a day, to
-- carry a few MB of real changes.
--
-- 1. Every frequent job now fires on the same */5 minute, so the writes share
--    one archive window: ~12 segments an hour instead of 30.
-- 2. The lifecycle worker is called only when the outbox has something due.
--    The time-based reminder scan it used to start runs here in SQL instead;
--    it writes nothing unless a reminder is due.
-- 3. cron.job_run_details was never pruned (47k rows, 21 MB since 9 Oct).
--    Run history older than 7 days is deleted nightly.

do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'cron') then
    -- Stuck reservations expire after 15 minutes, so 5-minute recovery is plenty.
    perform cron.schedule('meeting-flow-reconcile-ai-usage', '*/5 * * * *',
      'select public.reconcile_ai_usage(100);');

    perform cron.schedule('meeting-flow-lifecycle-email-worker', '*/5 * * * *', $job$
 select public.queue_due_lifecycle_emails();
 select net.http_post(
  url := 'https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/lifecycle-email-worker',
  headers := jsonb_build_object('Content-Type','application/json','x-worker-secret',
   (select decrypted_secret from vault.decrypted_secrets where name='lifecycle_email_worker_secret')),
  body := '{}'::jsonb, timeout_milliseconds := 240000
 )
 where exists (
  select 1 from public.lifecycle_email_outbox
  where (status = 'pending' and next_attempt_at <= now())
     or (status = 'sending' and leased_at < now() - interval '5 minutes')
 );
$job$);

    perform cron.schedule('meeting-flow-prune-cron-history', '47 3 * * *',
      $job$delete from cron.job_run_details where end_time < now() - interval '7 days'$job$);
  end if;
end $$;
