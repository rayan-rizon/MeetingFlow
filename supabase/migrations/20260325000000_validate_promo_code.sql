-- Migration to add validate_promo_code RPC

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
    -- Currently only supporting FIRST10
    -- In the future, this can query a promo_codes table
    IF upper(trim(p_code)) IN ('FIRST10', 'FIRST100') THEN
        RETURN QUERY SELECT true, 100, NULL::text;
    ELSE
        RETURN QUERY SELECT false, NULL::integer, 'Invalid code'::text;
    END IF;
END;
$$;
