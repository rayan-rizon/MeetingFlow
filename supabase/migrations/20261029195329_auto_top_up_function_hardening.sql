-- Security advisor findings on the auto top-up functions (20261028120000).
--
-- The two constants had no pinned search_path (lint 0011). Their bodies
-- reference nothing, so an empty path changes no result.
alter function public.auto_top_up_threshold_credits() set search_path = '';
alter function public.auto_top_up_monthly_limit() set search_path = '';

-- The two trigger functions were executable by anon and authenticated
-- through /rest/v1/rpc (lint 0028/0029). Called that way they only raise
-- "trigger functions can only be called as triggers", but nothing outside
-- their triggers needs them. Postgres does not check EXECUTE when a trigger
-- fires, so the usage_summaries and user_subscriptions triggers are
-- unaffected.
revoke execute on function public.pause_auto_top_up_on_free() from public, anon, authenticated;
revoke execute on function public.request_auto_top_up() from public, anon, authenticated;
