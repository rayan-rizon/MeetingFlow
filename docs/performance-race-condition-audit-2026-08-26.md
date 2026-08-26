# Performance and Race-Condition Audit

**Date:** 2026-08-26  
**Scope:** Swift macOS app, Rust core/bindings, Next.js web app, Supabase Edge Functions and migrations  
**Method:** Four independent read-only subsystem reviews, followed by source-level cross-checking. No production code was changed.

## Executive Summary

| ID | Severity | Category | Finding | Confidence |
|---|---|---|---|---|
| P1 | High | Reliability / performance | Provider and Stripe `fetch` calls have no cancellation deadline | High |
| P2 | High | Race condition / billing | Stripe subscription webhooks accept stale or out-of-order events | High |
| P3 | Medium | Performance | Deepgram pre-roll buffer performs repeated `Array.removeFirst` copies | High |
| P4 | Low | Performance | Rust response-cache trimming can become quadratic | High |

## P1: Outbound Provider Calls Have No Deadline

**Evidence**

- [supabase/functions/ai-proxy/index.ts](../supabase/functions/ai-proxy/index.ts#L837) calls Gemini without `AbortSignal.timeout` or an equivalent deadline.
- [supabase/functions/ai-proxy/index.ts](../supabase/functions/ai-proxy/index.ts#L861) does the same for streaming Gemini.
- [supabase/functions/ai-proxy/index.ts](../supabase/functions/ai-proxy/index.ts#L930) and [supabase/functions/ai-proxy/index.ts](../supabase/functions/ai-proxy/index.ts#L959) call OpenRouter without a deadline.
- [supabase/functions/ai-proxy/index.ts](../supabase/functions/ai-proxy/index.ts#L1049) and [supabase/functions/ai-proxy/index.ts](../supabase/functions/ai-proxy/index.ts#L1087) call OpenAI without a deadline.
- [supabase/functions/ai-proxy/index.ts](../supabase/functions/ai-proxy/index.ts#L1130) calls OpenRouter STT without a deadline.
- The same pattern exists in [supabase/functions/stripe-webhook/index.ts](../supabase/functions/stripe-webhook/index.ts#L13), [supabase/functions/create-checkout/index.ts](../supabase/functions/create-checkout/index.ts#L22), and [supabase/functions/create-portal/index.ts](../supabase/functions/create-portal/index.ts#L22).

**Impact**

A provider connection that never completes holds an Edge Function invocation until the platform terminates it. For AI requests, this can leave a credit reservation active longer than intended, consume concurrency, delay the client response, and amplify retries. Stripe webhook processing can similarly remain open and cause duplicate delivery after Stripe's retry threshold is reached.

**Recommended improvement**

Use one shared deadline helper around every external request. Abort on a bounded timeout appropriate to the operation, classify timeout errors separately, and ensure reservation/lease finalization runs from a `finally` path. Add tests for a never-resolving upstream and a slow-streaming upstream.

## P2: Stripe Subscription State Is Vulnerable to Stale Event Overwrites

**Evidence**

- [supabase/functions/stripe-webhook/index.ts](../supabase/functions/stripe-webhook/index.ts#L113) upserts subscription state using only `onConflict: "user_id"`.
- [supabase/functions/stripe-webhook/index.ts](../supabase/functions/stripe-webhook/index.ts#L449) processes `customer.subscription.created` and `customer.subscription.updated` through that upsert.
- [supabase/functions/stripe-webhook/index.ts](../supabase/functions/stripe-webhook/index.ts#L464) writes `updated_at` using local webhook receive time rather than Stripe event creation time or subscription version.
- There is no `stripe_event_id`, event-created timestamp, or monotonic subscription revision persisted or checked in the migrations/search results.
- The unique Stripe indexes in [supabase/migrations/20260326_stripe_webhook_schema.sql](../supabase/migrations/20260326_stripe_webhook_schema.sql#L21) protect lookup uniqueness, not event ordering.

**Impact**

Stripe can deliver events more than once and out of order. If an older `customer.subscription.updated` or `invoice.payment_failed` arrives after a newer successful update, the older status or plan can overwrite current access. Concurrent webhook invocations can produce the same result because each handler performs an unconditional update/upsert. This can incorrectly downgrade access, mark a paid account `past_due`, or restore a canceled plan.

Credit-pack fulfillment is better protected: [supabase/migrations/20260812140858_cost_based_credits_packs_and_health.sql](../supabase/migrations/20260812140858_cost_based_credits_packs_and_health.sql#L107) uses the unique checkout-session ID and `ON CONFLICT DO NOTHING`. That protection does not cover subscription rows.

**Recommended improvement**

Persist processed Stripe event IDs and reject duplicates. Persist Stripe event creation time or subscription version and update only when incoming state is newer. For status-only events such as payment failure, condition the update on the stored subscription revision/timestamp. Add tests that deliver `updated -> failed -> updated` and duplicate events concurrently.

## P3: Deepgram Pre-Roll Uses Repeated Front Removal

**Evidence**

[Sources/MeetingFlow/Services/STT/DeepgramFluxEngine.swift](../Sources/MeetingFlow/Services/STT/DeepgramFluxEngine.swift#L171) appends each incoming audio chunk, then [DeepgramFluxEngine.swift](../Sources/MeetingFlow/Services/STT/DeepgramFluxEngine.swift#L177) executes `samples.removeFirst(samples.count - capacity)` whenever the fixed 1.5-second ring exceeds capacity.

**Impact**

Swift `Array.removeFirst(k)` shifts the remaining elements. With 16 kHz audio, the buffer holds about 24,000 floats and receives roughly 4,800 samples per 300 ms chunk. During sustained capture, each overflow can copy most of the ring while holding the `NSLock`, increasing CPU and lock hold time on the audio path. Capacity is bounded, so this is not a memory leak, but it is avoidable repeated work.

**Recommended improvement**

Use a circular buffer or a read index with infrequent compaction, matching the already-used strategy in [Sources/MeetingFlow/Services/Audio/FloatSampleChunkBuffer.swift](../Sources/MeetingFlow/Services/Audio/FloatSampleChunkBuffer.swift#L1). Preserve append/drain ordering and add a stress benchmark for sustained audio capture.

## P4: Rust Response-Cache Trimming Can Be Quadratic

**Evidence**

[shared/crates/core/src/response_cache.rs](../shared/crates/core/src/response_cache.rs#L191) recomputes total entry bytes by scanning every entry on each loop iteration. It then scans all access timestamps again to find the LRU entry at [response_cache.rs](../shared/crates/core/src/response_cache.rs#L202). Removing many entries therefore performs repeated full-map scans.

**Impact**

`trim_to_size` can reach $O(n^2)$ work when a large cache must be reduced substantially. The operation holds the cache mutex for the entire trim, blocking concurrent cache reads/writes. This is low severity because trimming is not the audio hot path and cache capacity bounds the usual `n`.

**Recommended improvement**

Track total estimated bytes incrementally and maintain an eviction structure, or collect/sort eviction candidates once per trim. Keep the lock scope bounded where practical and benchmark large-cache trimming.

## Cross-Checked Areas With No Verified Finding

- **Credit reservation race:** latest reservation migrations lock the usage summary and credit balance rows with `FOR UPDATE`; stream lease creation also uses per-user/lane advisory locks. No verified concurrent double-spend was found in those paths.
- **Stripe credit-pack duplicate fulfillment:** unique checkout-session protection is present.
- **Swift audio chunk accumulation:** `FloatSampleChunkBuffer` uses a read index and infrequent compaction rather than front-removing per chunk.
- **Web admin data loading:** independent reads in the inspected admin pages use `Promise.all`; no verified waterfall or unpaginated user-directory query was found.
- **Deepgram socket ordering:** the socket holder uses a lock and the caller documents synchronous ordered sends; no verified send-order race was found.
- **ScreenCaptureKit callback queue:** audio and screen outputs are registered on a serial processing queue, so the inspected callback counter did not qualify as a verified race.

## Suggested Priority

1. Add outbound request deadlines and guaranteed cleanup around reservations/leases.
2. Make Stripe subscription updates idempotent and monotonic.
3. Replace pre-roll front removal with a circular/read-index buffer.
4. Optimize cache trimming if profiling shows it is material.
