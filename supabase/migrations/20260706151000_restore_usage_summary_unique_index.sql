-- Restore the uniqueness required by public.increment_usage_v2.
-- The function upserts with ON CONFLICT (user_id, period_start), so the
-- database must keep a matching unique index in place.
CREATE UNIQUE INDEX IF NOT EXISTS usage_summaries_user_period_uniq
  ON public.usage_summaries (user_id, period_start);
