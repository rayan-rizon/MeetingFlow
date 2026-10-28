-- Removes the refund demo data loaded into production on 2026-10-29: nine
-- refund-demo-*@example.com accounts, payments whose ids contain DEMO (one on
-- the admin's own account), their requests, usage, pack lots and device rows.
-- Run before real customers use the refund queue:
--   supabase db query --linked -f "$PWD/supabase/demo/refund-demo-cleanup.sql"
begin;
do $$
declare v_ids uuid[];
begin
  select coalesce(array_agg(id), '{}') into v_ids from auth.users where email like 'refund-demo-%@example.com';
  delete from public.refund_requests where transaction_id like '%DEMO%' or user_id = any(v_ids);
  delete from public.confirmed_purchases where transaction_id like '%DEMO%';
  delete from public.credit_pack_lots where payment_intent_id like 'pi_DEMO%' or user_id = any(v_ids);
  delete from public.usage_logs where user_id = any(v_ids);
  delete from public.free_usage_admissions where user_id = any(v_ids) or device_hash = 'demo-device-mehedi';
  delete from public.lifecycle_email_outbox where user_id = any(v_ids);
  delete from public.user_action_throttle where user_id = any(v_ids);
  delete from auth.users where id = any(v_ids);
end $$;
commit;
