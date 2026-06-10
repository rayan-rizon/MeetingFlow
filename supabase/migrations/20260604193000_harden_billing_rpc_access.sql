-- Harden billing/usage RPC access before release.
-- Usage accounting RPCs are called by Edge Functions with the service role key.
-- Promo validation remains callable by authenticated app clients, but the
-- supplied user id must match the JWT subject.

DO $$
DECLARE
    fn record;
    resolved regprocedure;
BEGIN
    FOR fn IN
        SELECT * FROM (VALUES
            ('public.check_rate_limit(uuid, integer)', 'public, pg_temp'),
            ('public.check_usage_limit(uuid)', 'public, pg_temp'),
            ('public.check_usage_limit_v2(uuid)', 'public, pg_temp'),
            ('public.get_current_usage(uuid)', 'public, pg_temp'),
            ('public.get_user_id_by_email(text)', 'public, auth, pg_temp'),
            ('public.handle_new_user()', 'public, auth, pg_temp'),
            ('public.handle_new_user_subscription()', 'public, auth, pg_temp'),
            ('public.handle_updated_at()', 'public, pg_temp'),
            ('public.increment_usage(uuid, text, text, integer, integer, double precision)', 'public, pg_temp'),
            ('public.increment_usage_v2(uuid, text, text, bigint, bigint, double precision, double precision)', 'public, pg_temp'),
            ('public.rls_auto_enable()', 'pg_catalog'),
            ('public.validate_promo_code(text, uuid)', 'public, pg_temp')
        ) AS funcs(signature, path)
    LOOP
        resolved := to_regprocedure(fn.signature);
        IF resolved IS NOT NULL THEN
            EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC, anon, authenticated', resolved);
            EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role', resolved);
            EXECUTE format('ALTER FUNCTION %s SET search_path = %s', resolved, fn.path);
        END IF;
    END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.validate_promo_code(
    p_code text,
    p_user_id uuid,
    p_currency text
)
RETURNS TABLE (
    is_valid boolean,
    discount_percent integer,
    error_message text
)
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
    IF auth.uid() IS NULL OR p_user_id IS DISTINCT FROM auth.uid() THEN
        RETURN QUERY SELECT false, NULL::integer, 'Not authenticated'::text;
        RETURN;
    END IF;

    IF upper(trim(coalesce(p_code, ''))) IN ('FIRST10', 'FIRST100') THEN
        RETURN QUERY SELECT true, 100, NULL::text;
    ELSE
        RETURN QUERY SELECT false, NULL::integer, 'Invalid code'::text;
    END IF;
END;
$$;

REVOKE ALL ON FUNCTION public.validate_promo_code(text, uuid, text) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION public.validate_promo_code(text, uuid, text) FROM anon;
GRANT EXECUTE ON FUNCTION public.validate_promo_code(text, uuid, text) TO authenticated, service_role;

CREATE INDEX IF NOT EXISTS promo_redemptions_promo_code_id_idx
    ON public.promo_redemptions (promo_code_id);

CREATE INDEX IF NOT EXISTS user_subscriptions_plan_id_idx
    ON public.user_subscriptions (plan_id);

DROP INDEX IF EXISTS public.usage_summaries_user_period_uniq;
DROP INDEX IF EXISTS public.user_subscriptions_stripe_sub_id_idx;
DROP INDEX IF EXISTS public.user_subscriptions_user_id_uniq;
