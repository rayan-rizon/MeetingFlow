-- First-party software adoption. No IPs, hardware IDs, audio or transcripts.
-- Download requests are not completed downloads; app check-ins are self-reported.
create table public.software_downloads (
  event_id uuid primary key,
  platform text not null check (platform in ('mac', 'windows')),
  architecture text not null check (architecture in ('arm64', 'x64')),
  version text check (length(version) between 1 and 64),
  channel text not null check (channel in ('stable', 'beta')),
  artifact_path text not null check (length(artifact_path) between 1 and 300),
  created_at timestamptz not null default now()
);
create index software_downloads_created_idx on public.software_downloads(created_at desc);
alter table public.software_downloads enable row level security;
revoke all on public.software_downloads from public, anon, authenticated;
grant select, insert on public.software_downloads to service_role;

create table public.software_installations (
  user_id uuid not null references auth.users(id) on delete cascade,
  installation_id uuid not null,
  platform text not null check (platform in ('mac', 'windows')),
  architecture text not null check (architecture in ('arm64', 'x64')),
  version text not null check (length(version) between 1 and 64),
  build text not null check (length(build) between 1 and 64),
  channel text not null check (channel in ('stable', 'beta')),
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  primary key (user_id, installation_id)
);
create index software_installations_seen_idx on public.software_installations(last_seen desc);
alter table public.software_installations enable row level security;
revoke all on public.software_installations from public, anon, authenticated;

create table public.software_activity_daily (
  user_id uuid not null,
  installation_id uuid not null,
  day date not null default (now() at time zone 'UTC')::date,
  platform text not null,
  architecture text not null,
  version text not null,
  build text not null,
  channel text not null,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  primary key (user_id, installation_id, day, version, build),
  foreign key (user_id, installation_id) references public.software_installations on delete cascade
);
create index software_activity_daily_seen_idx on public.software_activity_daily(last_seen desc, user_id);
alter table public.software_activity_daily enable row level security;
revoke all on public.software_activity_daily from public, anon, authenticated;

-- Narrow writer: caller supplies build facts, identity and timestamps come from
-- Auth/database. No direct table writes. Debounced, capped and serialized per user.
create function public.record_software_activity(p_installation_id uuid, p_platform text,
  p_architecture text, p_version text, p_build text, p_channel text)
returns boolean language plpgsql security definer set search_path = '' as $$
declare v_user uuid := auth.uid(); v_now timestamptz := now();
begin
  if v_user is null then raise exception 'forbidden' using errcode = '42501'; end if;
  if p_installation_id is null or p_platform is null or p_platform not in ('mac', 'windows')
    or p_architecture is null or p_architecture not in ('arm64', 'x64')
    or p_channel is null or p_channel not in ('stable', 'beta')
    or p_version is null or p_version !~ '^[A-Za-z0-9][A-Za-z0-9._+\-]{0,63}$'
    or p_build is null or p_build !~ '^[A-Za-z0-9][A-Za-z0-9._+\-]{0,63}$' then
    raise exception 'invalid software metadata' using errcode = '22023';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended('software:' || v_user::text, 0));
  if exists (select 1 from public.software_installations where user_id=v_user
    and installation_id=p_installation_id and last_seen > v_now - interval '5 minutes') then return true; end if;
  if not exists (select 1 from public.software_installations where user_id=v_user and installation_id=p_installation_id)
    and (select count(*) from public.software_installations where user_id=v_user) >= 50 then
    raise exception 'installation limit reached' using errcode = '54000';
  end if;
  insert into public.software_installations(user_id,installation_id,platform,architecture,version,build,channel)
    values(v_user,p_installation_id,p_platform,p_architecture,p_version,p_build,p_channel)
    on conflict(user_id,installation_id) do update set platform=excluded.platform,
      architecture=excluded.architecture,version=excluded.version,build=excluded.build,
      channel=excluded.channel,last_seen=v_now;
  insert into public.software_activity_daily(user_id,installation_id,platform,architecture,version,build,channel)
    values(v_user,p_installation_id,p_platform,p_architecture,p_version,p_build,p_channel)
    on conflict(user_id,installation_id,day,version,build) do update set last_seen=v_now;
  return true;
end;
$$;
revoke all on function public.record_software_activity(uuid,text,text,text,text,text) from public,anon;
grant execute on function public.record_software_activity(uuid,text,text,text,text,text) to authenticated;

create function public.admin_software_adoption(p_days integer default 30, p_user uuid default null)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare v_from timestamptz := now() - make_interval(days => greatest(1,least(coalesce(p_days,30),90)));
  v_result jsonb;
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode='42501'; end if;
  with downloads as (
    select * from public.software_downloads where created_at >= v_from and p_user is null
  ), activity as (
    select * from public.software_activity_daily where last_seen >= v_from and (p_user is null or user_id=p_user)
  ), installs as (
    select * from public.software_installations where p_user is null or user_id=p_user
  ), latest as (
    select i.* from installs i where exists (select 1 from activity a
      where a.user_id=i.user_id and a.installation_id=i.installation_id)
  ), versions as (
    select platform,architecture,version,build,channel,count(distinct user_id) users,
      count(distinct installation_id) devices,max(last_seen) last_seen
    from latest group by platform,architecture,version,build,channel
  ), download_versions as (
    select platform,architecture,version,channel,count(*) requests
    from downloads group by platform,architecture,version,channel
  ), days as (
    select generate_series((v_from at time zone 'UTC')::date,(now() at time zone 'UTC')::date,interval '1 day')::date as day
  ), accounts as (
    select i.user_id,count(distinct i.installation_id) devices,min(i.first_seen) first_seen,max(i.last_seen) last_seen
    from installs i group by i.user_id order by max(i.last_seen) desc limit 50
  )
  select jsonb_build_object(
    'generated_at',now(),'from',v_from,
    'totals',jsonb_build_object(
      'download_requests',(select count(*) from downloads),
      'app_users',(select count(distinct user_id) from installs),
      'devices',(select count(distinct installation_id) from installs),
      'active_24h',(select count(distinct user_id) from activity where last_seen >= now()-interval '24 hours'),
      'active_7d',(select count(distinct user_id) from public.software_activity_daily where last_seen >= now()-interval '7 days' and (p_user is null or user_id=p_user)),
      'active_window',(select count(distinct user_id) from activity),
      'meeting_users',(select count(distinct user_id) from public.user_sessions where created_at >= v_from and (p_user is null or user_id=p_user))
    ),
    'platforms',(select coalesce(jsonb_agg(jsonb_build_object('platform',p.platform,
      'download_requests',(select count(*) from downloads d where d.platform=p.platform),
      'active_users',(select count(distinct user_id) from activity a where a.platform=p.platform),
      'devices',(select count(distinct installation_id) from installs i where i.platform=p.platform))), '[]'::jsonb)
      from (values('mac'),('windows')) p(platform)),
    'versions',(select coalesce(jsonb_agg(to_jsonb(v) order by v.users desc,v.last_seen desc),'[]'::jsonb) from versions v),
    'download_versions',(select coalesce(jsonb_agg(to_jsonb(d) order by d.requests desc),'[]'::jsonb) from download_versions d),
    'daily',(select coalesce(jsonb_agg(jsonb_build_object('day',d.day,
      'downloads',(select count(*) from downloads r where (r.created_at at time zone 'UTC')::date=d.day),
      'users',(select count(distinct user_id) from activity a where a.day=d.day)) order by d.day),'[]'::jsonb) from days d),
    'accounts',(select coalesce(jsonb_agg(to_jsonb(a) || jsonb_build_object('email',u.email,'full_name',p.full_name) order by a.last_seen desc),'[]'::jsonb)
      from accounts a join auth.users u on u.id=a.user_id left join public.profiles p on p.id=a.user_id)
  ) into v_result;
  return v_result;
end;
$$;
revoke all on function public.admin_software_adoption(integer,uuid) from public,anon;
grant execute on function public.admin_software_adoption(integer,uuid) to authenticated;

create function public.prune_software_analytics()
returns void language sql security definer set search_path = '' as $$
  delete from public.software_downloads where created_at < now()-interval '180 days';
  delete from public.software_activity_daily where last_seen < now()-interval '180 days';
$$;
revoke all on function public.prune_software_analytics() from public,anon,authenticated;
grant execute on function public.prune_software_analytics() to service_role;
select cron.schedule('meeting-flow-prune-software-analytics','37 3 * * *',
  $$select public.prune_software_analytics();$$);
