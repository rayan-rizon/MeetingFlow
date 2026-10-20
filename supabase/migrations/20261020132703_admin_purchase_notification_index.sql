-- Supports the bounded unread-payment query and the latest-payment admin list.
create index if not exists confirmed_purchases_recorded_at
  on public.confirmed_purchases (recorded_at desc);
