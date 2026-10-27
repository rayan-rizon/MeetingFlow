-- Live-turn routing moves to Jev 1.14 (same $0.042/M input, $0 output as 1.13).
-- Match every Jev version so a future bump does not silently fall through to
-- the credit-cost branch in admin cost reporting.
create or replace function public.usage_log_cost_usd(p_request_type text, p_model text, p_tokens_in integer, p_tokens_out integer, p_duration_seconds double precision, p_credit_cost double precision)
returns numeric language sql immutable set search_path to '' as $$
  select case
    when p_request_type = 'deepgram_flux' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'flux-general-multi' then 0.0078 else 0.0065 end
    when p_request_type = 'deepgram_nova' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'nova-3-multi' then 0.0058 else 0.0048 end
    -- Soniox is priced per audio HOUR; keep the division visible.
    when p_request_type = 'soniox_stream' then
      (coalesce(p_duration_seconds, 0) / 60) * (0.12 / 60)
    when p_request_type = 'openrouter_stt' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case
            when p_model = 'microsoft/mai-transcribe-2' then 0.10 / 60
            else 0.0043
          end
        * 1.055
    when p_model like 'typesafe/jev-%' then
      coalesce(p_tokens_in, 0) * 0.042 / 1000000 * 1.055
    -- Answers settle on OpenRouter's billed usage.cost (cache discounts
    -- included) times the 1.20 buffer, so the settled credits are the truth.
    when p_request_type in ('openrouter_stream', 'openrouter_generate', 'openrouter_vision') then
      coalesce(p_credit_cost, 0) * 0.001 / 1.20
    else coalesce(p_credit_cost, 0) * 0.001
  end::numeric;
$$;
