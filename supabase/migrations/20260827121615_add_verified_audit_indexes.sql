-- Match the two read patterns verified in the application and production plans.
-- The payment-intent index proposed by the audit is intentionally omitted:
-- no repository query filters credit_pack_purchases by that column.
create index if not exists credit_pack_purchases_user_created_idx
  on public.credit_pack_purchases (user_id, created_at desc);

create index if not exists usage_logs_request_type_created_idx
  on public.usage_logs (request_type, created_at desc);
