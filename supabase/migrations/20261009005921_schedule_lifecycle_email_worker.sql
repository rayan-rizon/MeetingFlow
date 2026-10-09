create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;

-- A dedicated credential is installed in Vault during deployment, never in Git.
-- Cron only sees its name; the decrypted value is resolved at request time.
select cron.schedule('meeting-flow-lifecycle-email-worker','* * * * *', $job$
 select net.http_post(
  url := 'https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/lifecycle-email-worker',
  headers := jsonb_build_object('Content-Type','application/json','x-worker-secret',
   (select decrypted_secret from vault.decrypted_secrets where name='lifecycle_email_worker_secret')),
  body := '{}'::jsonb, timeout_milliseconds := 240000
 );
$job$);
