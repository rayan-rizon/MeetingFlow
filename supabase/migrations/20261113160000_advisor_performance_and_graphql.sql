-- Supabase advisor cleanup (2026-11-13).
--
-- 1. Merge overlapping permissive SELECT policies (lint 0006). Every merged
--    policy is the exact OR of the policies it replaces, so visible rows do not
--    change; the planner now evaluates one policy per role/action instead of two.
--    is_staff()/is_admin() are wrapped in (select ...) so they run once per query.
-- 2. Cover four foreign keys with indexes (lint 0001).
-- 3. Drop pg_graphql: the app talks to PostgREST and edge functions only, the
--    project logs show no /graphql traffic, and it exposed 20 tables' schema to
--    anon/authenticated through introspection (lints 0026/0027).
--
-- Deliberately NOT changed: the 66 SECURITY DEFINER RPCs (each checks the caller
-- inside, none is executable by anon), the RLS-without-policy tables (service-role
-- only by design) and the "unused" indexes (the Postgres upgrade reset statistics).

-- ---------------------------------------------------------------- credit_packs
drop policy if exists "Admins manage credit packs" on public.credit_packs;
drop policy if exists "Anyone can view active credit packs" on public.credit_packs;

create policy "Anon can view active credit packs" on public.credit_packs
  for select to anon using (is_active);
create policy "Authenticated can view active credit packs or admin" on public.credit_packs
  for select to authenticated using (is_active or (select public.is_admin()));
create policy "Admins insert credit packs" on public.credit_packs
  for insert to authenticated with check ((select public.is_admin()));
create policy "Admins update credit packs" on public.credit_packs
  for update to authenticated using ((select public.is_admin())) with check ((select public.is_admin()));
create policy "Admins delete credit packs" on public.credit_packs
  for delete to authenticated using ((select public.is_admin()));

-------------------------------------------------------------- subscription_plans
drop policy if exists "Admins can view all plans" on public.subscription_plans;
drop policy if exists "Anyone can view active plans" on public.subscription_plans;

create policy "Anon can view active plans" on public.subscription_plans
  for select to anon using (is_active = true);
create policy "Authenticated can view active plans or admin" on public.subscription_plans
  for select to authenticated using (is_active = true or (select public.is_admin()));

-------------------------------------------------- own rows OR staff / admin views
drop policy if exists "Staff can view all profiles" on public.profiles;
drop policy if exists "Users can view own profile" on public.profiles;
create policy "View own profile or staff" on public.profiles
  for select to authenticated
  using ((select auth.uid()) = id or (select public.is_staff()));

drop policy if exists "Staff can view all redemptions" on public.promo_redemptions;
drop policy if exists "Users can view own redemptions" on public.promo_redemptions;
create policy "View own redemptions or staff" on public.promo_redemptions
  for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_staff()));

drop policy if exists "Staff can view all usage logs" on public.usage_logs;
drop policy if exists "Users can view own usage logs" on public.usage_logs;
create policy "View own usage logs or staff" on public.usage_logs
  for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_staff()));

drop policy if exists "Staff can view all usage summaries" on public.usage_summaries;
drop policy if exists "Users can view own usage summaries" on public.usage_summaries;
create policy "View own usage summaries or staff" on public.usage_summaries
  for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_staff()));

drop policy if exists "Staff can view all sessions" on public.user_sessions;
drop policy if exists "Users can view own sessions" on public.user_sessions;
create policy "View own sessions or staff" on public.user_sessions
  for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_staff()));

drop policy if exists "Staff can view all subscriptions" on public.user_subscriptions;
drop policy if exists "Users can view own subscription" on public.user_subscriptions;
create policy "View own subscription or staff" on public.user_subscriptions
  for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_staff()));

drop policy if exists "Admins can view all roles" on public.user_roles;
drop policy if exists "Users can view own role" on public.user_roles;
create policy "View own role or admin" on public.user_roles
  for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_admin()));

drop policy if exists "Admins can view setup profiles" on public.user_setup_profiles;
drop policy if exists "Users can view own setup profile" on public.user_setup_profiles;
create policy "View own setup profile or admin" on public.user_setup_profiles
  for select to authenticated
  using ((select auth.uid()) = user_id or (select public.is_admin()));

-------------------------------------------------------------------- FK indexes
create index if not exists auto_top_up_settings_pack_id_idx on public.auto_top_up_settings (pack_id);
create index if not exists credit_pack_orders_pack_id_idx on public.credit_pack_orders (pack_id);
create index if not exists refund_requests_decided_by_idx on public.refund_requests (decided_by);
create index if not exists subscription_plan_prices_plan_id_idx on public.subscription_plan_prices (plan_id);

------------------------------------------------------------------- pg_graphql
drop extension if exists pg_graphql;
