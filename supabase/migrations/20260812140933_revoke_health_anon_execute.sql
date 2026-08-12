-- SECURITY DEFINER admin health functions perform their own staff check, but
-- should not remain executable by anon through legacy explicit grants.
revoke all on function public.admin_ai_usage_breakdown(integer) from anon;
revoke all on function public.admin_system_health() from anon;
grant execute on function public.admin_ai_usage_breakdown(integer) to authenticated, service_role;
grant execute on function public.admin_system_health() to authenticated, service_role;
