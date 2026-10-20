-- Basic sync is separate from account identity and never includes meeting history/audio.
create table public.basic_sync_records (
  user_id uuid not null references auth.users(id) on delete cascade,
  record_key text not null,
  revision bigint not null default 1,
  payload jsonb not null,
  deleted boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, record_key),
  check (octet_length(payload::text) <= 524288)
);
alter table public.basic_sync_records enable row level security;
revoke all on public.basic_sync_records from public, anon, authenticated;
grant all on public.basic_sync_records to service_role;
-- No direct client table access: both reads and writes go through paid-gated RPCs.
create function public.require_basic_sync_access() returns uuid
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare u uuid := auth.uid(); p text;
begin
  if u is null then raise insufficient_privilege using message = 'Sign in to sync'; end if;
  select plan_id into p from public.billing_entitlement(u);
  if p not in ('starter','pro','unlimited') or p is null then
    raise insufficient_privilege using message = 'Device sync requires an active paid plan';
  end if;
  return u;
end $$;

create function public.read_basic_sync() returns setof public.basic_sync_records
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare u uuid := public.require_basic_sync_access();
begin
  return query select * from public.basic_sync_records where user_id=u order by record_key;
end $$;

create function public.write_basic_sync(p_key text, p_expected_revision bigint, p_payload jsonb, p_deleted boolean default false)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare u uuid := public.require_basic_sync_access(); old public.basic_sync_records; result public.basic_sync_records;
  pid uuid; k text; v jsonb; total_bytes bigint;
begin
  -- Serialize writes and profile-slot claims under the existing account lock.
  perform pg_advisory_xact_lock(hashtextextended(u::text,0));
  if p_key is null or p_expected_revision is null or p_expected_revision < 0
     or p_payload is null or p_deleted is null or jsonb_typeof(p_payload) <> 'object'
     or octet_length(p_payload::text)>524288 then
    raise invalid_parameter_value using message='Invalid or oversized sync record';
  end if;
  if p_key ~ '^profile:[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then
    pid := substring(p_key from 9)::uuid;
    if not p_deleted then
      if lower(p_payload->>'id') is distinct from pid::text
        or jsonb_typeof(p_payload->'profileName') is distinct from 'string'
        or length(trim(p_payload->>'profileName')) not between 1 and 120 then
        raise invalid_parameter_value using message='Invalid profile identity or name';
      end if;
      -- Fixed v1 contract: no tokens, device configuration or arbitrary blobs.
      for k,v in select * from jsonb_each(p_payload) loop
        if k in ('id','profileName','industry','role','experienceLevel','meetingType','tone','length',
                 'extraContext','resumeText','companyName','jobDescription','jobPostURL','interviewLanguage') then
          if jsonb_typeof(v)<>'string' then raise invalid_parameter_value using message='Invalid profile text'; end if;
        elsif k in ('useBulletPoints','simpleLanguage') then
          if jsonb_typeof(v)<>'boolean' then raise invalid_parameter_value using message='Invalid profile preference'; end if;
        elsif k='meetingContext' then
          if jsonb_typeof(v) not in ('object','null') then raise invalid_parameter_value using message='Invalid meeting context'; end if;
          if jsonb_typeof(v)='object' and exists(select 1 from jsonb_each(v) c where c.key not in ('goal','agenda','reference','boundaries') or jsonb_typeof(c.value)<>'string') then
            raise invalid_parameter_value using message='Invalid meeting context fields';
          end if;
        else raise invalid_parameter_value using message='Unsupported profile field';
        end if;
      end loop;
      if not (p_payload ?& array['industry','role','experienceLevel','meetingType','tone','length','useBulletPoints','simpleLanguage','extraContext','resumeText','companyName','jobDescription','jobPostURL','interviewLanguage'])
        or p_payload->>'meetingType' not in ('Interview','Business Meeting','Client / Support Call','Presentation / Workshop','Casual Conversation','Brainstorming / Ideation','General')
        or p_payload->>'tone' not in ('Formal & Professional','Friendly & Casual','Highly Technical','Executive/Strategic','Balanced')
        or p_payload->>'length' not in ('Concise & Direct','Detailed & Thorough','Comprehensive') then
        raise invalid_parameter_value using message='Unsupported profile format';
      end if;
    end if;
  elsif p_key in ('setting:selectedModel','setting:onboardingMeetingAudioLanguage','setting:codingLanguage','setting:highlightKeyLines','setting:answerReadyChime') then
    if p_deleted or not(p_payload ? 'value') or (select count(*) from jsonb_object_keys(p_payload))<>1
      or octet_length(p_payload::text)>256 then raise invalid_parameter_value using message='Invalid setting'; end if;
    if p_key in ('setting:highlightKeyLines','setting:answerReadyChime') then
      if jsonb_typeof(p_payload->'value')<>'boolean' then raise invalid_parameter_value using message='Invalid boolean setting'; end if;
    elsif jsonb_typeof(p_payload->'value')<>'string' or length(p_payload->>'value')<1 then
      raise invalid_parameter_value using message='Invalid text setting';
    end if;
  else raise invalid_parameter_value using message='Unsupported sync key'; end if;

  if p_key='setting:selectedModel' and not exists (
    select 1 from public.subscription_plans sp join public.billing_entitlement(u) e on sp.id=e.plan_id
    where (p_payload->>'value')=any(sp.allowed_models)
  ) then raise invalid_parameter_value using message='Choose an available AI model'; end if;
  select * into old from public.basic_sync_records where user_id=u and record_key=p_key;
  if p_deleted and old.revision is null then raise invalid_parameter_value using message='Unknown synced profile'; end if;
  if coalesce(old.revision,0)<>p_expected_revision then
    raise serialization_failure using message='Sync conflict. Your changes are still saved locally. Review both versions before retrying.';
  end if;
  select coalesce(sum(octet_length(payload::text)+256),0) into total_bytes from public.basic_sync_records where user_id=u and record_key<>p_key;
  if total_bytes+octet_length(p_payload::text)+256>5242880 then raise program_limit_exceeded using message='Account sync storage limit reached (5 MB)'; end if;
  if pid is not null then
    if p_deleted then
      if old.revision is not null and not old.deleted and not exists (
        select 1 from public.basic_sync_records where user_id=u and record_key like 'profile:%' and record_key<>p_key and not deleted
      ) then raise invalid_parameter_value using message='Keep at least one synced profile'; end if;
      delete from public.saved_profile_slots where user_id=u and profile_id=pid;
    else insert into public.saved_profile_slots(user_id,profile_id) values(u,pid) on conflict do nothing; end if;
  end if;
  insert into public.basic_sync_records(user_id,record_key,revision,payload,deleted)
    values(u,p_key,p_expected_revision+1,case when p_deleted then '{}'::jsonb else p_payload end,p_deleted)
    on conflict(user_id,record_key) do update set revision=excluded.revision,payload=excluded.payload,deleted=excluded.deleted,updated_at=now()
    returning * into result;
  return to_jsonb(result);
end $$;
revoke all on function public.require_basic_sync_access() from public,anon,authenticated;
revoke all on function public.read_basic_sync() from public,anon;
revoke all on function public.write_basic_sync(text,bigint,jsonb,boolean) from public,anon;
grant execute on function public.read_basic_sync(), public.write_basic_sync(text,bigint,jsonb,boolean) to authenticated;
