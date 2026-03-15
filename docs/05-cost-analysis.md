# Cost Analysis — Meeting Flow

## Infrastructure Components

The transition to a multi-platform SaaS product incurs standard cloud infrastructure and AI proxy model costs.

### Subsystems Supported
1. **Supabase Database & Auth**: For user accounts, limits and profiles state synchronization.
2. **Supabase Edge Functions (Deno)**: For hosting secure middleman APIs connecting to OpenAI and Stripe.
3. **OpenAI STT (`gpt-4o-mini`)**: Hosted externally but billed according to usage minutes consumed by `ai-proxy`.
4. **Gemini Streams**: LLM generation per session.

---

## Subscription Models Matrix (Current)

The user application offers the following configurations:

| Plan | ID | Limit (Min) | USD / Month | BDT / Month | RPM | Allowed Models |
|---|---|---|---|---|---|---|
| Free | `free` | 20 | $0.00 | ৳0 | 8 | Flash Lite |
| Starter | `starter` | 120 | $4.99 | ৳499 | 15 | Flash Lite, Flash |
| Pro | `pro` | 600 | $14.99 | ৳799 | 30 | Flash Lite, Flash, Pro |
| Premium | `unlimited` | 1,200 | $20.00 | ৳1,499 | 60 | All models |

*BDT pricing is shown for Bangladeshi users (detected via timezone/currency/region). Limits are synchronized by edge functions against the Postgres DB during each proxy request to enforce security.*

---

## Per-Session Cost Averages

1. **OpenAI Transcription**: At ~$0.006 per minute. A typical 60-minute interview costs about `$0.36`.
2. **Gemini 1.5 Series**: Cost scales significantly based on prompt length, typical 60-min session requests: ~30,000 Input tokens / ~5000 Output = `$0.07`.
3. **Database Lookups**: Practically free under Supabase Pro plans.

**Average COGS (Cost of Goods Sold)** per full 60 min session: ~**$0.43**.
**Starter Tier Profit Margin**: Usage limited to 120min (2 sessions max) = COGS max ~$0.86. (Margin ~$4.13).

---

## Cloud Platform Estimates (Supabase)

- Supabase Pro Tier: ~$25/month.
- Additional Bandwidth / Edge Function Invocations: ~$0.02 per million calls.
- Total fixed infrastructure target: $25 to $50 monthly for early staging traffic scale.
