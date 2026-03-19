-- ============================================================
-- Migration: fix_usage_limit_rpc_v2
-- Date: 2026-03-19
-- Fix: text[] → jsonb cast error. allowed_models is text[] in the
--      subscription_plans table. Return it as jsonb via array_to_json.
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
    v_allowed_models_arr text[];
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

    -- Default if no active subscription
    IF v_plan_id IS NULL THEN
        v_plan_id      := 'free';
        v_period_start := date_trunc('month', now());
    END IF;

    -- 2. Look up plan limits (table-qualified, text[] → jsonb conversion)
    SELECT
        sp.max_rpm,
        sp.allowed_models,
        sp.credit_limit
    INTO
        v_max_rpm,
        v_allowed_models_arr,
        v_credit_limit
    FROM public.subscription_plans sp
    WHERE sp.id = v_plan_id
    LIMIT 1;

    IF FOUND AND v_allowed_models_arr IS NOT NULL THEN
        -- Convert text[] to jsonb array  
        v_allowed_models := array_to_json(v_allowed_models_arr)::jsonb;
    END IF;

    -- 3. Sum credits used for this billing period
    SELECT COALESCE(SUM(us_agg.total_credits), 0)
    INTO v_credits_used
    FROM public.usage_summaries us_agg
    WHERE us_agg.user_id = p_user_id
      AND us_agg.period_start >= v_period_start;

    -- 4. Determine allowed (-1 = unlimited)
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

GRANT EXECUTE ON FUNCTION public.check_usage_limit_v2(uuid) TO anon, authenticated, service_role;
