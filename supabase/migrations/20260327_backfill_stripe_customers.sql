-- ============================================================
-- Migration: backfill_stripe_customers
-- Date: 2026-03-21
-- Description:
--   1. Ensure subscription_plans has correct Stripe price IDs
--      (adds columns if missing, then sets correct values)
--   2. Update plan_id for existing active Stripe subscribers
-- ============================================================

-- ── 1. Ensure annual price ID columns exist (may or may not) ──
ALTER TABLE public.subscription_plans
  ADD COLUMN IF NOT EXISTS stripe_price_id_usd text,
  ADD COLUMN IF NOT EXISTS stripe_price_id_bdt text,
  ADD COLUMN IF NOT EXISTS stripe_price_id_usd_annual text,
  ADD COLUMN IF NOT EXISTS stripe_price_id_bdt_annual text;

-- ── 2. Seed USD monthly prices ─────────────────────────────────
UPDATE public.subscription_plans SET stripe_price_id_usd = 'price_1T82jR87jcnM05LFvwh96Cj8' WHERE id = 'unlimited';
UPDATE public.subscription_plans SET stripe_price_id_usd = 'price_1T82jP87jcnM05LFYLuCGIv9' WHERE id = 'pro';
UPDATE public.subscription_plans SET stripe_price_id_usd = 'price_1T82jO87jcnM05LFzQQPoEb7'  WHERE id = 'starter';

-- ── 3. Seed BDT monthly prices ─────────────────────────────────
UPDATE public.subscription_plans SET stripe_price_id_bdt = 'price_1T82jR87jcnM05LFnGoARCTf' WHERE id = 'unlimited';
UPDATE public.subscription_plans SET stripe_price_id_bdt = 'price_1T82jQ87jcnM05LFkUNH8Hr2' WHERE id = 'pro';
UPDATE public.subscription_plans SET stripe_price_id_bdt = 'price_1T82jP87jcnM05LFEonQI4ot'  WHERE id = 'starter';

-- ── 4. Seed USD annual prices ──────────────────────────────────
UPDATE public.subscription_plans SET stripe_price_id_usd_annual = 'price_1TD2H587jcnM05LFZjtT6SvH' WHERE id = 'unlimited';
UPDATE public.subscription_plans SET stripe_price_id_usd_annual = 'price_1TD2H487jcnM05LFmPQiXmQA' WHERE id = 'pro';
UPDATE public.subscription_plans SET stripe_price_id_usd_annual = 'price_1TD2H487jcnM05LFP2HFYecK' WHERE id = 'starter';

-- ── 5. Seed BDT annual prices ──────────────────────────────────
UPDATE public.subscription_plans SET stripe_price_id_bdt_annual = 'price_1TD2H687jcnM05LFa0Qvt8gN' WHERE id = 'unlimited';
UPDATE public.subscription_plans SET stripe_price_id_bdt_annual = 'price_1TD2H587jcnM05LFM2NTV3Bj' WHERE id = 'pro';
UPDATE public.subscription_plans SET stripe_price_id_bdt_annual = 'price_1TD2H487jcnM05LF81IwsGsK' WHERE id = 'starter';

-- ── 6. Backfill existing active subscribers ────────────────────
-- Premium subscriber: cus_UBovv7fKWL1dZT → sub_1TDRIg87jcnM05LFUMS37Pgh
UPDATE public.user_subscriptions
SET
    plan_id                = 'unlimited',
    status                 = 'active',
    stripe_subscription_id = 'sub_1TDRIg87jcnM05LFUMS37Pgh',
    current_period_start   = '2026-03-17T08:38:54+00:00',
    current_period_end     = '2026-04-17T08:38:54+00:00',
    cancel_at_period_end   = false,
    updated_at             = now()
WHERE stripe_customer_id = 'cus_UBovv7fKWL1dZT';

-- Pro subscriber: cus_U8s16BIGBXXfVt → sub_1TAaKc87jcnM05LFzzlUNblw
UPDATE public.user_subscriptions
SET
    plan_id                = 'pro',
    status                 = 'active',
    stripe_subscription_id = 'sub_1TAaKc87jcnM05LFzzlUNblw',
    current_period_start   = '2026-03-10T12:01:06+00:00',
    current_period_end     = '2026-04-10T12:01:06+00:00',
    cancel_at_period_end   = false,
    updated_at             = now()
WHERE stripe_customer_id = 'cus_U8s16BIGBXXfVt';
