-- The ai-proxy routes six request types, but `usage_logs.request_type` only
-- permitted the original three. Every `openrouter_*` (DeepSeek) and
-- `gemini_vision` (screen capture) call therefore threw inside
-- `record_reserved_usage_v2`, so their usage was reserved but never logged.

ALTER TABLE public.usage_logs
  DROP CONSTRAINT IF EXISTS usage_logs_request_type_check;

ALTER TABLE public.usage_logs
  ADD CONSTRAINT usage_logs_request_type_check
  CHECK (request_type = ANY (ARRAY[
    'gemini_stream',
    'gemini_generate',
    'gemini_vision',
    'openrouter_stream',
    'openrouter_generate',
    'openai_stt'
  ]));
