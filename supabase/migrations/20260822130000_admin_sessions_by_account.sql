-- One row per account for the /admin/sessions log.
--
-- The log paged through `user_sessions` directly, newest first, which meant an
-- account that ran four meetings occupied four rows that differed only in a
-- question count. At any real volume the page becomes one person repeated
-- forty times and the question it should answer — who is actually using this,
-- and how hard — cannot be read off it at all.
--
-- Aggregating in Postgres rather than in the route matters: the totals have to
-- cover every meeting an account has ever run, not just the ones that happened
-- to land on the page being rendered. Grouping a page of forty rows in
-- JavaScript would produce per-page totals that change as you paginate.
--
-- Follows the conventions in 20260810120000_admin_roles_and_analytics.sql:
-- SECURITY DEFINER, an explicit is_staff() check, pinned search_path, execute
-- revoked from public and anon before being granted.

create or replace function public.admin_session_accounts(
  p_type     text default null,
  p_limit    integer default 40,
  p_offset   integer default 0,
  p_recent   integer default 8
)
returns table (
  user_id        uuid,
  email          text,
  full_name      text,
  meetings       bigint,
  questions      bigint,
  minutes        bigint,
  avg_minutes    numeric,
  density        numeric,
  meeting_types  text[],
  first_at       timestamptz,
  last_at        timestamptz,
  recent         jsonb
)
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if not public.is_staff() then
    raise exception 'Not authorised';
  end if;

  return query
  with scoped as (
    select s.*
    from public.user_sessions s
    where p_type is null or s.meeting_type = p_type
  ),
  totals as (
    select
      s.user_id                                    as uid,
      count(*)                                     as meetings,
      coalesce(sum(s.question_count), 0)           as questions,
      coalesce(sum(s.duration_minutes), 0)         as minutes,
      min(s.created_at)                            as first_at,
      max(s.created_at)                            as last_at,
      array_agg(distinct coalesce(s.meeting_type, 'General')) as meeting_types
    from scoped s
    group by s.user_id
  )
  select
    t.uid,
    p.email,
    p.full_name,
    t.meetings,
    t.questions,
    t.minutes,
    -- Rounded here so every caller reports the same number; the route should
    -- not be re-deriving an average from two columns it also displays.
    round(t.minutes::numeric / nullif(t.meetings, 0), 1) as avg_minutes,
    -- Questions per ten minutes of meeting. Density says more about how hard
    -- the assistant worked than a raw count: three questions in five minutes
    -- and three in an hour are not the same event. Null when no measurable
    -- time was recorded, rather than a misleading zero.
    round((t.questions::numeric / nullif(t.minutes, 0)) * 10, 1) as density,
    t.meeting_types,
    t.first_at,
    t.last_at,
    -- The account's most recent meetings, so the row can expand without a
    -- second round trip per account.
    coalesce(
      (
        select jsonb_agg(r)
        from (
          select
            s.id,
            coalesce(s.meeting_type, 'General') as meeting_type,
            coalesce(s.question_count, 0)       as question_count,
            coalesce(s.duration_minutes, 0)     as duration_minutes,
            s.created_at
          from scoped s
          where s.user_id = t.uid
          order by s.created_at desc
          limit greatest(p_recent, 1)
        ) r
      ),
      '[]'::jsonb
    ) as recent
  from totals t
  left join public.profiles p on p.id = t.uid
  order by t.last_at desc nulls last
  limit greatest(p_limit, 1)
  offset greatest(p_offset, 0);
end;
$$;

revoke all on function public.admin_session_accounts(text, integer, integer, integer)
  from public, anon;
grant execute on function public.admin_session_accounts(text, integer, integer, integer)
  to authenticated, service_role;

-- Distinct accounts, for the pager. `count(distinct user_id)` over the whole
-- table cannot be derived from a page of results.
create or replace function public.admin_session_account_count(
  p_type text default null
)
returns bigint
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_count bigint;
begin
  if not public.is_staff() then
    raise exception 'Not authorised';
  end if;

  select count(distinct s.user_id) into v_count
  from public.user_sessions s
  where p_type is null or s.meeting_type = p_type;

  return coalesce(v_count, 0);
end;
$$;

revoke all on function public.admin_session_account_count(text) from public, anon;
grant execute on function public.admin_session_account_count(text) to authenticated, service_role;

-- Both functions group and sort by these.
create index if not exists user_sessions_user_created_idx
  on public.user_sessions (user_id, created_at desc);
create index if not exists user_sessions_meeting_type_idx
  on public.user_sessions (meeting_type);
