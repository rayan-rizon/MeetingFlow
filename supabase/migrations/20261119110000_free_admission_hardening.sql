-- Free-tier admission: the read-only check no longer writes, and an old refusal
-- no longer outlives the reason for it.
--
--  * check_my_free_admission() is callable by any signed-in account, yet it ran
--    the recording path: any account could insert unbounded device rows, squat
--    arbitrary device ids for the month, and leave an 'email_required' row that
--    was never replaced after verification (so the account never counted
--    against its device and a second Free account was admitted).
--  * duplicate-email refusals returned before being recorded, so support's
--    admin_clear_free_refusal had nothing to clear.
--  * the mailbox grant was written before the device limit was checked, so a
--    refused account still burned its mailbox for the month.

begin;

create or replace function public.admit_free_usage_core(p_user_id uuid, p_device_id text, p_record boolean)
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
  v_mailbox_hash text;
  v_mailbox_owner uuid;
begin
  select e.plan_id into v_plan from public.billing_entitlement(p_user_id) e;
  if coalesce(v_plan, 'free') <> 'free' then
    return null;
  end if;

  -- Optional client identifier is an abuse signal, not attested identity.
  v_hash := encode(extensions.digest('meetingflow-device:' || coalesce(nullif(btrim(p_device_id), ''), p_user_id::text), 'sha256'), 'hex');

  if exists (select 1 from public.free_usage_admissions where user_id = p_user_id
      and period_start = v_period and admin_override) then return null; end if;

  -- Already admitted on this device this month, under the mailbox rule: done.
  -- Without this every Free request re-scanned auth.users. Refusals are not
  -- cached, so verifying an email or an admin override takes effect at once.
  if exists (select 1 from public.free_usage_admissions a
             where a.user_id = p_user_id and a.period_start = v_period
               and a.device_hash = v_hash and a.verdict is null)
     and exists (select 1 from public.free_mailbox_grants g
                 where g.user_id = p_user_id and g.period_start = v_period) then
    return null;
  end if;

  -- First Free use of this device this month: decide once, serialized per
  -- device so two accounts starting together cannot both take the slot.
  if p_record then
    perform pg_advisory_xact_lock(hashtextextended('free-device:' || v_hash, 0));
  end if;

  select lower(u.email), u.created_at into v_email, v_created
  from auth.users u where u.id = p_user_id and u.email_confirmed_at is not null;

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
      and u.email_confirmed_at is not null
      and u.created_at < v_created
      and public.normalized_email(u.email) = public.normalized_email(v_email)
  ) then
    v_verdict := 'duplicate_email';
  else
    v_mailbox_hash := encode(extensions.digest('meetingflow-mailbox:' || public.normalized_email(v_email), 'sha256'), 'hex');
    if p_record then
      perform pg_advisory_xact_lock(hashtextextended('free-mailbox:' || v_mailbox_hash, 0));
    end if;
    select user_id into v_mailbox_owner from public.free_mailbox_grants
      where mailbox_hash = v_mailbox_hash and period_start = v_period;
    if found and v_mailbox_owner <> p_user_id then
      -- Recorded like every other refusal, so support can clear it.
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
      elsif p_record then
        -- Only an admitted account takes the mailbox for the month.
        insert into public.free_mailbox_grants(mailbox_hash, period_start, user_id)
          values(v_mailbox_hash, v_period, p_user_id) on conflict do nothing;
      end if;
    end if;
  end if;

  if p_record then
    -- A refusal is re-decided on every request, so it must be replaceable: an
    -- 'email_required' row has to become an admission once the email is verified.
    -- An admission and an admin override are never overwritten.
    insert into public.free_usage_admissions (user_id, period_start, device_hash, verdict)
    values (p_user_id, v_period, v_hash, v_verdict)
    on conflict (user_id, period_start, device_hash) do update
      set verdict = excluded.verdict
      where public.free_usage_admissions.verdict is not null
        and not public.free_usage_admissions.admin_override;
  end if;

  return v_verdict;
end;
$$;

revoke all on function public.admit_free_usage_core(uuid, text, boolean) from public, anon, authenticated;
grant execute on function public.admit_free_usage_core(uuid, text, boolean) to service_role;

create or replace function public.admit_free_usage(p_user_id uuid, p_device_id text)
returns text
language sql
security definer
set search_path = public, pg_temp
as $$ select public.admit_free_usage_core(p_user_id, p_device_id, true) $$;

revoke all on function public.admit_free_usage(uuid, text) from public, anon, authenticated;
grant execute on function public.admit_free_usage(uuid, text) to service_role;

-- Read-only: tells the app its standing without recording anything.
create or replace function public.check_my_free_admission(p_device_id text)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $$
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '42501';
  end if;
  return public.admit_free_usage_core(auth.uid(), left(coalesce(p_device_id, ''), 200), false);
end;
$$;

revoke all on function public.check_my_free_admission(text) from public, anon;
grant execute on function public.check_my_free_admission(text) to authenticated;

commit;
