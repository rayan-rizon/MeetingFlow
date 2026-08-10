-- Fix: admins could not create or see promo codes.
--
-- `promo_codes` had INSERT/UPDATE/DELETE granted to `authenticated` but not
-- SELECT (an earlier migration locked the table down to service_role reads).
-- RLS policies filter *rows*; they do not grant *table* access — both are
-- required. Without SELECT:
--   * the admin list query returned nothing, so the page always looked empty;
--   * PostgREST could not return the inserted row, so creating a code appeared
--     to silently do nothing.
--
-- Granting SELECT is safe: the "Admins can manage promo codes" policy still
-- restricts visible rows to `is_admin()`, so a non-admin authenticated user
-- sees zero rows. anon is deliberately left without SELECT.

grant select on public.promo_codes to authenticated;

-- Same class of gap on the redemptions table: staff need to read it for the
-- admin panel, and the "Staff can view all redemptions" policy gates the rows.
grant select on public.promo_redemptions to authenticated;

-- The write grants below already existed, but are restated so this migration is
-- self-contained and idempotent on a fresh database.
grant insert, update, delete on public.promo_codes to authenticated;
