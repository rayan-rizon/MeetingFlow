-- Make an account's billing region server-owned.
--
-- `profiles.country_code` and `profiles.currency` decide which price list an
-- account checks out against — Starter is $9.99 in USD and ৳499 in BDT, and
-- both have live Stripe price ids. The "Users can update own profile" policy
-- covers every column, so any signed-in user could PATCH their own currency to
-- BDT through PostgREST and then buy at the local price. Nothing about where
-- someone is should be writable by the client that is claiming it.
--
-- The policy stays as it is, because users legitimately edit their name and
-- avatar. This trigger narrows it: for the `authenticated` and `anon` roles the
-- two region columns are silently held at their previous values, so an attempt
-- to change them succeeds as a no-op rather than erroring and revealing the
-- shape of the check. `service_role` (the web server's region sync, the
-- checkout function, the Stripe webhook) writes them normally.

create or replace function public.lock_profile_billing_region()
returns trigger
language plpgsql
-- SECURITY INVOKER, deliberately: under SECURITY DEFINER `current_user` is the
-- function's owner for every caller, so the check below passes unconditionally
-- and the trigger silently does nothing. Verified both ways against a real
-- `set role authenticated` update before this comment was written.
security invoker
set search_path = public, pg_temp
as $$
begin
  -- `current_user` is the Postgres role PostgREST switched into for this
  -- request. service_role and postgres are trusted; everything else is the
  -- client and gets its region columns pinned to what is already stored.
  if current_user in ('service_role', 'postgres', 'supabase_admin') then
    return new;
  end if;

  new.country_code := old.country_code;
  new.currency := old.currency;
  return new;
end;
$$;

drop trigger if exists profiles_lock_billing_region on public.profiles;
create trigger profiles_lock_billing_region
before update on public.profiles
for each row
execute function public.lock_profile_billing_region();

-- Keep the currency column to the two values the price tables actually have.
-- Without this a stray 'bdt' or 'EUR' would read as USD in some code paths and
-- as neither in others.
alter table public.profiles
  drop constraint if exists profiles_currency_check;
alter table public.profiles
  add constraint profiles_currency_check
  check (currency is null or currency in ('USD', 'BDT'));

comment on column public.profiles.currency is
  'Billing currency, derived from geo-IP by trusted server code. Not client-writable — see lock_profile_billing_region().';
comment on column public.profiles.country_code is
  'ISO-3166 alpha-2 country from geo-IP at request time. Not client-writable — see lock_profile_billing_region().';
