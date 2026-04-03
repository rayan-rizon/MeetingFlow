revoke all on table public.user_sessions from anon;
revoke all on table public.user_sessions from authenticated;
grant select, insert on table public.user_sessions to authenticated;
