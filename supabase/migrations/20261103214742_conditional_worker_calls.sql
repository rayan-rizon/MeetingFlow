-- Avoid idle pg_net requests while retaining the existing five-minute recovery
-- cadence, credentials, payloads and worker-owned atomic claims. A row committed
-- after this read is picked up on the next tick, as with the existing workers.
-- These predicates must stay aligned with claim_purchase_events() and
-- claim_credit_pack_reconciliation(). Cron run-history writes still occur.
do $$
declare v_job_id bigint;
begin
  select jobid into strict v_job_id from cron.job
    where jobname = 'meeting-flow-purchase-events';
  perform cron.alter_job(v_job_id, command := $job$
    select net.http_post(
      url := 'https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/purchase-event-worker',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-worker-secret',
        (select decrypted_secret from vault.decrypted_secrets where name = 'lifecycle_email_worker_secret')),
      body := '{}'::jsonb, timeout_milliseconds := 120000
    )
    where exists (
      select 1 from public.purchase_event_outbox
      where (status = 'pending' and next_attempt_at <= now())
         or (status = 'sending' and lease_until < now())
    );
  $job$);

  select jobid into strict v_job_id from cron.job
    where jobname = 'meeting-flow-reconcile-credit-packs';
  perform cron.alter_job(v_job_id, command := $job$
    select net.http_post(
      url := 'https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/reconcile-credit-packs',
      headers := jsonb_build_object('Content-Type', 'application/json', 'x-worker-secret',
        (select decrypted_secret from vault.decrypted_secrets where name = 'lifecycle_email_worker_secret')),
      body := '{}'::jsonb, timeout_milliseconds := 120000
    )
    where exists (
      select 1 from public.quick_top_up_attempts a
      where a.next_reconcile_at <= now()
        and (a.state = 'pending' or (a.state = 'succeeded' and not exists (
          select 1 from public.credit_pack_purchases p
          where p.stripe_payment_intent_id = a.payment_intent_id
        )))
    );
  $job$);
end $$;
