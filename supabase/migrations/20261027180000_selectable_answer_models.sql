-- Users choose their answer model (2026-10-27).
--
-- Every plan: GPT-6 Luna (default), Claude Haiku 5.5, DeepSeek V4.1 Flash,
-- GLM 5.3 Flash, and DeepSeek V4 Flash 0731 (the automatic fallback — it must
-- stay allowed or the retry it exists for would be refused).
-- Premium (`unlimited`) also gets Claude Sonnet 5.5 for hard coding and
-- reasoning questions.
--
-- The ai-proxy decides served models and premium access from its own list
-- (answer-models.ts), so the proxy and this migration deploy in either order.
-- This table drives the apps' model pickers and validates the synced
-- `setting:selectedModel`.
--
-- Credits need no change: answers settle on OpenRouter's billed cost
-- (x 1.055 fee x 1.20 buffer, 1 credit = $0.001), so a Sonnet answer costs
-- proportionally more credits than a Luna one. Measured 2026-10-27 with the
-- profile prompt cached: Sonnet ~3 credits per answer (the first of a meeting
-- ~23, it writes the cache), Haiku ~0.15, GPT-6 Luna ~0.1.

update public.subscription_plans
set allowed_models = array[
  'openai/gpt-6-luna',
  'anthropic/claude-haiku-5.5',
  'deepseek/deepseek-v4.1-flash',
  'z-ai/glm-5.3-flash',
  'deepseek/deepseek-v4-flash-0731'
]::text[]
where id <> 'unlimited';

update public.subscription_plans
set allowed_models = array[
  'openai/gpt-6-luna',
  'anthropic/claude-haiku-5.5',
  'deepseek/deepseek-v4.1-flash',
  'z-ai/glm-5.3-flash',
  'deepseek/deepseek-v4-flash-0731',
  'anthropic/claude-sonnet-5.5'
]::text[]
where id = 'unlimited';
