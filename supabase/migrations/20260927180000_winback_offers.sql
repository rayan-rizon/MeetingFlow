-- Win-back offers: one retention discount per account, shown when a
-- subscriber opens the cancellation flow.
--
-- A discount that is offered to anyone who clicks "cancel" is a discount for
-- anyone who has learned to click "cancel". So the offer is recorded the first
-- time it is shown and never shown again, except for a short window in which
-- someone who closed the page and came straight back still sees it. Whether an
-- account is eligible at all (paid for a month, no discount already on the
-- subscription) is decided in `create-portal`, next to Stripe's data.

create table if not exists public.winback_offers (
  user_id uuid primary key,
  stripe_subscription_id text not null,
  coupon_id text not null,
  offered_at timestamptz not null default now(),
  redeemed_at timestamptz
);
-- No foreign key to auth.users: a deleted-and-recreated account must not get
-- a second offer through a fresh row.

alter table public.winback_offers enable row level security;
revoke all on public.winback_offers from anon, authenticated;

create or replace function public.claim_winback_offer(
  p_user_id uuid,
  p_subscription_id text,
  p_coupon_id text
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  c_reshow_window constant interval := interval '24 hours';
  v_row public.winback_offers%rowtype;
begin
  select * into v_row from public.winback_offers where user_id = p_user_id for update;
  if not found then
    insert into public.winback_offers (user_id, stripe_subscription_id, coupon_id)
    values (p_user_id, p_subscription_id, p_coupon_id);
    return true;
  end if;
  return v_row.redeemed_at is null
    and v_row.stripe_subscription_id = p_subscription_id
    and v_row.coupon_id = p_coupon_id
    and v_row.offered_at > now() - c_reshow_window;
end;
$$;

revoke all on function public.claim_winback_offer(uuid, text, text) from public, anon, authenticated;
grant execute on function public.claim_winback_offer(uuid, text, text) to service_role;

-- Called from the Stripe webhook when a subscription carries a discount.
create or replace function public.mark_winback_redeemed(
  p_subscription_id text,
  p_coupon_ids text[]
)
returns void
language sql
security definer
set search_path = public, pg_temp
as $$
  update public.winback_offers
  set redeemed_at = now()
  where stripe_subscription_id = p_subscription_id
    and coupon_id = any (p_coupon_ids)
    and redeemed_at is null;
$$;

revoke all on function public.mark_winback_redeemed(text, text[]) from public, anon, authenticated;
grant execute on function public.mark_winback_redeemed(text, text[]) to service_role;

create or replace function public.admin_winback_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'offered_30d', (select count(*) from public.winback_offers where offered_at > now() - interval '30 days'),
    'saved_30d', (select count(*) from public.winback_offers where redeemed_at > now() - interval '30 days'),
    'recent', coalesce((
      select jsonb_agg(row_to_json(t))
      from (
        select w.user_id, u.email, w.offered_at, w.redeemed_at
        from public.winback_offers w
        left join auth.users u on u.id = w.user_id
        order by w.offered_at desc
        limit 50
      ) t), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.admin_winback_stats() from public, anon;
grant execute on function public.admin_winback_stats() to authenticated, service_role;
