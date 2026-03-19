-- ============================================================
-- Migration: fix_increment_usage_v2_schema
-- Date: 2026-03-19
-- Fix: increment_usage_v2 references columns that don't exist:
--   - usage_logs.model       → add column ai_model (or skip model logging)
--   - usage_summaries unique constraint may be missing
-- ============================================================

-- ── 1. Add ai_model column to usage_logs (safe, nullable) ────
ALTER TABLE public.usage_logs
  ADD COLUMN IF NOT EXISTS ai_model text;

-- ── 2. Ensure usage_summaries has unique constraint for UPSERT ──
-- The ON CONFLICT (user_id, period_start) in increment_usage_v2
-- requires this unique index to exist. Create if missing.
CREATE UNIQUE INDEX IF NOT EXISTS usage_summaries_user_period_uniq
  ON public.usage_summaries (user_id, period_start);

-- ── 3. Fix increment_usage_v2 with correct column names ────────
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
    v_minutes      double precision := p_duration_seconds / 60.0;
BEGIN
    -- 1. Determine billing period start from active subscription
    SELECT us.current_period_start INTO v_period_start
    FROM public.user_subscriptions us
    WHERE us.user_id = p_user_id AND us.status IN ('active', 'trialing')
    ORDER BY us.created_at DESC
    LIMIT 1;

    -- Fallback: start of current month for free/no-sub users
    IF v_period_start IS NULL THEN
        v_period_start := date_trunc('month', now());
    END IF;

    -- 2. Insert into usage_logs (with correct column names)
    INSERT INTO public.usage_logs (
        user_id,
        request_type,
        ai_model,
        tokens_in,
        tokens_out,
        duration_seconds,
        credit_cost
    ) VALUES (
        p_user_id,
        p_request_type,
        p_model,
        p_tokens_in,
        p_tokens_out,
        p_duration_seconds,
        p_credits_cost
    );

    -- 3. UPSERT usage summary aggregate
    INSERT INTO public.usage_summaries (
        user_id,
        period_start,
        total_minutes,
        total_requests,
        total_tokens_in,
        total_tokens_out,
        total_credits,
        updated_at
    )
    VALUES (
        p_user_id,
        v_period_start,
        v_minutes,
        1,
        p_tokens_in,
        p_tokens_out,
        p_credits_cost,
        now()
    )
    ON CONFLICT (user_id, period_start)
    DO UPDATE SET
        total_minutes    = public.usage_summaries.total_minutes    + EXCLUDED.total_minutes,
        total_requests   = public.usage_summaries.total_requests   + 1,
        total_tokens_in  = public.usage_summaries.total_tokens_in  + EXCLUDED.total_tokens_in,
        total_tokens_out = public.usage_summaries.total_tokens_out + EXCLUDED.total_tokens_out,
        total_credits    = public.usage_summaries.total_credits    + EXCLUDED.total_credits,
        updated_at       = now();
END;
$$;

-- ── 4. Restore grants ─────────────────────────────────────────
GRANT EXECUTE ON FUNCTION public.increment_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision)
  TO anon, authenticated, service_role;
