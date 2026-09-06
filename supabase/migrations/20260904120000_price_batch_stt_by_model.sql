-- Price the batch cloud-STT lane by model, not by request type.
--
-- `openrouter_stt` used to mean exactly one model, so both cost paths hardcoded
-- Nova-3's $0.0043 per audio minute against the request type. The lane now runs
-- Microsoft MAI-Transcribe 2, which is billed per audio *hour* ($0.10/hour ==
-- $0.0016667/minute). Leaving the flat rate in place would overstate every new
-- row by ~2.6x in the admin cost dashboards.
--
-- The branch is on `ai_model` so historical Nova-3 rows keep the price that was
-- actually paid for them. This is a reporting correction only: `credit_cost` on
-- existing rows is untouched and no user is re-billed.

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

-- `create or replace` keeps the existing settings, but re-assert the pin from
-- 20260826002727 so a future replace of this file cannot silently drop it.
alter function public.usage_log_cost_usd(
  text, text, integer, integer, double precision, double precision
) set search_path = '';

revoke all on function public.usage_log_cost_usd(text, text, integer, integer, double precision, double precision) from public;
grant execute on function public.usage_log_cost_usd(text, text, integer, integer, double precision, double precision) to authenticated, service_role;

-- The model breakdown carries its own inline copy of the same arithmetic
-- (see 20260825144227). Keep the two in step.
create or replace function public.admin_ai_usage_breakdown(p_days integer default 30)
returns table (provider text, model text, requests bigint, tokens_in bigint, tokens_out bigint, audio_minutes numeric, credits numeric, estimated_cost_usd numeric)
language plpgsql stable security definer set search_path = public, pg_catalog as $$
begin
  if not public.is_staff() then raise exception 'forbidden' using errcode = '42501'; end if;
  return query select
    case when l.request_type in ('deepgram_flux', 'deepgram_nova') then 'Deepgram'
         when l.request_type = 'openrouter_stt' then 'OpenRouter'
         when l.ai_model like 'deepseek/%' then 'OpenRouter'
         when l.ai_model like 'gemini-%' then 'Google' else 'OpenAI' end,
    coalesce(l.ai_model, 'unknown'), count(*), coalesce(sum(l.tokens_in),0), coalesce(sum(l.tokens_out),0),
    round((sum(case when l.request_type in ('deepgram_flux','deepgram_nova','openrouter_stt','openai_stt') then l.duration_seconds else 0 end)/60)::numeric,2),
    round(coalesce(sum(l.credit_cost),0)::numeric,2),
    round(sum(case
      when l.request_type = 'deepgram_nova' then l.duration_seconds/60 * 0.0048
      when l.request_type = 'deepgram_flux' then l.duration_seconds/60 * case when l.ai_model='flux-general-multi' then 0.0078 else 0.0065 end
      when l.request_type = 'openrouter_stt' then l.duration_seconds/60 * case when l.ai_model = 'microsoft/mai-transcribe-2' then 0.10/60 else 0.0043 end * 1.055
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
