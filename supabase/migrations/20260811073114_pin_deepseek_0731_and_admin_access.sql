-- Pin response generation to the validated DeepSeek 0731 snapshot. Moving
-- aliases can change behaviour without a client release, which is undesirable
-- for live coaching.
update public.subscription_plans
set allowed_models = array_append(
  array_remove(coalesce(allowed_models, array[]::text[]), 'deepseek/deepseek-v4-flash'),
  'deepseek/deepseek-v4-flash-0731'
)
where not ('deepseek/deepseek-v4-flash-0731' = any(coalesce(allowed_models, array[]::text[])));

update public.subscription_plans
set allowed_models = array_remove(allowed_models, 'deepseek/deepseek-v4-flash')
where 'deepseek/deepseek-v4-flash' = any(coalesce(allowed_models, array[]::text[]));

-- Read a user's authentication access state without exposing auth.users.
create or replace function public.admin_user_access_state(p_user uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  if not public.is_staff() then
    raise exception 'admin access required' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'is_suspended', coalesce(u.banned_until > now(), false),
    'banned_until', u.banned_until
  )
  into v_result
  from auth.users u
  where u.id = p_user;

  return coalesce(v_result, jsonb_build_object(
    'is_suspended', false,
    'banned_until', null
  ));
end;
$$;

-- Suspension is recoverable and revokes refreshable sessions. Existing short-
-- lived access JWTs can remain valid until expiry, so sensitive operations must
-- continue to re-check server-side authorization.
create or replace function public.admin_set_user_suspension(
  p_user uuid,
  p_suspended boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_admin() then
    raise exception 'admin access required' using errcode = '42501';
  end if;
  if p_user = auth.uid() then
    raise exception 'cannot suspend your own account' using errcode = '22023';
  end if;
  if not exists (select 1 from auth.users where id = p_user) then
    raise exception 'user not found' using errcode = 'P0002';
  end if;

  update auth.users
  set banned_until = case
    when p_suspended then now() + interval '100 years'
    else null
  end
  where id = p_user;

  if p_suspended then
    delete from auth.sessions where user_id = p_user;
  end if;
end;
$$;

revoke all on function public.admin_user_access_state(uuid) from public;
revoke all on function public.admin_set_user_suspension(uuid, boolean) from public;
grant execute on function public.admin_user_access_state(uuid) to authenticated, service_role;
grant execute on function public.admin_set_user_suspension(uuid, boolean) to authenticated, service_role;

alter table public.usage_logs
  drop constraint if exists usage_logs_request_type_check;

alter table public.usage_logs
  add constraint usage_logs_request_type_check
  check (request_type = any (array[
    'gemini_stream',
    'gemini_generate',
    'gemini_vision',
    'openrouter_stream',
    'openrouter_generate',
    'openai_stt',
    'openrouter_stt'
  ]));
