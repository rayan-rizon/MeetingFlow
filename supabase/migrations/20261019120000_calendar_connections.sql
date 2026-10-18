-- Read-only Google / Outlook calendar connections.
--
-- The desktop apps never see a provider token: the refresh token is encrypted
-- by the `calendar-oauth` function and only the service role can read the
-- table. Clients learn what is connected through `calendar_connection_summaries`,
-- which returns no secrets. Deleting the auth user cascades to every row.

create table public.calendar_connections (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null check (provider in ('google', 'microsoft')),
  -- The provider's stable id for the account (OIDC `sub`), not the email,
  -- which can change.
  provider_account_id text not null,
  account_email text not null,
  refresh_token_encrypted text not null,
  scopes text not null default '',
  status text not null default 'active' check (status in ('active', 'needs_reauth')),
  connected_at timestamptz not null default now(),
  last_synced_at timestamptz,
  unique (user_id, provider, provider_account_id)
);

create index calendar_connections_user on public.calendar_connections (user_id);

alter table public.calendar_connections enable row level security;
revoke all on public.calendar_connections from public, anon, authenticated;
grant all on public.calendar_connections to service_role;

/* What the apps may see of their own connections: never the token. */
create function public.calendar_connection_summaries()
returns table (
  id uuid,
  provider text,
  account_email text,
  status text,
  connected_at timestamptz,
  last_synced_at timestamptz
)
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select c.id, c.provider, c.account_email, c.status, c.connected_at, c.last_synced_at
  from public.calendar_connections c
  where c.user_id = auth.uid()
  order by c.connected_at;
$$;

revoke all on function public.calendar_connection_summaries() from public, anon;
grant execute on function public.calendar_connection_summaries() to authenticated;
