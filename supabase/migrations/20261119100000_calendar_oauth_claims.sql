-- Calendar sign-in claim tickets.
--
-- The provider redirect that finishes a calendar connection is an
-- unauthenticated browser request, so it cannot tell whose account should
-- receive the calendar. The callback parks the encrypted tokens here under a
-- random ticket; the signed-in app claims it, and the function refuses the claim
-- unless the caller is the user the sign-in was started for.

begin;

create table if not exists public.calendar_oauth_claims (
  ticket_hash text primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  provider text not null check (provider in ('google', 'microsoft')),
  provider_account_id text not null,
  account_email text not null,
  scopes text not null default '',
  -- Null when the provider omitted a refresh token on a repeat consent.
  refresh_token_encrypted text,
  expires_at timestamptz not null,
  created_at timestamptz not null default now()
);

create index if not exists calendar_oauth_claims_expiry on public.calendar_oauth_claims (expires_at);
create index if not exists calendar_oauth_claims_user on public.calendar_oauth_claims (user_id);

alter table public.calendar_oauth_claims enable row level security;
revoke all on public.calendar_oauth_claims from public, anon, authenticated;
grant all on public.calendar_oauth_claims to service_role;

commit;
