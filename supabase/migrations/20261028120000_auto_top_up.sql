-- Auto top-up (2026-10-28).
--
-- A paid subscriber can let Meeting Flow buy a Credit Boost pack on their saved
-- card when about ten minutes of credits are left, so a meeting never reaches
-- the reserve. It reuses the one-tap purchase path end to end (orders, the
-- daily cap of five charges, reconciliation, the webhook), adding only:
--
--   * the person's choice: on/off and which pack, with the time they agreed;
--   * a monthly cap of three automatic purchases;
--   * a usage trigger that asks the `auto-top-up` worker to charge when due;
--   * a pause, with the reason, when the card declines or needs the person.
--
-- Orders keep source 'quick_top_up' so every existing recovery path applies
-- unchanged; `credit_pack_orders.automatic` marks the ones nobody tapped.
begin;

create table public.auto_top_up_settings (
  user_id uuid primary key references auth.users(id) on delete cascade,
  enabled boolean not null default false,
  pack_id text not null default 'boost' references public.credit_packs(id),
  -- When the person last turned it on: the consent the charge relies on.
  consented_at timestamptz,
  paused_reason text check (paused_reason in ('card_declined', 'authentication_required', 'no_saved_card', 'plan_ended')),
  last_requested_at timestamptz,
  updated_at timestamptz not null default now()
);
alter table public.auto_top_up_settings enable row level security;
create policy "Read own auto top-up" on public.auto_top_up_settings
  for select to authenticated using (user_id = (select auth.uid()));
revoke insert, update, delete on public.auto_top_up_settings from anon, authenticated;

alter table public.credit_pack_orders add column automatic boolean not null default false;
create index credit_pack_orders_automatic_month_idx on public.credit_pack_orders(user_id, created_at)
  where automatic;

-- About ten minutes of an assisted meeting at the mixed planning rate
-- (4.5 credits a minute, AppConfig.estimatedMixedCreditsPerMinute).
create function public.auto_top_up_threshold_credits() returns double precision
language sql immutable as $$ select 45::double precision $$;

create function public.auto_top_up_monthly_limit() returns integer
language sql immutable as $$ select 3 $$;

-- Automatic purchases this calendar month (UTC) that were not canceled.
create function public.auto_top_ups_this_month(p_user_id uuid) returns integer
language sql stable security definer set search_path = public, pg_temp as $$
  select count(*)::integer from public.credit_pack_orders o
  where o.user_id = p_user_id and o.automatic and o.canceled_at is null
    and o.created_at >= date_trunc('month', now() at time zone 'utc') at time zone 'utc';
$$;

-- Allowance left in the current window plus pack credits; null when unlimited.
create function public.credits_remaining_for(p_user_id uuid) returns double precision
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  v_ent record;
  v_used double precision := 0;
  v_pack double precision := 0;
begin
  select * into v_ent from public.billing_entitlement(p_user_id);
  if v_ent.credit_limit is null or v_ent.credit_limit < 0 then return null; end if;
  select coalesce(us.total_credits, 0) into v_used from public.usage_summaries us
    where us.user_id = p_user_id and us.period_start = v_ent.period_start;
  select coalesce(b.available_credits, 0) into v_pack from public.credit_pack_balances b
    where b.user_id = p_user_id;
  return greatest(0, v_ent.credit_limit - coalesce(v_used, 0)) + coalesce(v_pack, 0);
end $$;

-- Whether a charge is due now. Cheap checks first: this runs from a trigger.
create function public.auto_top_up_due(p_user_id uuid) returns boolean
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare
  s public.auto_top_up_settings;
  v_remaining double precision;
begin
  select * into s from public.auto_top_up_settings where user_id = p_user_id;
  if not found or not s.enabled or s.paused_reason is not null then return false; end if;
  if s.last_requested_at is not null and s.last_requested_at > now() - interval '2 minutes' then return false; end if;
  v_remaining := public.credits_remaining_for(p_user_id);
  if v_remaining is null or v_remaining >= public.auto_top_up_threshold_credits() then return false; end if;
  if public.auto_top_ups_this_month(p_user_id) >= public.auto_top_up_monthly_limit() then return false; end if;
  -- A purchase still settling covers this; never stack a second charge on it.
  if exists (select 1 from public.credit_pack_orders o where o.user_id = p_user_id
      and o.canceled_at is null and o.fulfilled_at is null
      and (o.dispatched_at is not null or (o.automatic and o.created_at > now() - interval '10 minutes'))) then
    return false;
  end if;
  return public.can_buy_credit_packs(p_user_id);
end $$;

-- The worker's claim: re-checks under the per-user purchase lock and stamps
-- the request, so concurrent triggers produce one charge. Returns the pack.
create function public.claim_auto_top_up(p_user_id uuid) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  s public.auto_top_up_settings;
  p public.credit_packs;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text || ':quick-top-up', 0));
  if not public.auto_top_up_due(p_user_id) then return null; end if;
  select * into s from public.auto_top_up_settings where user_id = p_user_id for update;
  select * into p from public.credit_packs where id = s.pack_id and is_active;
  if not found or not (p.price_usd_cents > 0) then return null; end if;
  update public.auto_top_up_settings set last_requested_at = now() where user_id = p_user_id;
  return jsonb_build_object('pack_id', p.id, 'credits', p.credits, 'amount_cents', p.price_usd_cents);
end $$;

-- Stops automatic charges until the person turns it on again.
create function public.pause_auto_top_up(p_user_id uuid, p_reason text) returns void
language sql security definer set search_path = public, pg_temp as $$
  update public.auto_top_up_settings set paused_reason = p_reason, updated_at = now()
  where user_id = p_user_id and enabled;
$$;

-- The apps' setting. Turning it on records consent and clears a pause.
create function public.set_my_auto_top_up(p_enabled boolean, p_pack_id text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'Not authenticated' using errcode = '28000'; end if;
  if p_enabled then
    if not public.can_buy_credit_packs(v_user) then
      raise exception 'Credit Boost packs are available on paid plans.' using errcode = 'MF402';
    end if;
    if not exists (select 1 from public.credit_packs where id = p_pack_id and is_active) then
      raise exception 'This credit pack is unavailable.' using errcode = '22023';
    end if;
    insert into public.auto_top_up_settings (user_id, enabled, pack_id, consented_at, paused_reason, updated_at)
    values (v_user, true, p_pack_id, now(), null, now())
    on conflict (user_id) do update set enabled = true, pack_id = excluded.pack_id,
      consented_at = now(), paused_reason = null, updated_at = now();
  else
    update public.auto_top_up_settings set enabled = false, updated_at = now() where user_id = v_user;
  end if;
  return public.get_my_auto_top_up();
end $$;

create function public.get_my_auto_top_up() returns jsonb
language sql stable security definer set search_path = public, pg_temp as $$
  select jsonb_build_object(
    'enabled', coalesce(s.enabled, false),
    'pack_id', coalesce(s.pack_id, 'boost'),
    'paused_reason', s.paused_reason,
    'used_this_month', public.auto_top_ups_this_month(auth.uid()),
    'monthly_limit', public.auto_top_up_monthly_limit(),
    'threshold_credits', public.auto_top_up_threshold_credits())
  from (select auth.uid() as uid) me
  left join public.auto_top_up_settings s on s.user_id = me.uid;
$$;

revoke all on function public.auto_top_up_threshold_credits(), public.auto_top_up_monthly_limit(),
  public.auto_top_ups_this_month(uuid), public.credits_remaining_for(uuid), public.auto_top_up_due(uuid),
  public.claim_auto_top_up(uuid), public.pause_auto_top_up(uuid, text) from public, anon, authenticated;
grant execute on function public.claim_auto_top_up(uuid), public.pause_auto_top_up(uuid, text),
  public.auto_top_up_due(uuid) to service_role;
revoke all on function public.set_my_auto_top_up(boolean, text), public.get_my_auto_top_up() from public, anon;
grant execute on function public.set_my_auto_top_up(boolean, text), public.get_my_auto_top_up() to authenticated;

-- A downgrade to Free ends automatic charges; the setting is kept for later.
create function public.pause_auto_top_up_on_free() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if not public.can_buy_credit_packs(new.user_id) then
    perform public.pause_auto_top_up(new.user_id, 'plan_ended');
  end if;
  return new;
end $$;
create trigger user_subscriptions_pause_auto_top_up
  after update of plan_id, status on public.user_subscriptions
  for each row execute function public.pause_auto_top_up_on_free();

-- Usage crossed the threshold: ask the worker to charge. The early exit keeps
-- the cost to one indexed lookup for everyone who has not turned it on, and a
-- failure here must never block usage accounting.
create function public.request_auto_top_up() returns trigger
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if new.total_credits <= old.total_credits then return new; end if;
  if not exists (select 1 from public.auto_top_up_settings s
      where s.user_id = new.user_id and s.enabled and s.paused_reason is null) then
    return new;
  end if;
  if not public.auto_top_up_due(new.user_id) then return new; end if;
  perform net.http_post(
    url := 'https://rapewbvtyyscdjrmpqxc.supabase.co/functions/v1/auto-top-up',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-worker-secret',
      (select decrypted_secret from vault.decrypted_secrets where name = 'lifecycle_email_worker_secret')),
    body := jsonb_build_object('user_id', new.user_id),
    timeout_milliseconds := 30000);
  return new;
exception when others then
  raise warning 'auto top-up request not sent: %', sqlerrm;
  return new;
end $$;
create trigger usage_summaries_request_auto_top_up
  after update of total_credits on public.usage_summaries
  for each row execute function public.request_auto_top_up();

commit;
