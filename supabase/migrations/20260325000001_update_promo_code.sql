-- Migration to update validate_promo_code RPC to accept FIRST100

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
SECURITY DEFINER
AS $$
BEGIN
    -- Accept FIRST10 and FIRST100
    IF upper(trim(p_code)) IN ('FIRST10', 'FIRST100') THEN
        RETURN QUERY SELECT true, 100, NULL::text;
    ELSE
        RETURN QUERY SELECT false, NULL::integer, 'Invalid code'::text;
    END IF;
END;
$$;
