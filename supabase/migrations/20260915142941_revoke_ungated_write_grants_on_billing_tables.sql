-- Remove table privileges that Row Level Security does not, and cannot, gate.
--
-- Every billing table already carries read-only RLS policies, so ordinary
-- INSERT/UPDATE/DELETE from `anon` and `authenticated` is default-denied today.
-- TRUNCATE is the exception that matters: PostgreSQL does not apply RLS to
-- TRUNCATE at all, so the blanket `GRANT ALL` these tables inherited left the
-- credit ledger (`usage_summaries`), the purchased-credit balance
-- (`credit_pack_balances`) and the plan assignments (`user_subscriptions`)
-- erasable by any holder of the publishable anon key that reaches Postgres
-- through anything other than PostgREST.
--
-- The INSERT/UPDATE/DELETE revokes are defence in depth: they are inert while
-- the read-only policies stand, and they mean a future policy added for one
-- purpose cannot silently open a write path that no longer has a grant behind
-- it. Tables hardened earlier (`saved_profile_slots`, `user_sessions`,
-- `user_setup_profiles`) already look like this and are left alone.
--
-- Grants that a policy genuinely relies on are preserved explicitly below.

begin;

-- 1. `anon` writes nothing anywhere. No policy grants it a write on any of
--    these tables, so every one of these privileges is unreachable today and
--    exists only as a blast radius.
revoke insert, update, delete, truncate, references, trigger
  on public.usage_summaries, public.usage_logs, public.user_subscriptions,
     public.profiles, public.promo_codes, public.promo_redemptions,
     public.subscription_plans, public.credit_packs
  from anon;

-- 2. Ledger and purchase history are server-owned. `authenticated` reads its
--    own rows through RLS; nothing user-facing ever writes them — only
--    SECURITY DEFINER functions running as the owner do.
revoke insert, update, delete, truncate, references, trigger
  on public.usage_summaries, public.usage_logs,
     public.credit_pack_balances, public.credit_pack_purchases,
     public.promo_redemptions
  from authenticated;

-- 3. Tables where an admin policy legitimately needs a write grant keep exactly
--    that grant and lose the rest. TRUNCATE is never needed by any policy.
--
--    profiles                — "Users can update own profile" (UPDATE)
--    user_subscriptions      — "Admins can update subscriptions" (UPDATE)
--    subscription_plans      — "Admins can insert/update plans" (INSERT, UPDATE)
--    credit_packs            — "Admins manage credit packs" (ALL)
--    promo_codes             — "Admins can manage promo codes" (ALL)
revoke insert, delete, truncate, references, trigger
  on public.profiles from authenticated;

revoke insert, delete, truncate, references, trigger
  on public.user_subscriptions from authenticated;

revoke delete, truncate, references, trigger
  on public.subscription_plans from authenticated;

revoke truncate, references, trigger
  on public.credit_packs, public.promo_codes from authenticated;

-- 4. `delete_own_account()` raises `not authenticated` when `auth.uid()` is
--    null, so the anon grant was already a no-op — but a SECURITY DEFINER
--    function reachable unauthenticated is not something to leave standing.
revoke execute on function public.delete_own_account() from anon;

commit;
