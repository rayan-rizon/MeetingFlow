-- Acquisition is descriptive analytics, never an authorization or billing input.
create table public.signup_acquisition (
  user_id uuid primary key references auth.users(id) on delete cascade,
  channel text not null check (channel in (
    'organic_search', 'paid_search', 'social', 'paid_social', 'ai', 'email',
    'referral', 'display', 'affiliate', 'other', 'direct'
  )),
  recorded_at timestamptz not null default now()
);
alter table public.signup_acquisition enable row level security;
revoke all on public.signup_acquisition from public, anon, authenticated;

-- Email signup evidence arrives with the Auth INSERT, before confirmation.
create function public.capture_email_signup_channel()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.raw_user_meta_data->>'signup_channel' in (
    'organic_search', 'paid_search', 'social', 'paid_social', 'ai', 'email',
    'referral', 'display', 'affiliate', 'other', 'direct'
  ) then
    insert into public.signup_acquisition(user_id, channel)
      values (new.id, new.raw_user_meta_data->>'signup_channel')
      on conflict (user_id) do nothing;
  end if;
  return new;
end;
$$;
revoke all on function public.capture_email_signup_channel() from public, anon, authenticated;
create trigger capture_email_signup_channel after insert on auth.users
for each row execute function public.capture_email_signup_channel();

-- OAuth has no signup metadata parameter. Only a newly created account can
-- record its own channel at callback; existing users and later visits are ignored.
create function public.record_signup_channel(p_channel text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  if p_channel not in ('organic_search', 'paid_search', 'social', 'paid_social', 'ai',
    'email', 'referral', 'display', 'affiliate', 'other', 'direct') or p_channel is null then
    return;
  end if;
  insert into public.signup_acquisition(user_id, channel)
    select u.id, p_channel from auth.users u
    where u.id = auth.uid() and u.created_at >= now() - interval '10 minutes'
    on conflict (user_id) do nothing;
end;
$$;
revoke all on function public.record_signup_channel(text) from public, anon;
grant execute on function public.record_signup_channel(text) to authenticated;

-- Keep the original RPC intact for older web releases.
create function public.admin_recent_signups_v2(p_limit integer default 8)
returns table (
  user_id uuid, email text, full_name text, created_at timestamptz,
  verified boolean, country_code text, plan_name text, paid boolean,
  onboarded boolean, requests bigint, sessions bigint, signup_channel text
)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  return query
    select r.*, a.channel from public.admin_recent_signups(p_limit) r
    left join public.signup_acquisition a on a.user_id = r.user_id
    order by r.created_at desc;
end;
$$;
revoke all on function public.admin_recent_signups_v2(integer) from public, anon;
grant execute on function public.admin_recent_signups_v2(integer) to authenticated, service_role;
