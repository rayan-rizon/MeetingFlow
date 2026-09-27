-- Lets a signed-in app learn its Free-tier admission up front, so a refused
-- account sees why (and the way out) before it starts a meeting, rather than
-- finding its transcription socket refused mid-start. Same decision the AI
-- endpoints enforce; acts only on the caller.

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
  return public.admit_free_usage(auth.uid(), left(coalesce(p_device_id, ''), 200));
end;
$$;

revoke all on function public.check_my_free_admission(text) from public, anon;
grant execute on function public.check_my_free_admission(text) to authenticated;
