-- Subscription webhooks are delivered at least once and without ordering
-- guarantees. Keep an exact event ledger and apply state only when the incoming
-- (created,event_id) cursor is newer than the row's cursor. Both actions happen
-- in one transaction, so concurrent deliveries cannot race the check/write.

alter table public.user_subscriptions
  add column if not exists stripe_event_created bigint,
  add column if not exists stripe_event_id text;

create table if not exists public.stripe_webhook_events (
  event_id text primary key,
  event_type text not null,
  object_id text,
  event_created bigint not null check (event_created >= 0),
  processed_at timestamptz not null default now()
);

alter table public.stripe_webhook_events enable row level security;
revoke all on table public.stripe_webhook_events from public, anon, authenticated;
grant select, insert on table public.stripe_webhook_events to service_role;

create or replace function public.apply_stripe_subscription_event(
  p_event_id text,
  p_event_type text,
  p_event_created bigint,
  p_object_id text,
  p_user_id uuid,
  p_plan_id text,
  p_status text,
  p_stripe_customer_id text,
  p_stripe_subscription_id text,
  p_current_period_start timestamptz,
  p_current_period_end timestamptz,
  p_cancel_at_period_end boolean
)
returns boolean
language plpgsql
security invoker
set search_path = public, pg_temp
as $$
declare
  v_inserted integer;
  v_applied integer;
begin
  if coalesce(p_event_id, '') = '' or coalesce(p_event_type, '') = '' then
    raise exception using errcode = '22023', message = 'Stripe event cursor is required';
  end if;

  insert into public.stripe_webhook_events (
    event_id, event_type, object_id, event_created
  ) values (
    p_event_id, p_event_type, p_object_id, p_event_created
  ) on conflict (event_id) do nothing;

  get diagnostics v_inserted = row_count;
  if v_inserted = 0 then
    return false;
  end if;

  insert into public.user_subscriptions (
    user_id,
    plan_id,
    status,
    stripe_customer_id,
    stripe_subscription_id,
    current_period_start,
    current_period_end,
    cancel_at_period_end,
    stripe_event_created,
    stripe_event_id,
    updated_at
  ) values (
    p_user_id,
    p_plan_id,
    p_status,
    p_stripe_customer_id,
    p_stripe_subscription_id,
    p_current_period_start,
    p_current_period_end,
    p_cancel_at_period_end,
    p_event_created,
    p_event_id,
    to_timestamp(p_event_created)
  )
  on conflict (user_id) do update set
    plan_id = excluded.plan_id,
    status = excluded.status,
    stripe_customer_id = excluded.stripe_customer_id,
    stripe_subscription_id = excluded.stripe_subscription_id,
    current_period_start = excluded.current_period_start,
    current_period_end = excluded.current_period_end,
    cancel_at_period_end = excluded.cancel_at_period_end,
    stripe_event_created = excluded.stripe_event_created,
    stripe_event_id = excluded.stripe_event_id,
    updated_at = excluded.updated_at
  where
    public.user_subscriptions.stripe_event_created is null
    or excluded.stripe_event_created > public.user_subscriptions.stripe_event_created
    or (
      excluded.stripe_event_created = public.user_subscriptions.stripe_event_created
      and excluded.stripe_event_id > coalesce(public.user_subscriptions.stripe_event_id, '')
    );

  get diagnostics v_applied = row_count;
  return v_applied = 1;
end;
$$;

revoke all on function public.apply_stripe_subscription_event(
  text, text, bigint, text, uuid, text, text, text, text,
  timestamptz, timestamptz, boolean
) from public, anon, authenticated;
grant execute on function public.apply_stripe_subscription_event(
  text, text, bigint, text, uuid, text, text, text, text,
  timestamptz, timestamptz, boolean
) to service_role;
