-- Keep operator analytics aligned with both direct Deepgram streaming engines.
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
      when l.request_type = 'openrouter_stt' then l.duration_seconds/60 * 0.0043 * 1.055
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
