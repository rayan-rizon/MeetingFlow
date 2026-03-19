-- ============================================================
-- Migration: backfill_credits_from_minutes
-- Date: 2026-03-19
-- Description:
--   1. Backfill total_credits in usage_summaries from historical total_minutes
--      (using 5 credits/min as the average rate)
--   2. Ensure updated_at column exists on usage_summaries (safe to add)
--   3. Fix increment_usage_v2 to handle missing updated_at gracefully
-- ============================================================

-- ── 1. Add updated_at to usage_summaries if missing ───────────
ALTER TABLE public.usage_summaries
  ADD COLUMN IF NOT EXISTS updated_at timestamp with time zone DEFAULT now();

-- ── 2. Backfill existing rows: estimate credits from total_minutes ─
-- Rate: 5 credits per minute (matches AppConfig.creditCostFlash avg)
UPDATE public.usage_summaries
SET total_credits = ROUND(total_minutes * 5.0)::double precision
WHERE total_credits = 0 AND total_minutes > 0;

-- ── 3. Re-create increment_usage_v2 that handles updated_at ──────
CREATE OR REPLACE FUNCTION public.increment_usage_v2(
    p_user_id uuid,
    p_request_type text,
    p_model text,
    p_tokens_in bigint,
    p_tokens_out bigint,
    p_duration_seconds double precision,
    p_credits_cost double precision
)
RETURNS void 
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
DECLARE
    v_period_start timestamp with time zone;
    v_minutes double precision := p_duration_seconds / 60.0;
BEGIN
    -- 1. Determine billing period start
    SELECT current_period_start INTO v_period_start
    FROM public.user_subscriptions
    WHERE user_id = p_user_id AND status IN ('active', 'trialing')
    ORDER BY created_at DESC
    LIMIT 1;

    -- Default to start of current month for free/no-sub users
    IF v_period_start IS NULL THEN
        v_period_start := date_trunc('month', now());
    END IF;

    -- 2. Log individual request to usage_logs
    INSERT INTO public.usage_logs (
        user_id, request_type, model, 
        tokens_in, tokens_out, duration_seconds, credit_cost
    ) VALUES (
        p_user_id, p_request_type, p_model, 
        p_tokens_in, p_tokens_out, p_duration_seconds, p_credits_cost
    )
    ON CONFLICT DO NOTHING;  -- Idempotent in case of retry

    -- 3. UPSERT the usage summary (credit-first)
    INSERT INTO public.usage_summaries (
        user_id, period_start, 
        total_minutes, total_requests, 
        total_tokens_in, total_tokens_out, 
        total_credits, updated_at
    )
    VALUES (
        p_user_id, v_period_start, 
        v_minutes, 1, 
        p_tokens_in, p_tokens_out, 
        p_credits_cost, now()
    )
    ON CONFLICT (user_id, period_start)
    DO UPDATE SET 
        total_minutes   = public.usage_summaries.total_minutes   + EXCLUDED.total_minutes,
        total_requests  = public.usage_summaries.total_requests  + 1,
        total_tokens_in = public.usage_summaries.total_tokens_in + EXCLUDED.total_tokens_in,
        total_tokens_out = public.usage_summaries.total_tokens_out + EXCLUDED.total_tokens_out,
        total_credits   = public.usage_summaries.total_credits   + EXCLUDED.total_credits,
        updated_at      = now();
END;
$$;

-- ── 4. Grant execute on new functions ────────────────────────
GRANT EXECUTE ON FUNCTION public.check_usage_limit_v2(uuid) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.increment_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision) TO anon, authenticated, service_role;
