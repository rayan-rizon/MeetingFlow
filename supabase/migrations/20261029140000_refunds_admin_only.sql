-- Refunds are requested by email only. A self-serve request button made asking
-- for money back a one-click habit, so customers no longer file requests; an
-- admin opens one from a payment. The automatic policy check is unchanged.
--
-- The customer RPCs are dropped rather than hidden, so the request cannot be
-- filed through the API either. Requests already in the table stay.
begin;

drop function if exists public.request_refund(text, text, text);
drop function if exists public.my_refund_overview();

drop policy if exists refund_requests_owner_or_staff on public.refund_requests;
create policy refund_requests_staff on public.refund_requests for select to authenticated
  using ((select public.is_staff()));

/*
 * Finds the payments an email request is about: by transaction id, or by the
 * account's email (last 120 days, newest first). Each comes with its policy
 * check, so the admin can decide from the search result.
 */
create function public.admin_find_payments(p_query text)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $$
declare
  v_query text := lower(btrim(coalesce(p_query, '')));
  v_result jsonb;
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  if v_query = '' then return '[]'::jsonb; end if;

  select coalesce(jsonb_agg(public.admin_check_refund(t.transaction_id) order by t.occurred_at desc), '[]'::jsonb)
    into v_result
  from (
    select c.transaction_id, c.occurred_at
    from public.confirmed_purchases c
    where c.transaction_id = btrim(p_query)
       or (position('@' in v_query) > 0
           and c.user_id = (select u.id from auth.users u where lower(u.email) = v_query limit 1)
           and c.occurred_at > now() - interval '120 days')
    order by c.occurred_at desc
    limit 10
  ) t;
  return v_result;
end;
$$;
revoke all on function public.admin_find_payments(text) from public, anon;
grant execute on function public.admin_find_payments(text) to authenticated;

commit;
