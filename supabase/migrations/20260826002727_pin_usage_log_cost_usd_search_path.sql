-- Pin the search_path on the usage-cost helper.
--
-- The function is SECURITY INVOKER and its body touches only built-ins
-- (coalesce/lower/like/casts), so an empty search_path is sufficient and
-- removes the `function_search_path_mutable` advisory: nothing in the body can
-- be resolved against a caller-controlled schema.
--
-- No index or generated column depends on it, so this does not rewrite data.
ALTER FUNCTION public.usage_log_cost_usd(
  p_request_type text,
  p_model text,
  p_tokens_in integer,
  p_tokens_out integer,
  p_duration_seconds double precision,
  p_credit_cost double precision
) SET search_path = '';
