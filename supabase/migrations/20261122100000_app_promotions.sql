-- Limited-time offers an admin switches on and the app shows until they end.
--
-- Two things keep this safe:
--   * Only admins can read or write the table (row-level security). The app
--     never queries it; it calls `active_app_promotions`, which returns just
--     the rows live right now for this person and only the columns a client
--     needs (no audience, no author, no switch).
--   * The table refuses what the app would refuse: a link must be https on our
--     own site, text is length-bounded, an offer runs at most 120 days.
-- The window is enforced here by the database clock, so an offer that has
-- ended cannot be returned even to an old app build that never learned about it.
begin;

create table public.app_promotions (
  id              uuid primary key default gen_random_uuid(),
  style           text not null,
  title           text not null,
  body            text,
  cta_label       text,
  cta_url         text,
  starts_at       timestamptz not null default now(),
  ends_at         timestamptz not null,
  platform        text not null default 'all',
  audience        text not null default 'all',
  priority        integer not null default 0,
  dismissible     boolean not null default true,
  min_app_version text,
  is_active       boolean not null default true,
  created_by      uuid default auth.uid(),
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),

  constraint app_promotions_style    check (style in ('strip', 'toast')),
  constraint app_promotions_title    check (char_length(btrim(title)) between 1 and 80),
  constraint app_promotions_body     check (body is null or char_length(body) <= 200),
  constraint app_promotions_cta_label check (cta_label is null or char_length(btrim(cta_label)) between 1 and 24),
  constraint app_promotions_cta_url  check (
    cta_url is null or (
      char_length(cta_url) <= 300
      and cta_url ~ '^https://(www\.)?meetingflowapp\.com(/[^[:space:]@]*)?$'
    )
  ),
  constraint app_promotions_cta_pair check ((cta_url is null) = (cta_label is null)),
  constraint app_promotions_window   check (ends_at > starts_at and ends_at <= starts_at + interval '120 days'),
  constraint app_promotions_platform check (platform in ('all', 'mac', 'windows')),
  constraint app_promotions_audience check (audience in ('all', 'free', 'paid')),
  constraint app_promotions_priority check (priority between -100 and 100),
  constraint app_promotions_version  check (min_app_version is null or min_app_version ~ '^[0-9]+(\.[0-9]+){0,3}$')
);

create index app_promotions_live_idx on public.app_promotions (ends_at) where is_active;

create function public.app_promotions_touch()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

create trigger app_promotions_touch before update on public.app_promotions
  for each row execute function public.app_promotions_touch();

alter table public.app_promotions enable row level security;

revoke all on table public.app_promotions from public, anon, authenticated;
grant select, insert, update, delete on table public.app_promotions to authenticated;
grant all on table public.app_promotions to service_role;

create policy app_promotions_admin on public.app_promotions
  for all to authenticated
  using ((select public.is_admin()))
  with check ((select public.is_admin()));

/*
 * The offers this person may see right now. `p_platform` is 'mac' or 'windows'.
 * The app checks the app-version floor itself (it knows its own version).
 */
create function public.active_app_promotions(p_platform text, p_app_version text default null)
returns table (
  id              uuid,
  style           text,
  title           text,
  body            text,
  cta_label       text,
  cta_url         text,
  starts_at       timestamptz,
  ends_at         timestamptz,
  priority        integer,
  dismissible     boolean,
  min_app_version text
)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_user uuid := auth.uid();
  v_paid boolean;
begin
  if v_user is null then
    raise exception 'sign in required' using errcode = '28000';
  end if;

  select coalesce(s.plan_id, 'free') <> 'free' into v_paid
  from (select 1) one
  left join public.user_subscriptions s on s.user_id = v_user;

  return query
    select p.id, p.style, p.title, p.body, p.cta_label, p.cta_url, p.starts_at, p.ends_at,
           p.priority, p.dismissible, p.min_app_version
    from public.app_promotions p
    where p.is_active
      and p.starts_at <= now()
      and p.ends_at > now()
      and p.platform in ('all', coalesce(lower(p_platform), 'all'))
      and (p.audience = 'all' or (p.audience = 'paid' and v_paid) or (p.audience = 'free' and not v_paid))
    order by p.priority desc, p.ends_at asc
    limit 10;
end;
$$;

revoke all on function public.active_app_promotions(text, text) from public, anon;
grant execute on function public.active_app_promotions(text, text) to authenticated, service_role;

commit;
