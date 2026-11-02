-- One database round trip for a live lane's admission (2026-11-01).
--
-- flux-relay used to call admit_free_usage and then start_deepgram_stream_usage_lease,
-- back to back, on every lane connect, idle resume and 110 s session renewal.
-- On the Nano database host each call stalls for seconds at random (swap
-- thrashing), and production logs showed every slow lane start (3-20 s) spent
-- that time in these two calls while the speech provider socket sat ready. One
-- call halves the exposure and keeps the order: a Free-tier refusal still
-- happens before any lease exists, in the same transaction.
--
-- A refusal comes back as `refusal` with no lease; otherwise `refusal` is null
-- and the lease columns are exactly start_deepgram_stream_usage_lease's.
create or replace function public.start_admitted_stream_usage_lease(
  p_user_id uuid,
  p_device_id text,
  p_model text,
  p_lane_count integer,
  p_lane text
)
returns table(
  refusal text,
  allowed boolean,
  lease_id uuid,
  reserved_credits double precision,
  expires_at timestamp with time zone,
  credits_used double precision,
  credit_limit integer
)
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_refusal text;
begin
  v_refusal := public.admit_free_usage(p_user_id, left(coalesce(p_device_id, ''), 200));
  if v_refusal is not null then
    return query select v_refusal, false, null::uuid, null::double precision,
      null::timestamp with time zone, null::double precision, null::integer;
    return;
  end if;

  return query
    select null::text, l.allowed, l.lease_id, l.reserved_credits, l.expires_at,
           l.credits_used, l.credit_limit
    from public.start_deepgram_stream_usage_lease(p_user_id, p_model, p_lane_count, p_lane) l;
end;
$function$;

revoke all on function public.start_admitted_stream_usage_lease(uuid, text, text, integer, text)
  from public, anon, authenticated;
grant execute on function public.start_admitted_stream_usage_lease(uuid, text, text, integer, text)
  to service_role;
