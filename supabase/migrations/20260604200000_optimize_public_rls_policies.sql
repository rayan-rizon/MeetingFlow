-- Reduce RLS policy work and avoid exposing private tables to anon GraphQL.

DROP POLICY IF EXISTS "Service role full access on profiles" ON public.profiles;
DROP POLICY IF EXISTS "Users can view own profile" ON public.profiles;
DROP POLICY IF EXISTS "Users can update own profile" ON public.profiles;
CREATE POLICY "Users can view own profile"
    ON public.profiles
    FOR SELECT
    TO authenticated
    USING ((select auth.uid()) = id);
CREATE POLICY "Users can update own profile"
    ON public.profiles
    FOR UPDATE
    TO authenticated
    USING ((select auth.uid()) = id)
    WITH CHECK ((select auth.uid()) = id);

DROP POLICY IF EXISTS "Service role full access on promo_codes" ON public.promo_codes;
DROP POLICY IF EXISTS "Users can view active promo codes" ON public.promo_codes;

DROP POLICY IF EXISTS "Service role full access on promo_redemptions" ON public.promo_redemptions;
DROP POLICY IF EXISTS "Users can view own redemptions" ON public.promo_redemptions;
CREATE POLICY "Users can view own redemptions"
    ON public.promo_redemptions
    FOR SELECT
    TO authenticated
    USING ((select auth.uid()) = user_id);

DROP POLICY IF EXISTS "Service role full access on plans" ON public.subscription_plans;
DROP POLICY IF EXISTS "Plans are publicly readable" ON public.subscription_plans;
DROP POLICY IF EXISTS "Anyone can view active plans" ON public.subscription_plans;
CREATE POLICY "Anyone can view active plans"
    ON public.subscription_plans
    FOR SELECT
    TO anon, authenticated
    USING (is_active = true);

DROP POLICY IF EXISTS "Service role full access on usage_logs" ON public.usage_logs;
DROP POLICY IF EXISTS "Users can view own logs" ON public.usage_logs;
DROP POLICY IF EXISTS "Users can view own usage logs" ON public.usage_logs;
CREATE POLICY "Users can view own usage logs"
    ON public.usage_logs
    FOR SELECT
    TO authenticated
    USING ((select auth.uid()) = user_id);

DROP POLICY IF EXISTS "Service role full access on usage_summaries" ON public.usage_summaries;
DROP POLICY IF EXISTS "Users can view own usage" ON public.usage_summaries;
DROP POLICY IF EXISTS "Users can view own usage summaries" ON public.usage_summaries;
CREATE POLICY "Users can view own usage summaries"
    ON public.usage_summaries
    FOR SELECT
    TO authenticated
    USING ((select auth.uid()) = user_id);

DROP POLICY IF EXISTS "Users can insert own sessions" ON public.user_sessions;
DROP POLICY IF EXISTS "Users can view own sessions" ON public.user_sessions;
CREATE POLICY "Users can insert own sessions"
    ON public.user_sessions
    FOR INSERT
    TO authenticated
    WITH CHECK ((select auth.uid()) = user_id);
CREATE POLICY "Users can view own sessions"
    ON public.user_sessions
    FOR SELECT
    TO authenticated
    USING ((select auth.uid()) = user_id);

DROP POLICY IF EXISTS "Users can view own setup profile" ON public.user_setup_profiles;
DROP POLICY IF EXISTS "Users can insert own setup profile" ON public.user_setup_profiles;
DROP POLICY IF EXISTS "Users can update own setup profile" ON public.user_setup_profiles;
CREATE POLICY "Users can view own setup profile"
    ON public.user_setup_profiles
    FOR SELECT
    TO authenticated
    USING ((select auth.uid()) = user_id);
CREATE POLICY "Users can insert own setup profile"
    ON public.user_setup_profiles
    FOR INSERT
    TO authenticated
    WITH CHECK ((select auth.uid()) = user_id);
CREATE POLICY "Users can update own setup profile"
    ON public.user_setup_profiles
    FOR UPDATE
    TO authenticated
    USING ((select auth.uid()) = user_id)
    WITH CHECK ((select auth.uid()) = user_id);

DROP POLICY IF EXISTS "Service role full access on subscriptions" ON public.user_subscriptions;
DROP POLICY IF EXISTS "Users can view own subscription" ON public.user_subscriptions;
CREATE POLICY "Users can view own subscription"
    ON public.user_subscriptions
    FOR SELECT
    TO authenticated
    USING ((select auth.uid()) = user_id);

REVOKE SELECT ON public.profiles FROM anon;
REVOKE SELECT ON public.promo_codes FROM anon, authenticated;
REVOKE SELECT ON public.promo_redemptions FROM anon;
REVOKE SELECT ON public.usage_logs FROM anon;
REVOKE SELECT ON public.usage_summaries FROM anon;
REVOKE SELECT ON public.user_setup_profiles FROM anon;
REVOKE SELECT ON public.user_subscriptions FROM anon;

GRANT ALL ON public.profiles TO service_role;
GRANT ALL ON public.promo_codes TO service_role;
GRANT ALL ON public.promo_redemptions TO service_role;
GRANT ALL ON public.subscription_plans TO service_role;
GRANT ALL ON public.usage_logs TO service_role;
GRANT ALL ON public.usage_summaries TO service_role;
GRANT ALL ON public.user_sessions TO service_role;
GRANT ALL ON public.user_setup_profiles TO service_role;
GRANT ALL ON public.user_subscriptions TO service_role;
