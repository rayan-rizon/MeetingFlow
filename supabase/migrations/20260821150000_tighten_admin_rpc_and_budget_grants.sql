-- Narrow the reachable surface to what each caller actually needs.
--
-- None of this closes a live hole: every admin_* function guards itself with
-- is_admin()/is_staff() and those guards were verified against a non-admin
-- caller. It removes the second line of defence being load-bearing, which is a
-- bad place for it to be.

-- 1. `account_is_verified` takes an arbitrary user id and answers a question
--    about that account. Only the spend path calls it, and that runs as
--    service_role, so signed-in users had no reason to be able to probe whether
--    an arbitrary id is confirmed.
revoke execute on function public.account_is_verified(uuid) from authenticated;

-- 2. `request_budgets` is read through admin_rate_limit_pressure(), which is a
--    security-definer function. Granting SELECT to `authenticated` additionally
--    published the table in the GraphQL schema for every signed-in user, with
--    only RLS standing between them and other people's rate-limit history.
drop policy if exists "Staff can view request budgets" on public.request_budgets;
revoke select on public.request_budgets from authenticated;

-- 3. An earlier migration set out to stop `anon` invoking the admin RPCs but
--    did not cover every one of them. `anon` is the pre-authentication role — it
--    should not reach an administrative endpoint at all, guarded or not.
revoke execute on function public.admin_list_users(text, text, integer, integer) from anon;
revoke execute on function public.admin_overview() from anon;
revoke execute on function public.admin_plan_breakdown() from anon;
revoke execute on function public.admin_set_user_plan(uuid, text, text) from anon;
revoke execute on function public.admin_set_user_role(uuid, text) from anon;
revoke execute on function public.admin_usage_timeseries(integer) from anon;
revoke execute on function public.admin_user_detail(uuid) from anon;
revoke execute on function public.is_admin(uuid) from anon;
revoke execute on function public.is_staff(uuid) from anon;
