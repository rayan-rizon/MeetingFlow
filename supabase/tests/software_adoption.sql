-- Run after the migration inside a transaction; always roll back test writes.
-- Reuses existing Auth identities so no real signup/email is triggered.
do $$
declare uid uuid; other_uid uuid; iid uuid := gen_random_uuid(); eid uuid := gen_random_uuid();
  baseline jsonb; result jsonb; n integer;
begin
  select user_id into uid from public.user_roles where role='admin' limit 1;
  select id into other_uid from auth.users where id<>uid and not exists(select 1 from public.user_roles where user_id=auth.users.id and role in('admin','support')) limit 1;
  if uid is null or other_uid is null then raise exception 'Need admin and ordinary test identities'; end if;
  perform set_config('request.jwt.claim.sub',uid::text,true);
  baseline := public.admin_software_adoption(30);
  perform public.record_software_activity(iid,'mac','arm64','0.0.0-analytics-probe','1','beta');
  perform public.record_software_activity(iid,'mac','arm64','0.0.0-analytics-probe','1','beta');
  select count(*) into n from public.software_activity_daily where user_id=uid and installation_id=iid;
  if n<>1 then raise exception 'Heartbeat duplicated'; end if;
  begin
    perform public.record_software_activity(gen_random_uuid(),'linux','x64','1','1','stable');
    raise exception 'Invalid platform allowed';
  exception when invalid_parameter_value then null; end;
  begin
    perform public.record_software_activity(gen_random_uuid(),'mac','arm64',repeat('x',65),'1','stable');
    raise exception 'Oversized version allowed';
  exception when invalid_parameter_value then null; end;
  -- A version change updates the installation but preserves the daily history.
  update public.software_installations set last_seen=now()-interval '16 minutes' where user_id=uid and installation_id=iid;
  perform public.record_software_activity(iid,'mac','arm64','0.0.1-analytics-probe','2','beta');
  select count(*) into n from public.software_activity_daily where user_id=uid and installation_id=iid;
  if n<>2 then raise exception 'Version history lost'; end if;
  insert into public.software_downloads(event_id,platform,architecture,version,channel,artifact_path) values
    (eid,'mac','arm64','0.0.1-analytics-probe','beta','/mac/probe.dmg') on conflict do nothing;
  insert into public.software_downloads(event_id,platform,architecture,version,channel,artifact_path) values
    (eid,'mac','arm64','0.0.1-analytics-probe','beta','/mac/probe.dmg') on conflict do nothing;
  result := public.admin_software_adoption(30);
  if (result#>>'{totals,download_requests}')::int<>(baseline#>>'{totals,download_requests}')::int+1 then raise exception 'Download deduplication failed'; end if;
  if not exists(select 1 from jsonb_array_elements(result->'versions') v where v->>'version'='0.0.1-analytics-probe')
    or exists(select 1 from jsonb_array_elements(result->'versions') v where v->>'version'='0.0.0-analytics-probe') then raise exception 'Version distribution counted old version'; end if;
  result := public.admin_software_adoption(30,other_uid);
  if exists(select 1 from jsonb_array_elements(result->'versions') v where v->>'version' like '%analytics-probe') then raise exception 'Account scope leaked'; end if;
  if has_table_privilege('authenticated','public.software_installations','INSERT') or
     has_table_privilege('authenticated','public.software_activity_daily','SELECT') or
     has_table_privilege('anon','public.software_downloads','SELECT') or
     has_function_privilege('anon','public.record_software_activity(uuid,text,text,text,text,text)','EXECUTE') or
     has_function_privilege('anon','public.admin_software_adoption(integer,uuid)','EXECUTE') or
     has_function_privilege('authenticated','public.prune_software_analytics()','EXECUTE') then raise exception 'Analytics permissions exposed'; end if;
  perform set_config('request.jwt.claim.sub',other_uid::text,true);
  begin
    perform public.admin_software_adoption(30);
    raise exception 'Ordinary user can read staff analytics';
  exception when insufficient_privilege then null; end;
  perform public.record_software_activity(iid,'windows','x64','0.0.2-analytics-probe','3','stable');
  if not exists(select 1 from public.software_installations where user_id=other_uid and installation_id=iid)
    or not exists(select 1 from public.software_installations where user_id=uid and installation_id=iid and platform='mac') then raise exception 'Writer changed another account'; end if;
  perform set_config('request.jwt.claim.sub','',true);
  begin
    perform public.record_software_activity(iid,'mac','arm64','1.0','1','stable');
    raise exception 'Unauthenticated writer allowed';
  exception when insufficient_privilege then null; end;
end $$;
