-- Free-tier abuse guard, without a captcha.
--
-- The Free allowance was per account, and an account costs an email address,
-- so one person with a mailbox of aliases held as many Free allowances as
-- they cared to create. Free credits are now admitted per device and per
-- real mailbox:
--
--   * one Free account per device per calendar month (the first to use Free
--     credits on the machine that month holds it). Paid plans never pass
--     through here, so a shared computer only limits a second Free account;
--   * no Free credits for disposable-email domains, nor for a Gmail-style
--     alias (`+tag`, dots) of an older account.
--
-- The desktop apps send a hardware identifier; only its SHA-256 is stored.
-- A verdict is decided once per account, device and month and then read back
-- from the primary key, so the per-request cost is one index lookup.

create table if not exists public.free_usage_admissions (
  user_id uuid not null,
  period_start date not null,
  device_hash text not null,
  verdict text,
  created_at timestamptz not null default now(),
  primary key (user_id, period_start, device_hash)
);
-- Deliberately no foreign key to auth.users: deleting an account and signing
-- up again must not hand the device a fresh Free allowance.
create index if not exists free_usage_admissions_device_idx
  on public.free_usage_admissions (device_hash, period_start);

alter table public.free_usage_admissions enable row level security;
revoke all on public.free_usage_admissions from anon, authenticated;

create table if not exists public.blocked_email_domains (
  domain text primary key,
  created_at timestamptz not null default now()
);
alter table public.blocked_email_domains enable row level security;
revoke all on public.blocked_email_domains from anon, authenticated;

insert into public.blocked_email_domains (domain) values
  ('mailinator.com'), ('guerrillamail.com'), ('guerrillamail.net'), ('guerrillamail.org'),
  ('guerrillamailblock.com'), ('sharklasers.com'), ('grr.la'), ('pokemail.net'),
  ('10minutemail.com'), ('10minutemail.net'), ('20minutemail.com'), ('tempmail.com'),
  ('temp-mail.org'), ('temp-mail.io'), ('tempmail.net'), ('tempmailo.com'), ('tempr.email'),
  ('throwawaymail.com'), ('yopmail.com'), ('yopmail.net'), ('yopmail.fr'), ('getnada.com'),
  ('nada.email'), ('dispostable.com'), ('maildrop.cc'), ('mailnesia.com'), ('mintemail.com'),
  ('mohmal.com'), ('emailondeck.com'), ('fakeinbox.com'), ('trashmail.com'), ('trashmail.de'),
  ('trashmail.net'), ('mytemp.email'), ('burnermail.io'), ('spamgourmet.com'), ('mailcatch.com'),
  ('moakt.com'), ('tempinbox.com'), ('discard.email'), ('discardmail.com'), ('fakemail.net'),
  ('emailfake.com'), ('email-fake.com'), ('generator.email'), ('inboxkitten.com'), ('mail.tm'),
  ('mail.gw'), ('tmail.ws'), ('tmpmail.org'), ('tmpmail.net'), ('byom.de'), ('spambog.com'),
  ('spam4.me'), ('mailpoof.com'), ('linshiyouxiang.net'), ('cmail.club'), ('dropmail.me'),
  ('1secmail.com'), ('1secmail.org'), ('1secmail.net'), ('vjuum.com'), ('laafd.com'),
  ('txcct.com'), ('rteet.com'), ('dpptd.com'), ('kzccv.com'), ('qiott.com'), ('wuuvo.com'),
  ('icznn.com'), ('ezztt.com'), ('fexpost.com'), ('fexbox.org'), ('mailbox.in.ua'),
  ('rover.info'), ('chitthi.in'), ('fextemp.com'), ('any.pink'), ('merepost.com'),
  ('emltmp.com'), ('tempmail.plus'), ('mailto.plus'), ('fexbox.ru'), ('mail7.io'),
  ('mailsac.com'), ('harakirimail.com'), ('armyspy.com'), ('cuvox.de'), ('dayrep.com'),
  ('einrot.com'), ('fleckens.hu'), ('gustr.com'), ('jourrapide.com'), ('rhyta.com'),
  ('superrito.com'), ('teleworm.us')
on conflict (domain) do nothing;

-- Collapses the aliases one mailbox can hand out: `+tags` everywhere, and dots
-- for Gmail, which ignores them.
create or replace function public.normalized_email(p_email text)
returns text
language sql
immutable
set search_path = public, pg_temp
as $$
  select case
    when p_email is null or position('@' in p_email) = 0 then lower(p_email)
    when lower(split_part(p_email, '@', 2)) in ('gmail.com', 'googlemail.com') then
      replace(split_part(lower(split_part(p_email, '@', 1)), '+', 1), '.', '') || '@gmail.com'
    else
      split_part(lower(split_part(p_email, '@', 1)), '+', 1) || '@' || lower(split_part(p_email, '@', 2))
  end;
$$;

-- Returns NULL when the account may spend Free credits from this device, or
-- the refusal code otherwise. Paid entitlements return NULL immediately.
create or replace function public.admit_free_usage(p_user_id uuid, p_device_id text)
returns text
language plpgsql
security definer
set search_path = public, extensions, pg_temp
as $$
declare
  c_accounts_per_device constant integer := 1;
  v_plan text;
  v_period date := date_trunc('month', now())::date;
  v_hash text;
  v_verdict text;
  v_email text;
  v_created timestamptz;
  v_others integer;
begin
  select e.plan_id into v_plan from public.billing_entitlement(p_user_id) e;
  if coalesce(v_plan, 'free') <> 'free' then
    return null;
  end if;

  if coalesce(btrim(p_device_id), '') = '' then
    return 'device_required';
  end if;
  v_hash := encode(extensions.digest('meetingflow-device:' || btrim(p_device_id), 'sha256'), 'hex');

  select a.verdict into v_verdict
  from public.free_usage_admissions a
  where a.user_id = p_user_id and a.period_start = v_period and a.device_hash = v_hash;
  if found then
    return v_verdict;
  end if;

  -- First Free use of this device this month: decide once, serialized per
  -- device so two accounts starting together cannot both take the slot.
  perform pg_advisory_xact_lock(hashtextextended('free-device:' || v_hash, 0));

  select a.verdict into v_verdict
  from public.free_usage_admissions a
  where a.user_id = p_user_id and a.period_start = v_period and a.device_hash = v_hash;
  if found then
    return v_verdict;
  end if;

  select lower(u.email), u.created_at into v_email, v_created
  from auth.users u where u.id = p_user_id;

  if v_email is null then
    v_verdict := 'email_required';
  elsif exists (
    select 1 from public.blocked_email_domains d
    where d.domain = split_part(v_email, '@', 2)
  ) then
    v_verdict := 'disposable_email';
  elsif exists (
    select 1 from auth.users u
    where u.id <> p_user_id
      and u.created_at < v_created
      and public.normalized_email(u.email) = public.normalized_email(v_email)
  ) then
    v_verdict := 'duplicate_email';
  else
    select count(distinct a.user_id) into v_others
    from public.free_usage_admissions a
    where a.device_hash = v_hash
      and a.period_start = v_period
      and a.user_id <> p_user_id
      and a.verdict is null;
    if v_others >= c_accounts_per_device then
      v_verdict := 'free_device_limit';
    end if;
  end if;

  insert into public.free_usage_admissions (user_id, period_start, device_hash, verdict)
  values (p_user_id, v_period, v_hash, v_verdict)
  on conflict do nothing;

  return v_verdict;
end;
$$;

revoke all on function public.admit_free_usage(uuid, text) from public, anon, authenticated;
grant execute on function public.admit_free_usage(uuid, text) to service_role;
revoke all on function public.normalized_email(text) from public, anon, authenticated;
grant execute on function public.normalized_email(text) to service_role;

-- Support can lift a refusal (a household that shares one computer, a
-- mistaken domain) for the current month.
create or replace function public.admin_clear_free_refusal(p_user uuid)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $$
declare
  v_count integer;
begin
  if not public.is_admin() then
    raise exception 'forbidden' using errcode = '42501';
  end if;
  -- Turning the refusal into an admission, rather than deleting it, keeps the
  -- next request from re-running the same checks and refusing again.
  update public.free_usage_admissions
  set verdict = null
  where user_id = p_user
    and period_start = date_trunc('month', now())::date
    and verdict is not null;
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

revoke all on function public.admin_clear_free_refusal(uuid) from public, anon;
grant execute on function public.admin_clear_free_refusal(uuid) to authenticated, service_role;

-- One read for the admin "Billing & abuse" page.
create or replace function public.admin_billing_abuse_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_result jsonb;
begin
  if not public.is_staff() then
    raise exception 'forbidden' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'payment_issues', coalesce((
      select jsonb_agg(row_to_json(t) order by t.current_period_start desc nulls last)
      from (
        select us.user_id, u.email, us.plan_id, us.status, us.current_period_start,
               us.current_period_end, e.in_payment_grace, e.grace_ends_at, e.plan_id as effective_plan
        from public.user_subscriptions us
        join auth.users u on u.id = us.user_id
        cross join lateral public.billing_entitlement(us.user_id) e
        where us.status in ('past_due', 'unpaid', 'incomplete', 'paused')
        limit 200
      ) t), '[]'::jsonb),
    'renewal_overdue', coalesce((
      select jsonb_agg(row_to_json(t))
      from (
        select us.user_id, u.email, us.plan_id, us.status, us.current_period_end
        from public.user_subscriptions us
        join auth.users u on u.id = us.user_id
        where us.status in ('active', 'trialing')
          and us.current_period_end is not null
          and us.current_period_end < now()
        order by us.current_period_end
        limit 200
      ) t), '[]'::jsonb),
    'cancel_scheduled', coalesce((
      select jsonb_agg(row_to_json(t))
      from (
        select us.user_id, u.email, us.plan_id, us.current_period_end
        from public.user_subscriptions us
        join auth.users u on u.id = us.user_id
        where us.cancel_at_period_end and us.status in ('active', 'trialing', 'past_due')
        order by us.current_period_end
        limit 200
      ) t), '[]'::jsonb),
    'pack_reversals', coalesce((
      select jsonb_agg(row_to_json(t))
      from (
        select p.user_id, u.email, p.pack_id, p.credits_granted, p.credits_revoked,
               p.amount_cents, p.currency, p.revoked_at
        from public.credit_pack_purchases p
        left join auth.users u on u.id = p.user_id
        where p.credits_revoked > 0
        order by p.revoked_at desc
        limit 100
      ) t), '[]'::jsonb),
    'free_refusals', coalesce((
      select jsonb_object_agg(t.verdict, t.n)
      from (
        select a.verdict, count(*) as n
        from public.free_usage_admissions a
        where a.verdict is not null and a.period_start = date_trunc('month', now())::date
        group by a.verdict
      ) t), '{}'::jsonb),
    'refused_accounts', coalesce((
      select jsonb_agg(row_to_json(t))
      from (
        select a.user_id, u.email, a.verdict, a.created_at
        from public.free_usage_admissions a
        left join auth.users u on u.id = a.user_id
        where a.verdict is not null and a.period_start = date_trunc('month', now())::date
        order by a.created_at desc
        limit 100
      ) t), '[]'::jsonb),
    'shared_devices', coalesce((
      select jsonb_agg(row_to_json(t))
      from (
        select left(a.device_hash, 12) as device, count(distinct a.user_id) as accounts,
               min(a.created_at) as first_seen, max(a.created_at) as last_seen
        from public.free_usage_admissions a
        where a.created_at > now() - interval '90 days'
        group by a.device_hash
        having count(distinct a.user_id) > 1
        order by count(distinct a.user_id) desc
        limit 50
      ) t), '[]'::jsonb),
    'webhook_errors_7d', (
      select count(*) from public.provider_health_events h
      where h.component = 'stripe-webhook' and h.status = 'error'
        and h.created_at > now() - interval '7 days'),
    'webhook_ok_7d', (
      select count(*) from public.provider_health_events h
      where h.component = 'stripe-webhook' and h.status = 'ok'
        and h.created_at > now() - interval '7 days'),
    'webhook_recent_errors', coalesce((
      select jsonb_agg(row_to_json(t))
      from (
        select h.model as event_type, h.error_code, h.created_at
        from public.provider_health_events h
        where h.component = 'stripe-webhook' and h.status = 'error'
        order by h.created_at desc
        limit 20
      ) t), '[]'::jsonb)
  ) into v_result;

  return v_result;
end;
$$;

revoke all on function public.admin_billing_abuse_overview() from public, anon;
grant execute on function public.admin_billing_abuse_overview() to authenticated, service_role;
