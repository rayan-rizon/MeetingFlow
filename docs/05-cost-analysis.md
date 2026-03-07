# Cost Analysis — Meeting Flow

## Pricing References (as of 2025)

### Gemini API Pricing

| Model | Input (per 1M tokens) | Output (per 1M tokens) | Notes |
|---|---|---|---|
| Gemini 1.5 Pro (≤128K ctx) | $1.25 | $5.00 | Default model |
| Gemini 1.5 Pro (>128K ctx) | $2.50 | $10.00 | Long context sessions |
| Gemini 1.5 Flash (≤128K ctx) | $0.075 | $0.30 | Fast mode |
| Gemini 1.5 Flash (>128K ctx) | $0.15 | $0.60 | Fast mode, long ctx |

### Google Speech-to-Text Pricing

| Tier | Price | Notes |
|---|---|---|
| Free | 60 min/month | |
| Standard Class (streaming) | $0.006/15 sec | ~$1.44/hr |
| Enhanced Class (streaming) | $0.009/15 sec | ~$2.16/hr |
| Chirp 2 (latest) | $0.016/min | Best quality |

### Whisper (Local) Cost

**$0.00/session** — runs entirely on-device.  
One-time download of model: ~75MB (base.en) to ~461MB (small)

---

## Usage Estimates Per Session

### Assumptions
- Average interview session: **60 minutes**
- Questions per session: **~30–40 questions**
- Average question length: **20 words (~27 tokens)**
- Average system prompt + history: **~500 tokens per request**
- Average response length: **100 words (~133 output tokens)**
- STT: Whisper local (primary), Google STT fallback only

### Token Consumption per Request

```
Input tokens:
  System prompt:    ~200 tokens
  Conversation ctx: ~300 tokens (last 5 turns)
  Question:         ~27 tokens
  Total input:      ~527 tokens/request

Output tokens:
  Response:         ~133 tokens/request
```

### Per-Session Cost (Gemini 1.5 Pro)

| Component | Calculation | Cost |
|---|---|---|
| Input tokens | 35 requests × 527 tokens = 18,445 tokens | $0.023 |
| Output tokens | 35 requests × 133 tokens = 4,655 tokens | $0.023 |
| **Total per session (no cache)** | | **$0.046** |
| **With 50% cache hit rate** | | **~$0.023** |

### Per-Session Cost (Gemini 1.5 Flash — Fast Mode)

| Component | Cost |
|---|---|
| Input (18,445 tokens) | $0.0014 |
| Output (4,655 tokens) | $0.0014 |
| **Total per session** | **$0.003** |

---

## Monthly Cost Projections

### Individual User (5 sessions/week)

| Scenario | Sessions/Month | Cost/Session | Monthly Cost |
|---|---|---|---|
| Free tier (Gemini, Whisper local) | 20 | $0.00 | **$0.00** (within free limits) |
| Pay-as-you-go, Pro model | 20 | $0.023 | **$0.46** |
| Pay-as-you-go, Flash model | 20 | $0.003 | **$0.06** |
| Heavy user, Pro + Google STT | 40 | $0.10 | **$4.00** |

### SaaS Subscription Tier Recommendations

If building a SaaS product on top of this architecture:

| Tier | Price | Includes | Margin Estimate |
|---|---|---|---|
| Free | $0 | 3 sessions/month, Flash model | Acquisition |
| Starter | $9.99/mo | 15 sessions/month, Flash model | ~85% margin |
| Pro | $24.99/mo | Unlimited sessions, Pro model | ~75% margin |
| Team | $49.99/mo | 3 users, pro features | ~70% margin |

---

## API Cost Optimization Strategies

### 1. Aggressive Caching (Biggest Impact)

```
Common behavioral questions hit cache after 1st use.
Estimated 50% reduction in API calls.
Annual savings per 100 users: ~$500–$800
```

### 2. Response Compression

```
Limit max output tokens to 512 (interview answers don't need to be long).
Reduce avg output tokens from 400 → 133.
Savings vs. no limit: ~67% reduction in output token costs.
```

### 3. Model Tiering

```
Use Flash for:
  - Common behavioral questions (high confidence cached templates)
  - Simple factual questions
  - Low-latency urgent responses

Use Pro for:
  - Complex technical explanations
  - Low-confidence / novel questions
  - Multi-part follow-up sequences

Flash vs. Pro cost ratio: ~16× cheaper
Tiering saves approximately 60% of model costs
```

### 4. Prompt Optimization

```
Every 100 tokens saved from system prompt = 
  35 requests × 100 tokens = 3,500 tokens/session
  × 20 sessions/month = 70,000 tokens/month
  × $1.25/1M = $0.09/user/month saved

Keeping prompts concise matters at scale.
```

### 5. History Summarization

```
After 10 turns, summarize history to ~200 tokens (vs. 1000+)
Saves ~800 tokens × 20 remaining turns = 16,000 tokens/session
At scale (1,000 users/month): saves ~$20/month
```

---

## Infrastructure Cost (Self-hosted Backend, Optional)

If adding a backend proxy server:

| Component | Service | Monthly Cost |
|---|---|---|
| API proxy / auth server | AWS Lambda | ~$5 (1M requests free tier) |
| Response cache CDN | Cloudflare KV | ~$5 (1GB free) |
| Analytics / monitoring | Grafana Cloud | Free tier |
| TLS certificates | Let's Encrypt | Free |
| Domain | Namecheap | ~$12/year |
| **Total infrastructure** | | **~$10–15/month** |

---

## Break-Even Analysis

### If distributing as $24.99/month SaaS (Pro tier):

| Users | Revenue/mo | API Costs/mo | Infrastructure | **Profit** |
|---|---|---|---|---|
| 10 | $249.90 | $4.60 | $15 | **$230** |
| 100 | $2,499 | $46 | $25 | **$2,428** |
| 1,000 | $24,990 | $460 | $100 | **$24,430** |
| 10,000 | $249,900 | $4,600 | $500 | **$244,800** |

**Break-even: 1 paying user** (assuming minimal infrastructure).

---

## Cost Monitoring Implementation

```swift
class CostTracker {
    private var sessionInputTokens: Int = 0
    private var sessionOutputTokens: Int = 0
    
    func track(inputTokens: Int, outputTokens: Int, model: GeminiModel) {
        sessionInputTokens += inputTokens
        sessionOutputTokens += outputTokens
    }
    
    var estimatedSessionCost: Double {
        let inputCost = Double(sessionInputTokens) / 1_000_000 * 1.25
        let outputCost = Double(sessionOutputTokens) / 1_000_000 * 5.00
        return inputCost + outputCost
    }
    
    var projectedMonthlyCost: Double {
        return estimatedSessionCost * Double(UserDefaults.standard.integer(forKey: "sessionsPerMonth"))
    }
}
```
