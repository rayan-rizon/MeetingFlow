-- Keep promo_codes locked to service role; clients validate via RPC.

DROP POLICY IF EXISTS "Service role can manage promo codes" ON public.promo_codes;
CREATE POLICY "Service role can manage promo codes"
    ON public.promo_codes
    FOR ALL
    TO service_role
    USING (true)
    WITH CHECK (true);
