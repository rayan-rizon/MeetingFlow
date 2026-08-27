-- A failed RPC response is ambiguous: the transaction may have committed even
-- though the Edge Function did not receive its acknowledgement.  The proxy
-- retries usage logging, so make the log insert and aggregate update one
-- idempotent transaction keyed by the provider request.

ALTER TABLE public.usage_logs
  ADD COLUMN IF NOT EXISTS idempotency_key uuid;

CREATE UNIQUE INDEX IF NOT EXISTS usage_logs_idempotency_key_idx
  ON public.usage_logs (idempotency_key)
  WHERE idempotency_key IS NOT NULL;

CREATE OR REPLACE FUNCTION public.record_reserved_usage_v2(
    p_user_id uuid,
    p_request_type text,
    p_model text,
    p_tokens_in bigint,
    p_tokens_out bigint,
    p_duration_seconds double precision,
    p_credits_cost double precision,
    p_idempotency_key uuid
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
    IF p_idempotency_key IS NULL THEN
        RAISE EXCEPTION 'idempotency key is required';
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

    INSERT INTO public.usage_logs (
        user_id,
        request_type,
        ai_model,
        tokens_in,
        tokens_out,
        duration_seconds,
        credit_cost,
        idempotency_key
    ) VALUES (
        p_user_id,
        p_request_type,
        p_model,
        COALESCE(p_tokens_in, 0),
        COALESCE(p_tokens_out, 0),
        GREATEST(COALESCE(p_duration_seconds, 0), 0),
        p_credits_cost,
        p_idempotency_key
    )
    ON CONFLICT (idempotency_key) WHERE idempotency_key IS NOT NULL DO NOTHING;

    -- The log row and summary move together: retrying the same request must
    -- not inflate either analytics or quota displays.
    IF NOT FOUND THEN
        RETURN;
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
    ) VALUES (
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

-- Keep the old signature safe for a rolling Edge Function deployment. It does
-- not share a retry key, but it remains available only to service_role and is
-- removed once all callers use the eight-argument RPC.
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
BEGIN
    PERFORM public.record_reserved_usage_v2(
        p_user_id,
        p_request_type,
        p_model,
        p_tokens_in,
        p_tokens_out,
        p_duration_seconds,
        p_credits_cost,
        gen_random_uuid()
    );
END;
$$;

REVOKE ALL ON FUNCTION public.record_reserved_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.record_reserved_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision, uuid) TO service_role;
