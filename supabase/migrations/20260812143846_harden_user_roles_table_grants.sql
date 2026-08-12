-- Roles are security metadata. Anonymous callers need no object privileges and
-- signed-in users only need SELECT, further restricted by the existing own-role
-- and admin RLS policies. Mutations remain service-role only.
revoke all on public.user_roles from anon;
revoke all on public.user_roles from authenticated;
grant select on public.user_roles to authenticated;
grant all on public.user_roles to service_role;
