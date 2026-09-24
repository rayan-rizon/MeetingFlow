-- GPT-6 Luna becomes the answer and vision model; every Gemini model is retired.
--
-- qa-eval, 2026-09-24 (56 scenarios x3): GPT-6 Luna 168/168, DeepSeek V4 Flash
-- 153/168. DeepSeek stays as the automatic fallback (another provider).
--
-- Deploy the ai-proxy Edge Function BEFORE or WITH this migration. The new
-- proxy decides answer models from its own server list, so it works against
-- either plan table; the old proxy would refuse older apps' Gemini requests
-- once this migration removes Gemini from the plans.
--
-- Historical Gemini rows keep their prices in the cost functions below so past
-- reports stay correct.

-- 1. Every plan: the primary and its fallback. The fallback must be allowed or
--    the retry it exists for would be refused.
update public.subscription_plans
set allowed_models = array[
  'openai/gpt-6-luna',
  'deepseek/deepseek-v4-flash-0731'
]::text[];

-- 2. The one vision route. Retired types stay valid for historical rows.
alter table public.usage_logs
  drop constraint if exists usage_logs_request_type_check;
alter table public.usage_logs
  add constraint usage_logs_request_type_check
  check (request_type = any (array[
    'gemini_stream', 'gemini_generate', 'gemini_vision', 'openai_vision',
    'openrouter_stream', 'openrouter_generate', 'openrouter_vision', 'openrouter_decision',
    'openai_stt', 'openrouter_stt', 'deepgram_flux', 'deepgram_nova'
  ]));

-- 3. Cost reporting. The previous catch-all priced every '%luna%' row at
--    GPT-5.6 Luna's $0.20/$1.20, twice GPT-6 Luna's $0.10/$0.50.
create or replace function public.usage_log_cost_usd(
  p_request_type     text,
  p_model            text,
  p_tokens_in        integer,
  p_tokens_out       integer,
  p_duration_seconds double precision,
  p_credit_cost      double precision
)
returns numeric
language sql
immutable
as $$
  select case
    when p_request_type = 'deepgram_flux' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case when p_model = 'flux-general-multi' then 0.0078 else 0.0065 end
    when p_request_type = 'openrouter_stt' then
      (coalesce(p_duration_seconds, 0) / 60)
        * case
            when p_model = 'microsoft/mai-transcribe-2' then 0.10 / 60
            else 0.0043
          end
        * 1.055
    when p_request_type = 'openai_stt' then
      (coalesce(p_duration_seconds, 0) / 60) * 0.0060
    when p_model = 'typesafe/jev-1.13' then
      coalesce(p_tokens_in, 0) * 0.042 / 1000000 * 1.055
    when p_model = 'openai/gpt-6-luna' then
      (coalesce(p_tokens_in, 0) * 0.10 + coalesce(p_tokens_out, 0) * 0.50) / 1000000 * 1.055
    when p_model = 'deepseek/deepseek-v4-flash-0731' then
      coalesce(p_tokens_in, 0) * 0.08 / 1000000
        + coalesce(p_tokens_out, 0) * 0.252 / 1000000
    when p_model = 'gemini-2.5-flash-lite' then
      coalesce(p_tokens_in, 0) * 0.10 / 1000000
        + coalesce(p_tokens_out, 0) * 0.40 / 1000000
    when p_model like 'gemini-2.5-flash%' then
      coalesce(p_tokens_in, 0) * 0.30 / 1000000
        + coalesce(p_tokens_out, 0) * 2.50 / 1000000
    when lower(coalesce(p_model, '')) like '%luna%' then
      coalesce(p_tokens_in, 0) * 0.20 / 1000000
        + coalesce(p_tokens_out, 0) * 1.20 / 1000000
    else coalesce(p_credit_cost, 0) * 0.001
  end::numeric;
$$;

alter function public.usage_log_cost_usd(
  text, text, integer, integer, double precision, double precision
) set search_path = '';
revoke all on function public.usage_log_cost_usd(text, text, integer, integer, double precision, double precision) from public;
grant execute on function public.usage_log_cost_usd(text, text, integer, integer, double precision, double precision) to authenticated, service_role;

create or replace function public.admin_ai_usage_breakdown(p_days integer default 30)
returns table (provider text, model text, requests bigint, tokens_in bigint, tokens_out bigint, audio_minutes numeric, credits numeric, estimated_cost_usd numeric)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  return query select
    case when l.request_type in ('deepgram_flux', 'deepgram_nova') then 'Deepgram'
         when l.request_type in ('openrouter_stt', 'openrouter_decision') then 'OpenRouter'
         when l.request_type in ('openrouter_generate', 'openrouter_stream', 'openrouter_vision') then 'OpenRouter'
         when l.ai_model like 'deepseek/%' or l.ai_model like 'typesafe/%' then 'OpenRouter'
         when l.ai_model like 'gemini-%' then 'Google' else 'OpenAI' end,
    coalesce(l.ai_model, 'unknown'), count(*), coalesce(sum(l.tokens_in),0), coalesce(sum(l.tokens_out),0),
    round((sum(case when l.request_type in ('deepgram_flux','deepgram_nova','openrouter_stt','openai_stt') then l.duration_seconds else 0 end)/60)::numeric,2),
    round(coalesce(sum(l.credit_cost),0)::numeric,2),
    round(sum(case
      when l.request_type = 'deepgram_nova' then l.duration_seconds/60 * 0.0048
      when l.request_type = 'deepgram_flux' then l.duration_seconds/60 * case when l.ai_model='flux-general-multi' then 0.0078 else 0.0065 end
      when l.request_type = 'openrouter_stt' then l.duration_seconds/60 * case when l.ai_model = 'microsoft/mai-transcribe-2' then 0.10/60 else 0.0043 end * 1.055
      when l.ai_model = 'typesafe/jev-1.13' then l.tokens_in*0.042/1000000 * 1.055
      when l.ai_model = 'openai/gpt-6-luna' then (l.tokens_in*0.10 + l.tokens_out*0.50)/1000000 * 1.055
      when l.ai_model = 'deepseek/deepseek-v4-flash-0731' then (l.tokens_in*0.065 + l.tokens_out*0.18)/1000000 * 1.055
      when l.ai_model = 'gemini-2.5-flash-lite' then (l.tokens_in*0.10 + l.tokens_out*0.40)/1000000
      when l.ai_model = 'gemini-2.5-flash' then (l.tokens_in*0.30 + l.tokens_out*2.50)/1000000
      when l.ai_model = 'gemini-2.5-pro' then (l.tokens_in*1.25 + l.tokens_out*10.0)/1000000
      when lower(coalesce(l.ai_model, '')) like '%luna%' then (l.tokens_in*0.20 + l.tokens_out*1.20)/1000000
      else coalesce(l.credit_cost,0)*0.000833 end)::numeric,6)
  from public.usage_logs l where l.created_at >= now() - make_interval(days => least(greatest(p_days,1),365))
  group by 1,2 order by 8 desc;
end;
$$;

revoke all on function public.admin_ai_usage_breakdown(integer) from public, anon;
grant execute on function public.admin_ai_usage_breakdown(integer) to authenticated, service_role;

create or replace function public.admin_user_usage_breakdown(
  p_user uuid,
  p_days integer default 30
)
returns table (
  request_type text, label text, requests bigint, credits numeric,
  tokens_in bigint, tokens_out bigint, audio_minutes numeric,
  share_percent numeric, last_used_at timestamptz
)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
declare v_total numeric;
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  select coalesce(sum(l.credit_cost), 0) into v_total
  from public.usage_logs l
  where l.user_id = p_user
    and l.created_at >= now() - make_interval(days => least(greatest(p_days, 1), 365));

  return query select
    l.request_type,
    case l.request_type
      when 'deepgram_flux' then 'Live transcription'
      when 'openrouter_stt' then 'Batch transcription'
      when 'openai_stt' then 'Batch transcription'
      when 'openrouter_decision' then 'Live turn decisions'
      when 'gemini_stream' then 'AI answers'
      when 'openrouter_stream' then 'AI answers'
      when 'gemini_generate' then 'AI answers (non-streaming)'
      when 'openrouter_generate' then 'AI answers (non-streaming)'
      when 'openrouter_vision' then 'Screen analysis'
      when 'openai_vision' then 'Screen analysis (advanced)'
      when 'gemini_vision' then 'Screen analysis'
      else l.request_type
    end,
    count(*), round(coalesce(sum(l.credit_cost), 0)::numeric, 2),
    coalesce(sum(l.tokens_in), 0), coalesce(sum(l.tokens_out), 0),
    round((coalesce(sum(case when l.request_type in ('deepgram_flux','openrouter_stt','openai_stt') then l.duration_seconds else 0 end), 0) / 60.0)::numeric, 1),
    case when v_total > 0 then round((coalesce(sum(l.credit_cost), 0) / v_total * 100)::numeric, 1) else 0 end,
    max(l.created_at)
  from public.usage_logs l
  where l.user_id = p_user
    and l.created_at >= now() - make_interval(days => least(greatest(p_days, 1), 365))
  group by l.request_type order by 4 desc;
end;
$$;

revoke all on function public.admin_user_usage_breakdown(uuid, integer) from public, anon;
grant execute on function public.admin_user_usage_breakdown(uuid, integer) to authenticated, service_role;
