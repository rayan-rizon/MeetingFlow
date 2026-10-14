-- Regression fix for 20261009120000_release_audit_hardening.sql, which revoked
-- is_admin() from anon. The public read policy on credit_packs still called
-- is_admin() ("is_active OR is_admin()"), and Postgres may evaluate either side
-- of the OR, so every anonymous read failed with 42501. The macOS app lists
-- credit packs with the anon key (SupabaseService.fetchCreditPacks).
--
-- Anyone may read active packs; admins already read and write every pack through
-- the authenticated "Admins manage credit packs" policy, so the is_admin() branch
-- here was redundant. is_admin() stays closed to anon.
begin;

drop policy if exists "Anyone can view active credit packs" on public.credit_packs;
create policy "Anyone can view active credit packs"
  on public.credit_packs
  for select
  to public
  using (is_active);

commit;
