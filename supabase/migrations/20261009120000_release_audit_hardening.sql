-- Release-audit hardening (2026-10-09). Grants, an information leak, telemetry
-- that was rejected every minute, and redundant/missing indexes. No user data
-- is changed.
begin;

-- 1. The lifecycle email worker records its health on every run, but the
--    component check predates it, so each insert failed (once a minute in the
--    Postgres log) and the worker never appeared on the health page.
alter table public.provider_health_events
  drop constraint if exists provider_health_events_component_check;
alter table public.provider_health_events
  add constraint provider_health_events_component_check
  check (component in ('ai-proxy','nova-stt','flux-relay','vision','stripe-webhook','lifecycle-email-worker'));

-- 2. Users could rewrite their own profile's Stripe customer id and email.
--    Nothing trusts those columns today (billing reads user_subscriptions), but
--    a writable billing identifier is one refactor away from an account
--    takeover of someone else's Stripe portal. Keep only what clients write:
--    the macOS app PATCHes country_code/currency (a trigger pins both for
--    users), and the display name/avatar.
revoke update on public.profiles from authenticated;
grant update (full_name, avatar_url, country_code, currency, updated_at)
  on public.profiles to authenticated;

-- 3. is_admin(uuid)/is_staff(uuid) let any signed-in user ask whether any other
--    user id holds a role. RLS policies call them with the default argument,
--    so the grant must stay; instead a non-staff caller can only ask about
--    themselves. Service-role and internal callers (no JWT) are unaffected.
create or replace function public.is_admin(p_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public, pg_catalog
as $$
  select exists (
    select 1 from public.user_roles
    where user_id = p_user and role = 'admin'
  )
  and (
    auth.uid() is null
    or p_user = auth.uid()
    or exists (select 1 from public.user_roles where user_id = auth.uid() and role in ('admin', 'support'))
  );
$$;

create or replace function public.is_staff(p_user uuid default auth.uid())
returns boolean
language sql
stable
security definer
set search_path = public, pg_catalog
as $$
  select exists (
    select 1 from public.user_roles
    where user_id = p_user and role in ('admin', 'support')
  )
  and (
    auth.uid() is null
    or p_user = auth.uid()
    or exists (select 1 from public.user_roles where user_id = auth.uid() and role in ('admin', 'support'))
  );
$$;

revoke all on function public.is_admin(uuid) from public, anon;
revoke all on function public.is_staff(uuid) from public, anon;
grant execute on function public.is_admin(uuid) to authenticated, service_role;
grant execute on function public.is_staff(uuid) to authenticated, service_role;

-- 4. Identical index pairs: each write maintained both. Drop the duplicate
--    only when it is a plain index; one that backs a constraint stays.
do $$
declare
  v_index text;
begin
  foreach v_index in array array[
    'idx_usage_logs_created',
    'idx_usage_logs_user_created',
    'usage_summaries_user_period_uniq',
    'idx_user_subscriptions_stripe_sub'
  ] loop
    if exists (select 1 from pg_class c join pg_namespace n on n.oid = c.relnamespace
               where n.nspname = 'public' and c.relname = v_index and c.relkind = 'i')
       and not exists (select 1 from pg_constraint where conindid = format('public.%I', v_index)::regclass) then
      execute format('drop index public.%I', v_index);
    end if;
  end loop;
end;
$$;

-- 5. Foreign keys without a covering index (deletes of the parent row scan).
create index if not exists credit_pack_purchases_pack_id_idx on public.credit_pack_purchases(pack_id);
create index if not exists lifecycle_email_outbox_user_id_idx on public.lifecycle_email_outbox(user_id);
create index if not exists user_roles_granted_by_idx on public.user_roles(granted_by);

commit;
