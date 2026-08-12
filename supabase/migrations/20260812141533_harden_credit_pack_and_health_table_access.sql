-- Remove legacy default grants from private billing/health tables. RLS already
-- blocked row disclosure, but these grants exposed object metadata to anon.
revoke all on public.credit_pack_balances, public.credit_pack_purchases from anon;
revoke all on public.provider_health_events from anon, authenticated;

drop policy if exists "Users can view own pack balance" on public.credit_pack_balances;
drop policy if exists "Staff can view pack balances" on public.credit_pack_balances;
drop policy if exists "Users can view own pack purchases" on public.credit_pack_purchases;
drop policy if exists "Staff can view pack purchases" on public.credit_pack_purchases;

create policy "Users or staff can view pack balances" on public.credit_pack_balances
  for select to authenticated
  using ((select auth.uid()) = user_id or public.is_staff());
create policy "Users or staff can view pack purchases" on public.credit_pack_purchases
  for select to authenticated
  using ((select auth.uid()) = user_id or public.is_staff());
