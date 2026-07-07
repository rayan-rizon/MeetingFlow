-- Atomic credit reservation for AI proxy calls.
-- The Edge Function reserves credits before provider work, then records
-- token/duration detail after a successful provider response without
-- incrementing credits a second time.

CREATE UNIQUE INDEX IF NOT EXISTS usage_summaries_user_period_uniq
  ON public.usage_summaries (user_id, period_start);

CREATE OR REPLACE FUNCTION public.reserve_usage_credits_v2(
    p_user_id uuid,
    p_credits_cost double precision
)
RETURNS TABLE (
    allowed boolean,
    credits_used double precision,
    credit_limit integer,
    plan_id text
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_period_start timestamp with time zone;
    v_plan_id text := 'free';
    v_credit_limit integer := 100;
    v_current_credits double precision := 0;
BEGIN
    IF p_credits_cost IS NULL OR p_credits_cost <= 0 THEN
        RAISE EXCEPTION 'p_credits_cost must be positive';
    END IF;

    SELECT us.plan_id, us.current_period_start
    INTO v_plan_id, v_period_start
    FROM public.user_subscriptions us
    WHERE us.user_id = p_user_id
      AND us.status IN ('active', 'trialing')
    ORDER BY us.created_at DESC
    LIMIT 1;

    IF v_plan_id IS NULL THEN
        v_plan_id := 'free';
    END IF;
    IF v_period_start IS NULL THEN
        v_period_start := date_trunc('month', now());
    END IF;

    SELECT sp.credit_limit
    INTO v_credit_limit
    FROM public.subscription_plans sp
    WHERE sp.id = v_plan_id
    LIMIT 1;

    IF v_credit_limit IS NULL THEN
        v_credit_limit := 100;
    END IF;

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
        0,
        0,
        0,
        0,
        0,
        now()
    )
    ON CONFLICT (user_id, period_start) DO NOTHING;

    SELECT us.total_credits
    INTO v_current_credits
    FROM public.usage_summaries us
    WHERE us.user_id = p_user_id
      AND us.period_start = v_period_start
    FOR UPDATE;

    IF v_credit_limit >= 0 AND (v_current_credits + p_credits_cost) > v_credit_limit THEN
        RETURN QUERY SELECT false, v_current_credits, v_credit_limit, v_plan_id;
        RETURN;
    END IF;

    UPDATE public.usage_summaries us
    SET total_credits = us.total_credits + p_credits_cost,
        updated_at = now()
    WHERE us.user_id = p_user_id
      AND us.period_start = v_period_start
    RETURNING us.total_credits INTO v_current_credits;

    RETURN QUERY SELECT true, v_current_credits, v_credit_limit, v_plan_id;
END;
$$;

CREATE OR REPLACE FUNCTION public.record_reserved_usage_v2(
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
SET search_path = public, pg_temp
AS $$
DECLARE
    v_period_start timestamp with time zone;
    v_minutes double precision := GREATEST(COALESCE(p_duration_seconds, 0), 0) / 60.0;
BEGIN
    SELECT us.current_period_start
    INTO v_period_start
    FROM public.user_subscriptions us
    WHERE us.user_id = p_user_id
      AND us.status IN ('active', 'trialing')
    ORDER BY us.created_at DESC
    LIMIT 1;

    IF v_period_start IS NULL THEN
        v_period_start := date_trunc('month', now());
    END IF;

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
        COALESCE(p_tokens_in, 0),
        COALESCE(p_tokens_out, 0),
        GREATEST(COALESCE(p_duration_seconds, 0), 0),
        p_credits_cost
    );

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
        COALESCE(p_tokens_in, 0),
        COALESCE(p_tokens_out, 0),
        p_credits_cost,
        now()
    )
    ON CONFLICT (user_id, period_start)
    DO UPDATE SET
        total_minutes = public.usage_summaries.total_minutes + EXCLUDED.total_minutes,
        total_requests = public.usage_summaries.total_requests + 1,
        total_tokens_in = public.usage_summaries.total_tokens_in + EXCLUDED.total_tokens_in,
        total_tokens_out = public.usage_summaries.total_tokens_out + EXCLUDED.total_tokens_out,
        updated_at = now();
END;
$$;

CREATE OR REPLACE FUNCTION public.refund_usage_credits_v2(
    p_user_id uuid,
    p_credits_cost double precision
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_period_start timestamp with time zone;
BEGIN
    IF p_credits_cost IS NULL OR p_credits_cost <= 0 THEN
        RETURN;
    END IF;

    SELECT us.current_period_start
    INTO v_period_start
    FROM public.user_subscriptions us
    WHERE us.user_id = p_user_id
      AND us.status IN ('active', 'trialing')
    ORDER BY us.created_at DESC
    LIMIT 1;

    IF v_period_start IS NULL THEN
        v_period_start := date_trunc('month', now());
    END IF;

    UPDATE public.usage_summaries us
    SET total_credits = GREATEST(0, us.total_credits - p_credits_cost),
        updated_at = now()
    WHERE us.user_id = p_user_id
      AND us.period_start = v_period_start;
END;
$$;

REVOKE ALL ON FUNCTION public.reserve_usage_credits_v2(uuid, double precision) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.record_reserved_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.refund_usage_credits_v2(uuid, double precision) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.reserve_usage_credits_v2(uuid, double precision) TO service_role;
GRANT EXECUTE ON FUNCTION public.record_reserved_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision) TO service_role;
GRANT EXECUTE ON FUNCTION public.refund_usage_credits_v2(uuid, double precision) TO service_role;
