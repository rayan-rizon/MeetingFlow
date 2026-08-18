# Cost-based pricing and live STT decision — 2026-08-12

## Decision

- Primary live STT: Deepgram Flux through the authenticated `flux-relay`.
- Fallback: Nova-3 through `ai-proxy` when the relay cannot become ready.
- Meter: one credit represents USD 0.001 of buffered provider cost.
- Typical time is a mixed-use estimate at 17 credits/minute: two English Flux
  lanes (15.6 credits/min) plus amortized AI answers, vision, reports, and retries.
- `usage_limit_minutes` remains analytics metadata. Credits are the enforcement
  boundary; presenting STT-only minutes would overstate what a real session buys.

## Real-audio benchmark

One pass per provider per fixture was used to keep spend below one cent. The
NASA fixture is a 25.93-second human interview clip from Deepgram's official
prerecorded-audio example. The Bueller fixture is a 17.57-second human movie
dialogue clip used in Deepgram examples.

| Fixture | Provider/path | First useful draft | Batch/final behavior | WER vs normalized reference |
|---|---:|---:|---:|---:|
| Bueller dialogue | Nova-3 via production app proxy | n/a | 4,501 ms after full upload | 0.5789* |
| Bueller dialogue | Flux live socket | 6,551 ms from audio start | final during trailing audio | 0.5789* |
| NASA interview | Nova-3 via production app proxy | n/a | 4,001 ms after full upload | 0.0333 |
| NASA interview | Flux live socket | 949 ms from audio start | final during trailing silence | 0.2000** |

\* The supplied Bueller reference omitted the opening sentence that both models
correctly heard, inflating both WERs equally.  
\** Flux retained spoken fillers such as “um” and “uh”; substantive words were
preserved. Reports should summarize or clean fillers, while the evidence-grade
transcript should remain faithful.

Nova cannot meet the latency target because it starts only after local VAD ends,
then requires a 4.0–4.5 second HTTP round trip. Flux is the only viable primary
for a live assistant. The app-side 6–8 second Flux delay also came from sending
300 ms of silence only every ~450 ms; an 1.8-second audio EOT window could take
~2.7 seconds of wall time. The relay client now sends continuous 80 ms silence
frames after a real capture stall.

## Plan unit economics

Assumptions:

- Maximum AI/STT COGS equals the entire credit allowance × USD 0.001.
- Global payment fee: 2.9% + USD 0.30.
- Bangladesh conversion: USD 1 = BDT 123.50.
- Local payment placeholder (not yet contracted): 3.5% + BDT 5.
- Allocated support/infrastructure is conservative planning reserve, not a
  provider invoice. Taxes, refunds, chargebacks, and FX slippage remain outside
  this table and should be reviewed monthly.

| Market / plan | Price | Credits | Typical mixed use | Max provider COGS | Payment fee | Ops reserve | Gross profit | Gross margin | Zero-profit credit cap after fees/ops |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Global Starter | $9.99 | 1,600 | ~94 min | $1.60 | $0.59 | $0.50 | $7.30 | 73.1% | 8,900 |
| Global Pro | $14.99 | 3,800 | ~223 min | $3.80 | $0.73 | $0.75 | $9.71 | 64.7% | 13,505 |
| Global Premium | $19.99 | 5,500 | ~323 min | $5.50 | $0.88 | $1.00 | $12.61 | 63.1% | 18,110 |
| Bangladesh Starter | ৳499 | 650 | ~38 min | ৳80.28 | ৳22.47 | ৳50 | ৳346.25 | 69.4% | 3,453 |
| Bangladesh Pro | ৳799 | 1,400 | ~82 min | ৳172.90 | ৳32.97 | ৳90 | ৳503.13 | 63.0% | 5,474 |
| Bangladesh Premium | ৳1,499 | 3,000 | ~176 min | ৳370.50 | ৳57.47 | ৳150 | ৳921.03 | 61.4% | 10,458 |

The caps are intentionally neither “unlimited” nor STT-minute based. Premium's
worst-case modeled margin remains above 60%, while Starter is useful for at least
one realistic session. If measured gross margin drops below 60% for two rolling
months, reduce the next cycle's included credits or increase price; do not make
individual AI actions look arbitrarily expensive.

## Credit packs

Pack credits do not expire and are consumed only after the monthly allowance.
Global packs can use one-time Stripe Checkout after Price IDs are configured.
Bangladesh packs are visible but checkout stays disabled until the local payment
provider is implemented, matching the current product decision.

| Pack | Global price / credits | Global max provider margin | BDT price / credits | BDT max provider margin* | Typical mixed use |
|---|---:|---:|---:|---:|---:|
| Boost | $4.99 / 400 | 83.1% | ৳199 / 120 | 86.5% | ~23 min global / ~7 min BDT |
| Plus | $9.99 / 1,000 | 84.1% | ৳399 / 300 | 86.0% | ~58 min global / ~17 min BDT |
| Power | $19.99 / 2,400 | 83.6% | ৳699 / 650 | 84.3% | ~141 min global / ~38 min BDT |

\* Before fixed infrastructure allocation; includes the placeholder local fee.

## Security and misuse controls

- Provider keys never reach the desktop client. `deepgram-token` now returns
  HTTP 410 and the authenticated relay owns the Deepgram connection.
- One active lease per user and audio lane; a user can have at most the required
  microphone and system-audio streams. `flux-relay` disables the Supabase
  gateway JWT check required for WebSocket upgrades, then validates the bearer
  token itself with Supabase Auth before any lease or provider socket is opened.
  Each relay renews before the Free-plan Edge worker limit and reconnects
  through a fresh server decision.
- Server-timed billing, atomic reservation, exact refund reconciliation, bounded
  16 KB frames, 512 KB backpressure ceiling, bounded socket lifetime, and
  maximum two lanes prevent copied-client spend amplification.
- Credit pack fulfillment is webhook-only, amount-verified, metadata-bound, and
  idempotent on Stripe Checkout session ID. Client-supplied credit counts are
  ignored.
- AI proxy keeps model/request allowlists, measured-token reconciliation, input
  size caps, output caps, rate limits, and refunds failed provider calls.
- Screenshot capture requires an explicit eligible external window, excludes the
  app's own windows, and does not silently fall back to full-display capture.
- The admin health view is passive. It reports real traffic without burning paid
  provider calls merely to turn a status indicator green.

## Deployment and remaining release gates

Completed on the linked production Supabase project:

- Applied the cost, pack, health, Flux lease, privacy-grant, lease-handoff, and
  ambiguity-fix migrations with matching local/remote versions.
- Deployed `flux-relay`, `deepgram-token`, `ai-proxy`, `create-checkout`,
  `create-portal`, and `stripe-webhook`.
- Created and persisted the three USD Stripe Price IDs. BDT Price IDs remain
  intentionally empty, so local checkout cannot be started prematurely.
- Configured the canonical site/return origin and ran an authenticated signed-app
  meeting through two Flux lanes. Real audio produced live text; the planned
  90-second rotation succeeded; every lease finalized from server time.
- Promoted the verified Vercel build to production on 2026-08-18. The canonical
  alias is `https://web-kappa-lake-37.vercel.app`.

Still gated before a public release:

- Complete one Stripe test-mode Checkout purchase and confirm webhook credit
  fulfillment plus idempotent replay in the signed-in billing UI.
- Complete signed-in admin-browser QA using the existing admin account; the
  desktop test account is deliberately not a staff account.
- Keep Bangladesh checkout disabled until a signed local gateway contract and
  webhook verifier replace the placeholder fee assumption.
