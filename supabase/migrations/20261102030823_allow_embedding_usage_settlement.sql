-- Document embedding requests use the same settlement ledger as other AI calls.
-- Preserve every currently supported request type and allow the missing type.
begin;

alter table public.usage_logs drop constraint usage_logs_request_type_check;
alter table public.usage_logs add constraint usage_logs_request_type_check
  check (request_type = any (array[
    'gemini_stream', 'gemini_generate', 'gemini_vision', 'openai_vision',
    'openrouter_stream', 'openrouter_generate', 'openrouter_vision', 'openrouter_decision',
    'openrouter_stt', 'openrouter_embed', 'deepgram_flux', 'deepgram_nova',
    'soniox_stream', 'assemblyai_stream'
  ]));

commit;
