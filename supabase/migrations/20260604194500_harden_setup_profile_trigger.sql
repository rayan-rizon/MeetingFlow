-- Pin trigger helper search_path so it cannot be influenced by caller role.

DO $$
BEGIN
    IF to_regprocedure('public.set_user_setup_profiles_updated_at()') IS NOT NULL THEN
        ALTER FUNCTION public.set_user_setup_profiles_updated_at()
            SET search_path = public, pg_temp;
    END IF;
END $$;
