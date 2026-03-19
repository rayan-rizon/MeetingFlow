-- ============================================================
-- Migration: fix_usage_limit_rpc
-- Date: 2026-03-19
-- Fix: PostgreSQL 42702 "column reference max_rpm is ambiguous"
--      in check_usage_limit_v2 — table-qualify all column refs.
-- ============================================================

CREATE OR REPLACE FUNCTION public.check_usage_limit_v2(p_user_id uuid)
RETURNS TABLE (
    allowed          boolean,
    plan_id          text,
    max_rpm          integer,
    allowed_models   jsonb,
    credits_used     double precision,
    credit_limit     integer
)
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_plan_id            text := 'free';
    v_period_start       timestamp with time zone;
    v_credits_used       double precision := 0;
    v_credit_limit       integer := 100;
    v_max_rpm            integer := 8;
    v_allowed_models     jsonb := '["gemini-2.5-flash-lite"]'::jsonb;
    v_is_allowed         boolean;
BEGIN
    -- 1. Get active subscription plan for user
    SELECT
        us.plan_id,
        us.current_period_start
    INTO
        v_plan_id,
        v_period_start
    FROM public.user_subscriptions us
    WHERE us.user_id = p_user_id
      AND us.status IN ('active', 'trialing')
    ORDER BY us.created_at DESC
    LIMIT 1;

    -- Default to free plan / current month if no active subscription
    IF v_plan_id IS NULL THEN
        v_plan_id    := 'free';
        v_period_start := date_trunc('month', now());
    END IF;

    -- 2. Look up plan limits (fully table-qualified to avoid 42702)
    SELECT
        sp.max_rpm,
        sp.allowed_models::jsonb,
        sp.credit_limit
    INTO
        v_max_rpm,
        v_allowed_models,
        v_credit_limit
    FROM public.subscription_plans sp
    WHERE sp.id = v_plan_id
    LIMIT 1;

    -- Fallback defaults if plan row not found
    IF NOT FOUND THEN
        v_max_rpm        := 8;
        v_allowed_models := '["gemini-2.5-flash-lite"]'::jsonb;
        v_credit_limit   := 100;
    END IF;

    -- 3. Sum credit usage for this billing period
    SELECT COALESCE(SUM(us_agg.total_credits), 0)
    INTO v_credits_used
    FROM public.usage_summaries us_agg
    WHERE us_agg.user_id = p_user_id
      AND us_agg.period_start >= v_period_start;

    -- 4. Determine if allowed (-1 = unlimited)
    IF v_credit_limit < 0 THEN
        v_is_allowed := true;
    ELSE
        v_is_allowed := v_credits_used < v_credit_limit;
    END IF;

    -- 5. Return result set
    RETURN QUERY SELECT
        v_is_allowed,
        v_plan_id,
        v_max_rpm,
        v_allowed_models,
        v_credits_used,
        v_credit_limit;
END;
$$;

-- Grant execute permissions
GRANT EXECUTE ON FUNCTION public.check_usage_limit_v2(uuid) TO anon, authenticated, service_role;

-- Verify by calling with a dummy UUID (returns free plan defaults)
-- SELECT * FROM check_usage_limit_v2('00000000-0000-0000-0000-000000000001'::uuid);
