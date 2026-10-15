-- An upgrade during generation takes effect in the same billing period,
-- just as the legacy settlement RPC did. A rollover still belongs to the
-- original period and its captured allowance.
begin;
create or replace function public.finalize_ai_usage(p_request_id uuid)
returns void language plpgsql security definer set search_path=public,pg_temp as $$
declare r public.ai_usage_reservations; v_delta float8; v_used float8; v_overdraft float8;
  v_pack float8; v_limit integer; e record; v_over float8:=0; v_pack_change float8:=0; v_over_change float8:=0;
begin
  select * into r from public.ai_usage_reservations where request_id=p_request_id for update;
  if not found or r.state<>'ready' then return; end if;
  select s.total_credits,s.overdraft_credits into strict v_used,v_overdraft from public.usage_summaries s
    where s.user_id=r.user_id and s.period_start=r.period_start for update;
  select b.available_credits into strict v_pack from public.credit_pack_balances b where b.user_id=r.user_id for update;
  select * into e from public.billing_entitlement(r.user_id);
  v_limit:=case when e.period_start=r.period_start then e.credit_limit else r.credit_limit end;
  v_delta:=r.measured_credits-r.reserved_credits;
  if v_delta<0 then
    if v_limit>=0 then
      v_over:=least(-v_delta,greatest(0,v_used-v_limit));
      v_over_change:=-least(v_over,v_overdraft);
      v_pack_change:=v_over+v_over_change;
    end if;
  elsif v_delta>0 and v_limit>=0 then
    v_over:=greatest(0,v_used+v_delta-v_limit)-greatest(0,v_used-v_limit);
    v_pack_change:=-least(v_over,v_pack);
    v_over_change:=v_over+v_pack_change;
  end if;
  if v_delta<>0 then
    update public.usage_summaries set total_credits=greatest(0,total_credits+v_delta),
      overdraft_credits=greatest(0,overdraft_credits+v_over_change),updated_at=now()
      where user_id=r.user_id and period_start=r.period_start;
    if v_pack_change<>0 then
      update public.credit_pack_balances set available_credits=available_credits+v_pack_change,updated_at=now() where user_id=r.user_id;
    end if;
  end if;
  if r.outcome<>'refunded' then
    insert into public.usage_logs(user_id,request_type,ai_model,tokens_in,tokens_out,duration_seconds,credit_cost,idempotency_key,created_at)
      values(r.user_id,r.request_type,r.model,r.tokens_in,r.tokens_out,r.duration_seconds,r.measured_credits,r.request_id,r.created_at);
    update public.usage_summaries set total_minutes=total_minutes+r.duration_seconds/60.0,
      total_requests=total_requests+1,total_tokens_in=total_tokens_in+r.tokens_in,total_tokens_out=total_tokens_out+r.tokens_out,
      updated_at=now() where user_id=r.user_id and period_start=r.period_start;
  end if;
  update public.ai_usage_reservations set state=r.outcome,completed_at=now(),last_error=null where request_id=r.request_id;
end $$;
commit;
