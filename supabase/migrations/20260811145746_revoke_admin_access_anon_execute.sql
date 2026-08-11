-- Explicitly remove legacy grants from replaced SECURITY DEFINER functions.
-- REVOKE FROM PUBLIC does not remove a prior role-specific grant.
revoke execute on function public.admin_user_access_state(uuid) from anon;
revoke execute on function public.admin_set_user_suspension(uuid, boolean) from anon;
revoke execute on function public.admin_user_access_state(uuid) from authenticated;
revoke execute on function public.admin_set_user_suspension(uuid, boolean) from authenticated;

grant execute on function public.admin_user_access_state(uuid) to authenticated, service_role;
grant execute on function public.admin_set_user_suspension(uuid, boolean) to authenticated, service_role;
