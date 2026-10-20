-- Run after the basic sync migration. Synthetic data is rolled back; no signup/email.
begin;
insert into auth.users(id) values ('736bf4aa-83c0-4d96-a00d-f75b8d0de16c'),('9f54eb64-582f-4968-a163-f09a711b3cb6');
update public.user_subscriptions set plan_id='starter',status='active',current_period_start=now(),current_period_end=now()+interval '1 month' where user_id='736bf4aa-83c0-4d96-a00d-f75b8d0de16c';
do $$
declare u uuid := '736bf4aa-83c0-4d96-a00d-f75b8d0de16c'; other_u uuid := '9f54eb64-582f-4968-a163-f09a711b3cb6';
 p jsonb := '{"id":"cd8319c5-d5ad-4b64-95f4-985bb8104801","profileName":"Sync test","industry":"Tech","role":"Engineer","experienceLevel":"Mid-Level","meetingType":"Interview","tone":"Balanced","length":"Detailed & Thorough","useBulletPoints":true,"simpleLanguage":false,"extraContext":"Private test context","resumeText":"Private CV","companyName":"","jobDescription":"","jobPostURL":"","interviewLanguage":"en"}';
 r jsonb; n integer; blocked boolean := false; key text := 'profile:cd8319c5-d5ad-4b64-95f4-985bb8104801';
begin
  perform set_config('request.jwt.claim.sub',u::text,true);
  r := public.write_basic_sync(key,0,p);
  if (r->>'revision')::int<>1 or r->'payload'<>p then raise exception 'Create did not preserve the profile'; end if;
  r := public.write_basic_sync(key,1,p || '{"extraContext":"Edited on web"}'::jsonb);
  if (r->>'revision')::int<>2 then raise exception 'Revision did not advance'; end if;
  begin perform public.write_basic_sync(key,1,p); raise exception 'Stale device overwrote cloud'; exception when sqlstate 'PT409' then null; end;
  if (select payload->>'extraContext' from public.read_basic_sync() where record_key=key)<>'Edited on web' then raise exception 'Conflict lost data'; end if;
  begin perform public.write_basic_sync('setting:accessToken',0,'{"value":"secret"}'); raise exception 'Arbitrary setting accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.write_basic_sync('setting:highlightKeyLines',0,'{"value":"true"}'); raise exception 'Invalid setting accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.write_basic_sync('setting:selectedModel',0,'{"value":"unsupported-model"}'); raise exception 'Invalid model accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.write_basic_sync(key,2,p || jsonb_build_object('resumeText',repeat('a',524289))); raise exception 'Oversize accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.write_basic_sync(key,2,p || '{"accessToken":"private"}'); raise exception 'Unexpected profile field accepted'; exception when invalid_parameter_value then null; end;
  begin perform public.write_basic_sync(key,2,p - 'role'); raise exception 'Incomplete profile accepted'; exception when invalid_parameter_value then null; end;
  for i in 2..3 loop
    perform public.write_basic_sync('profile:cd8319c5-d5ad-4b64-95f4-985bb810480'||i,0,p || jsonb_build_object('id','cd8319c5-d5ad-4b64-95f4-985bb810480'||i));
  end loop;
  begin perform public.write_basic_sync('profile:cd8319c5-d5ad-4b64-95f4-985bb8104804',0,p || '{"id":"cd8319c5-d5ad-4b64-95f4-985bb8104804"}'); raise exception 'Profile limit bypassed'; exception when sqlstate 'P0003' then null; end;
  r := public.write_basic_sync(key,2,'{}',true);
  if not (r->>'deleted')::boolean or r->'payload'<>'{}'::jsonb then raise exception 'Deleted content retained'; end if;
  if exists(select 1 from public.saved_profile_slots where user_id=u and profile_id=(p->>'id')::uuid) then raise exception 'Slot not released'; end if;
  begin perform public.write_basic_sync(key,2,p); raise exception 'Old device resurrected deletion'; exception when sqlstate 'PT409' then null; end;
  perform public.write_basic_sync('profile:cd8319c5-d5ad-4b64-95f4-985bb8104802',1,'{}',true);
  r := public.write_basic_sync('profile:cd8319c5-d5ad-4b64-95f4-985bb8104803',1,'{}',true);
  if not (r->>'deleted')::boolean then raise exception 'Final profile delete did not persist'; end if;
  if exists(select 1 from public.basic_sync_records where user_id=u and record_key like 'profile:%' and not deleted) then raise exception 'Active profiles remain after deleting them all'; end if;
  perform public.write_basic_sync('setting:highlightKeyLines',0,'{"value":true}');
  perform public.write_basic_sync('setting:answerReadyChime',0,'{"value":false}');
  perform public.write_basic_sync('setting:codingLanguage',0,'{"value":"Python"}');
  perform public.write_basic_sync('setting:onboardingMeetingAudioLanguage',0,'{"value":"Bengali"}');
  perform public.write_basic_sync('setting:selectedModel',0,'{"value":"openai/gpt-6-luna"}');
  perform set_config('request.jwt.claim.sub',other_u::text,true);
  begin perform public.read_basic_sync(); raise exception 'Free read allowed'; exception when insufficient_privilege then null; end;
  begin perform public.write_basic_sync('setting:codingLanguage',0,'{"value":"Go"}'); raise exception 'Free write allowed'; exception when insufficient_privilege then null; end;
  update public.user_subscriptions set plan_id='pro',status='active',current_period_start=now(),current_period_end=now()+interval '1 month' where user_id=other_u;
  select count(*) into n from public.read_basic_sync(); if n<>0 then raise exception 'Another account data leaked'; end if;
  perform public.write_basic_sync('setting:codingLanguage',0,'{"value":"Go"}');
  perform set_config('request.jwt.claim.sub',u::text,true);
  if (select payload->>'value' from public.read_basic_sync() where record_key='setting:codingLanguage')<>'Python' then raise exception 'Another account overwrote data'; end if;
  update public.user_subscriptions set status='past_due',current_period_start=now()-interval '1 day' where user_id=u;
  perform public.read_basic_sync(); -- canonical billing grace keeps paid sync
  update public.user_subscriptions set current_period_start=now()-interval '8 days' where user_id=u;
  begin perform public.read_basic_sync(); raise exception 'Expired grace read allowed'; exception when insufficient_privilege then null; end;
  update public.user_subscriptions set status='active',current_period_end=now()-interval '4 days' where user_id=u;
  begin perform public.read_basic_sync(); raise exception 'Expired active subscription read allowed'; exception when insufficient_privilege then null; end;
  update public.user_subscriptions set status='canceled' where user_id=u;
  begin perform public.write_basic_sync('setting:codingLanguage',1,'{"value":"Rust"}'); raise exception 'Canceled write allowed'; exception when insufficient_privilege then null; end;
  update public.user_subscriptions set plan_id='unlimited',status='active',current_period_end=now()+interval '1 month' where user_id=u;
  for i in 1..16 loop
    begin
      declare fresh_id uuid := gen_random_uuid(); begin
        perform public.write_basic_sync('profile:'||fresh_id,0,p || jsonb_build_object('id',fresh_id,'resumeText',repeat('a',400000)));
      end;
    exception when program_limit_exceeded then blocked := true; exit; end;
  end loop;
  if not blocked then raise exception 'Account quota bypassed'; end if;
  perform set_config('request.jwt.claim.sub','',true);
  begin perform public.read_basic_sync(); raise exception 'Anonymous read allowed'; exception when insufficient_privilege then null; end;
  if has_table_privilege('authenticated','public.basic_sync_records','SELECT') or has_table_privilege('authenticated','public.basic_sync_records','INSERT')
    or has_function_privilege('anon','public.read_basic_sync()','EXECUTE')
    or has_function_privilege('anon','public.write_basic_sync(text,bigint,jsonb,boolean)','EXECUTE')
    or has_function_privilege('authenticated','public.require_basic_sync_access()','EXECUTE') then raise exception 'Private sync bypass exposed'; end if;
  delete from auth.users where id=other_u;
  if exists(select 1 from public.basic_sync_records where user_id=other_u) then raise exception 'Account deletion retained sync data'; end if;
end $$;
rollback;
