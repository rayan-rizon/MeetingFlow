begin;
do $$
declare uid uuid; n int;
begin
 select id into uid from auth.users limit 1;
 if uid is null then raise exception 'A fixture user is required'; end if;
 perform public.record_confirmed_purchase(jsonb_build_object('transaction_id','in_MeetingFlowTrackingProbe',
 'user_id',uid,'product_id','pro','purchase_type','subscription','amount_cents',1990,'currency','USD','occurred_at',now()));
 perform public.record_confirmed_purchase(jsonb_build_object('transaction_id','in_MeetingFlowTrackingProbe',
 'user_id',uid,'product_id','pro','purchase_type','subscription','amount_cents',1990,'currency','USD','occurred_at',now()));
 select count(*) into n from public.confirmed_purchases where transaction_id='in_MeetingFlowTrackingProbe';
 if n<>1 then raise exception 'duplicate payment was counted'; end if;
 if has_table_privilege('anon','public.confirmed_purchases','SELECT') or has_table_privilege('authenticated','public.confirmed_purchases','INSERT')
 or has_function_privilege('authenticated','public.record_confirmed_purchase(jsonb)','EXECUTE') then raise exception 'billing writer exposed'; end if;
 if has_table_privilege('authenticated','public.purchase_event_outbox','SELECT') then raise exception 'outbox exposed'; end if;
 insert into public.purchase_tracking_preferences(user_id,analytics,marketing,ga_client_id,fbp,updated_at)
 values(uid,true,true,'123.456','fb.1.1791890000000.123',now())
 on conflict(user_id) do update set analytics=true,marketing=true,ga_client_id='123.456',fbp='fb.1.1791890000000.123',updated_at=now();
 perform public.record_confirmed_purchase(jsonb_build_object('transaction_id','in_MeetingFlowHistoricalProbe',
 'user_id',uid,'product_id','pro','purchase_type','subscription','amount_cents',1990,'currency','USD','occurred_at',now()-interval '1 day'));
 if exists(select 1 from public.purchase_event_outbox where transaction_id='in_MeetingFlowHistoricalProbe') then raise exception 'historical export leaked'; end if;
 perform public.record_confirmed_purchase(jsonb_build_object('transaction_id','pi_MeetingFlowConsentedProbe',
 'user_id',uid,'product_id','pack','purchase_type','credit_pack','amount_cents',900,'currency','USD','occurred_at',now()+interval '1 second'));
 select count(*) into n from public.purchase_event_outbox where transaction_id='pi_MeetingFlowConsentedProbe';
 if n<>2 then raise exception 'consented destinations not queued'; end if;
end $$;
rollback;
