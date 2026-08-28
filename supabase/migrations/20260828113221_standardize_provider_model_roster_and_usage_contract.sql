-- Remove Gemini Pro from production plans while preserving the existing Flash
-- roster and all established pricing and credit economics.
update public.subscription_plans
set allowed_models = case id
  when 'pro' then array[
    'deepseek/deepseek-v4-flash-0731',
    'gemini-2.5-flash-lite',
    'gemini-2.5-flash',
    'gemini-3.0-flash'
  ]::text[]
  when 'unlimited' then array[
    'deepseek/deepseek-v4-flash-0731',
    'gemini-2.5-flash-lite',
    'gemini-2.5-flash',
    'gemini-3.0-flash'
  ]::text[]
  else allowed_models
end
where id in ('pro', 'unlimited');

-- All production callers carry the provider-request UUID.  Keeping a
-- seven-argument convenience overload generated a fresh UUID on each retry,
-- undermining the idempotency contract for future callers.
drop function if exists public.record_reserved_usage_v2(
  uuid,
  text,
  text,
  bigint,
  bigint,
  double precision,
  double precision
);
