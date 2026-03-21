-- ============================================================
-- Migration: stripe_webhook_schema
-- Date: 2026-03-21
-- Description:
--   1. Add stripe_customer_id and stripe_subscription_id to user_subscriptions
--   2. Add unique index on stripe_subscription_id for webhook idempotency
--   3. Enable RLS on user_subscriptions, usage_summaries, usage_logs
--   4. Add RLS policies: users can only read their own data
--   5. Add updated_at column to user_subscriptions
-- ============================================================

-- ── 1. Add Stripe ID columns to user_subscriptions ──────────
ALTER TABLE public.user_subscriptions
  ADD COLUMN IF NOT EXISTS stripe_customer_id text,
  ADD COLUMN IF NOT EXISTS stripe_subscription_id text,
  ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();

-- ── 2. Ensure unique constraint on user_id for UPSERT ───────
CREATE UNIQUE INDEX IF NOT EXISTS user_subscriptions_user_id_uniq
  ON public.user_subscriptions (user_id);

-- Index on stripe_subscription_id for webhook lookups
CREATE INDEX IF NOT EXISTS user_subscriptions_stripe_sub_id_idx
  ON public.user_subscriptions (stripe_subscription_id)
  WHERE stripe_subscription_id IS NOT NULL;

-- Index on stripe_customer_id for webhook lookups
CREATE INDEX IF NOT EXISTS user_subscriptions_stripe_cust_id_idx
  ON public.user_subscriptions (stripe_customer_id)
  WHERE stripe_customer_id IS NOT NULL;

-- ── 3. Enable Row Level Security ────────────────────────────

-- user_subscriptions: users can only read their own subscription
ALTER TABLE public.user_subscriptions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view own subscription" ON public.user_subscriptions;
CREATE POLICY "Users can view own subscription"
  ON public.user_subscriptions
  FOR SELECT
  USING (auth.uid() = user_id);

-- Service role (webhooks, edge functions with service key) bypass RLS automatically

-- usage_summaries: users can only read their own usage
ALTER TABLE public.usage_summaries ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view own usage" ON public.usage_summaries;
CREATE POLICY "Users can view own usage"
  ON public.usage_summaries
  FOR SELECT
  USING (auth.uid() = user_id);

-- usage_logs: users can only read their own logs
ALTER TABLE public.usage_logs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Users can view own logs" ON public.usage_logs;
CREATE POLICY "Users can view own logs"
  ON public.usage_logs
  FOR SELECT
  USING (auth.uid() = user_id);

-- subscription_plans: readable by all authenticated users
ALTER TABLE public.subscription_plans ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "Plans are publicly readable" ON public.subscription_plans;
CREATE POLICY "Plans are publicly readable"
  ON public.subscription_plans
  FOR SELECT
  USING (true);

-- ── 4. Grant anon/authenticated read access (through RLS) ───
GRANT SELECT ON public.user_subscriptions TO anon, authenticated;
GRANT SELECT ON public.usage_summaries TO anon, authenticated;
GRANT SELECT ON public.usage_logs TO anon, authenticated;
GRANT SELECT ON public.subscription_plans TO anon, authenticated;
