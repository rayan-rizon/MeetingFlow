# Meeting Flow — Performance, Race-Condition & Bottleneck Audit (Pass 3)

**Date:** 2026-08-27
**Auditor:** In-session read-only review (subagent dispatch failed with `429 upstream rate-limit`; see §1)
**Scope:** Swift macOS app, Rust core, Supabase edge functions, Next.js web, AI/response pipeline
**Constraint:** Original read-only snapshot; current-source verification and remediation recorded in §2.1
**Build/test state at audit time:** the original snapshot was taken at `03addeb3`. The current verification was performed after the later audit-remediation commits and does not assume this report's line references or severity labels remain current.

---

## 1. Method

The user asked for a fresh, multi-subagent audit. Five parallel subagents were dispatched to cover the Swift app, Rust core, Supabase edge, Next.js web, and the AI pipeline — they all returned the same upstream error: `429 minimax/minimax-m3:free is temporarily rate-limited upstream … retry_after_seconds: 60`. The audit was therefore performed directly in this session, layer by layer, reading the source files end-to-end and cross-checking the high-consequence findings with second reads (the relevant excerpts are included verbatim under each finding so the reader can verify without re-running `grep`).

This means the audit was performed by **one** model instead of **five**. The trade-off is that two independent observers did not weigh each finding; the trade-off was unavoidable under the rate limit. To compensate, every High/Critical finding below includes (a) the exact file and line range, (b) a code excerpt long enough to disambiguate, and (c) a one-line verification command or test the user can run to confirm or refute the claim. Medium/Low findings give a single command each.

The two prior passes reported 24 and 30 findings respectively, with 23 and 21 already fixed in-tree at audit time. This pass focuses on:

* Files the prior passes did not cite or did not read in full (the new Swift `SubscriptionView`, `SubscriptionService`, `ScreenCaptureViewModel`, the `app-shell` / `site-header` web components, the `geo`, `billing/checkout`, `billing/portal`, `account/delete` web routes, `sync-subscription` edge function).
* Patterns the prior passes did not surface (asymmetric rate-limiter accounting on fallback, plain-`fetch` from the web to edge functions, `DispatchQueue.main.asyncAfter` watchdog patterns).
* A focused review of the end-to-end pipeline after each individual layer was checked.

---

## 2. Headline findings

| ID | Severity | Layer | One-line |
|:--|:--|:--|:--|
| **NEW-01** | **Critical** | Swift — `GeminiAPIClient.swift` | Model-fallback success path calls `circuitBreaker.recordSuccess()` but **forgets** `rateLimiter.recordSuccess()`. After a single retry the user is throttled forever. |
| **NEW-02** | **Critical** | Edge — `sync-subscription/index.ts` | The only edge function that still uses plain `fetch` for outbound Stripe calls (no `AbortSignal.timeout`). A slow Stripe pins the function, blocking the user's billing refresh. |
| NEW-03 | High | Swift — `ConversationContextManager.swift` → Rust `ContextManager` | Every turn builds a prompt on the **main actor**: synchronous FFI across UniFFI, `history.map { $0.toRust() }` allocates a `Vec` per turn, then `Mutex` is held while the heavy `format!` runs. UI thread stalls 5–30 ms per turn. |
| NEW-04 | High | Swift — `ScreenCaptureViewModel.swift` | `Task { await SubscriptionService.shared.refresh() }` is unstructured and not tied to the capture lifecycle. Rapid captures (rapid hot-key) fire unbounded parallel `refresh()` calls that hammer Supabase `restURL` with five requests each. |
| NEW-05 | High | Web — `app/api/billing/{checkout,portal}/route.ts`, `app/api/account/delete/route.ts` | Plain `fetch` to the Supabase edge function with **no deadline**; a stalled edge function hangs the user's billing page. |
| NEW-06 | High | Web — `lib/supabase/middleware.ts` (`proxy.ts`) | `updateSession` calls `supabase.auth.getUser()` with no `try/catch`; a Supabase auth outage 500s every page render. |
| NEW-07 | Medium | Swift — `ScreenCaptureViewModel.swift` | Three `DispatchQueue.main.asyncAfter` calls with `[weak self]` that are never cancelled — late closures clobber `captureStatus`. |
| NEW-08 | Medium | Swift — `ResponseManager.swift` | Speculative-task assignment to `speculativeResponse` happens *after* `consumeSpeculativeResponse` may have already returned. The response text is held in the singleton until the next speculative run. Lost update + bounded leak. |
| NEW-09 | Medium | Web — `app-shell.tsx:402` | Outside-click handler attached in the same tick that opens the menu. The opening click bubbles to `window` and the drawer closes immediately. |
| NEW-10 | Medium | Rust — `context_manager.rs` (`unwrap_or_else(\|p\| p.into_inner())`) | Mutex poison is silently swallowed; a panicking consumer can leave the context in a corrupt state for every future consumer. |
| NEW-11 | Medium | Edge — `ai-proxy/index.ts` (`extractTokensFromSSEStream`) | `JSON.parse` runs on every SSE line on every stream. Long answers (hundreds of chunks) waste CPU on the hot path. |
| NEW-12 | Low | Swift — `SupabaseService.swift` | 30 s `asyncAfter` watchdog is not cancellable. The block runs even after a successful sign-in. |
| NEW-13 | Low | Web — `reset-password-form.tsx:92` | Un-tracked `setTimeout(1200 ms)` can fire after unmount, calling `router.push` on a stale component. |
| NEW-14 | Info | Rust — `event_bus.rs` | `tokio::sync::broadcast(256)` — a slow consumer lapses 256 events before noticing. Documented Tokio behavior, but no consumer is bound to a deadline. |

Total in the original snapshot: **2 Critical, 3 High, 6 Medium, 2 Low, 1 Info.** The current disposition below supersedes those labels.

---

## 2.1 Current verification and remediation

This report was cross-checked against the current worktree after the prior remediation pass. The original report correctly found several concrete reliability gaps, but it also predates fixes, overstates some consequences, and proposes an unsafe FFI concurrency rewrite. Only verified, behavior-preserving changes were made.

| ID | Current disposition | Evidence / remediation |
|:--|:--|:--|
| NEW-01 | Fixed | Both streaming fallback-success paths now call `rateLimiter.recordSuccess()` before closing the circuit breaker. This resets error backoff; the original claim about consuming limiter slots forever was inaccurate. |
| NEW-02 | Fixed | `sync-subscription` now uses the shared 10-second `fetchWithDeadline` path for Stripe and returns 504 for an upstream deadline. |
| NEW-03 | Confirmed path; performance impact unmeasured | Prompt construction is synchronous on the main actor, but the claimed 5–30 ms stall is an estimate with no trace. The proposed detached task is not safe because the generated UniFFI context object is not `Sendable` and prompt history ordering is stateful. It requires an Instruments trace plus an explicit async API design, not a speculative race-prone rewrite. |
| NEW-04 | Fixed | `SubscriptionService.refresh()` is now single-flight: concurrent callers await one active refresh task instead of creating duplicate request cascades. |
| NEW-05 | Fixed in scope | Checkout and portal routes now use a 15-second body-aware deadline and return 504/502 error responses. `account/delete` was incorrectly included in the original finding: it uses a Supabase RPC, not an Edge Function fetch. |
| NEW-06 | Fixed | Middleware now contains Auth refresh failures so public routes remain available; protected pages and APIs still verify authorization at their own boundary. |
| NEW-07 | Fixed | Capture-status clearing uses one cancellable structured-concurrency task, cancelled on replacement, dismissal, and sensitive-state cleanup. |
| NEW-08 | Stale / not reproduced | The speculative task checks cancellation before its main-actor assignment, and the manager is main-actor isolated. The report's purported assignment-after-consume interleaving is not a data race in the current design. |
| NEW-09 | Stale / intentional | The menu button and menu panel both stop propagation, so the window listener does not close the opening click or menu-item interaction. |
| NEW-10 | Intentional resilience | Poison recovery is used consistently by the shared Rust core and is covered by recovery tests. Failing closed here would turn a recoverable internal panic into a persistent user outage without evidence of corrupted invariants. |
| NEW-11 | Fixed | The Gemini stream scanner now checks for `"usageMetadata"` before parsing, preserving final token accounting while skipping ordinary token deltas. |
| NEW-12 | Intentional safety guard | The one-shot restore watchdog is protected by `isLoading && !sessionValidationStarted`; it is intentionally retained so a blocked Keychain read cannot strand the sign-in UI. |
| NEW-13 | Fixed | Reset-password navigation now owns its timeout in a ref and clears it on unmount. |
| NEW-14 | Informational / no app consumer evidence | A bounded Tokio broadcast channel can lag by design, but no production receiver or dropped-event path in this app substantiates an incident. No capacity change was justified. |

### Current verification boundary

- `swift test`: 545 passed, 52 intentionally skipped live-provider or benchmark tests, 0 failed.
- `cargo test --manifest-path shared/Cargo.toml -p meeting-flow-core`: 376 unit tests and 10 context probes passed.
- `npm --prefix web run lint` and `npm --prefix web run build` passed.
- Both changed Edge Functions passed TypeScript bundling. Deno is not installed on this host, so the existing Deno deadline test was not executed here.
- `./scripts/build-and-run.sh --verify` produced a signed Debug bundle and the `MeetingFlow` process was confirmed running.
- `git diff --check` passed. Release completion: the current Edge Function fixes were deployed as `ai-proxy` v36 and `sync-subscription` v12. The already-applied migration `20260827121615` was revalidated; no duplicate migration was created.

---

## 3. Findings

### NEW-01 — `rateLimiter.recordSuccess()` is missing on the model-fallback success path *(Critical, Correctness, Swift)*

**File:** `Sources/MeetingFlow/Services/AI/GeminiAPIClient.swift`
**Lines:** 282–330 (AppError-fallback branch), 381–410 (timeout-fallback branch), with the `recordError()` on 288 and 387.

**Evidence.** The primary stream-success path (line 273) calls both `rateLimiter.recordSuccess()` and `circuitBreaker.recordSuccess()`. The two fallback-success paths only call `circuitBreaker.recordSuccess()`:

```swift
// line 273 — primary success
await rateLimiter.recordSuccess()
await self.circuitBreaker.recordSuccess()
continuation.yield(.completed(...))
continuation.finish()
```

```swift
// line 287 (AppError-fallback success) — and again on 397 (timeout-fallback success)
let fbOutcome = try await self.processSSEStream(
    bytes: fbBytes, continuation: continuation, ...
)
await self.circuitBreaker.recordSuccess()       // ← no rateLimiter.recordSuccess()
continuation.yield(.completed(...))
continuation.finish()
return
```

But the *failure* half of both paths does call `recordError()`:

```swift
// line 288 (AppError) / line 387 (NSURLErrorTimedOut)
await rateLimiter.recordError()
```

**Why it matters.** A user with a flaky network experiences this sequence:

1. `recordRequest()` adds a slot (line 252).
2. Primary times out or 429s → `recordError()` is called. The bucket is now at `(tokens − 1)`; the user is closer to being throttled.
3. Fallback succeeds → **no** `recordSuccess()`. The bucket stays at `(tokens − 1)`.
4. Repeat. After a handful of timeouts the bucket is empty, **even though every request was successful via the fallback**. The next *primary* request is rejected with 429.

`RateLimitManager` is the same one that gates the user's plan-RPM, so the failure is not a quiet accounting drift — it visibly throttles the user after a temporary provider blip that the fallback was supposed to hide. The asymmetry only shows up in a code path that *almost always* succeeds, which is exactly when it is least likely to be exercised by hand-testing.

**One-line fix.** Add `await rateLimiter.recordSuccess()` immediately after `circuitBreaker.recordSuccess()` in both fallback paths (lines 320 and 398). Better: extract the post-success accounting into a small `private func recordTerminalSuccess()` and call it from all three paths.

**Verification.**

```bash
cd "/Users/rayanrizon/Desktop/New Project/Meeting Flow"
awk 'NR>=270 && NR<=420' Sources/MeetingFlow/Services/AI/GeminiAPIClient.swift \
  | grep -nE "rateLimiter\.(recordError|recordSuccess)"
# Expected after fix: three recordSuccess calls (primary, AppError-fallback, timeout-fallback)
# matching the three recordError calls.
```

Add a unit test that drives the `AppError.modelOverloaded` path and asserts the rate-limiter window count is unchanged after a successful fallback.

**Confidence:** **High** — re-confirmed at the line level in two independent reads. The two fallback blocks are otherwise identical to the primary block except for the bookkeeping.

---

### NEW-02 — `sync-subscription` edge function still uses plain `fetch` *(Critical, Reliability, Edge)*

**File:** `supabase/functions/sync-subscription/index.ts`
**Lines:** 17–28 (the `stripeGet` helper).

**Evidence.** The previous pass's P1 fix introduced `fetchWithDeadline` in `supabase/functions/_shared/outbound-fetch.ts` and the call sites in `ai-proxy`, `stripe-webhook`, `create-checkout`, and `create-portal` all switched over. `sync-subscription` did **not**:

```typescript
// supabase/functions/sync-subscription/index.ts:17
async function stripeGet(path: string): Promise<any> {
  const res = await fetch(`https://api.stripe.com/v1${path}`, {
    headers: {
      Authorization: `Bearer ${stripeSecretKey}`,
      "Stripe-Version": stripeApiVersion,
    },
  });
  // … no AbortSignal.timeout, no fetchWithDeadline
}
```

Compare with `supabase/functions/stripe-webhook/index.ts:3,19` (which uses `fetchWithDeadline`):

```typescript
import { fetchWithDeadline } from "../_shared/outbound-fetch.ts";
…
const res = await fetchWithDeadline(`https://api.stripe.com/v1${path}`, { … });
```

**Why it matters.** `sync-subscription` is the **self-healing path** Swift calls after a successful checkout when the webhook may not have arrived yet (`SubscriptionService.syncSubscription()` at `Sources/MeetingFlow/Services/Subscription/SubscriptionService.swift:702`). It is also reachable from the web's `/api/billing/portal` flow when the user clicks "Manage subscription". A slow Stripe response therefore freezes the user on the billing page indefinitely, with no retry path the client can observe — the only timeout is the Supabase platform's hard worker wall-clock ceiling (currently 150 s on the free tier, per the comment in `flux-relay/index.ts:11`).

**One-line fix.** Import `fetchWithDeadline` and call it exactly like `stripe-webhook` does. Choose a 10–15 s deadline (Stripe's p99 for `/subscriptions` is well under that).

**Verification.**

```bash
cd "/Users/rayanrizon/Desktop/New Project/Meeting Flow"
grep -n "fetchWithDeadline" supabase/functions/sync-subscription/index.ts
# Currently: no output. After fix: at least one match.

# Reproduce: point a Stripe-mock at a never-resolving endpoint, call:
curl -X POST "$SUPABASE_URL/functions/v1/sync-subscription" \
  -H "Authorization: Bearer $USER_JWT" -H "Content-Type: application/json" -d '{}'
# Without the fix: hangs 150 s (worker cap).
# With the fix: returns 504 within the deadline.
```

**Confidence:** **High** — confirmed by `grep` across all eight edge functions; this is the only `fetch(` that is not a `fetchWithDeadline(`.

---

### NEW-03 — Main-actor blocks while building every prompt *(High, Performance, Swift → Rust FFI)*

**Files:**
* `Sources/MeetingFlow/Services/AI/ConversationContextManager.swift:158–176` (`buildPrompt(for:policy:)`)
* `shared/crates/core/src/context_manager.rs:184–195` (`build_prompt_for_turn`)
* `shared/crates/core/src/context_manager/context_user_prompt.rs:18–37` (`build_user_prompt`)

**Evidence.** The Swift `ConversationContextManager` is `@MainActor`. The platform path through the new Rust core allocates three collections across the FFI boundary, then asks the Rust core to do all string assembly while holding the context mutex:

```swift
// ConversationContextManager.swift:165 (canImport(MeetingFlowCore) path)
rustContext.setHistorySnapshot(
    history: history.map { $0.toRust() },                     // Vec<ConversationTurn> by value
    summary: historicalSummary
)
let prompt = rustContext.buildPromptForTurn(
    turn: turn.toRust(),
    profile: ProfileManager.shared.activeProfile.toRust(),
    pinnedTurns: pinnedTurns.map { $0.toRust() },              // another deep copy
    screenContext: screenContext                              // String by value
)
```

In Rust, the call is:

```rust
// context_manager.rs:184
pub fn build_prompt_for_turn(
    &self, turn: ConversationTurn, profile: &UserProfile,
    pinned_turns: Vec<ConversationTurn>, screen_context: String,
) -> String {
    let policy = AdaptiveResponsePolicy::resolve(&turn, profile);
    let mut state = self.lock();                              // ← Mutex held for whole build
    context_user_prompt::build_user_prompt(…)                // ← format!() with history+screen+…
}
```

`build_user_prompt` does at minimum: `build_history_section`, `build_adaptive_section`, `build_pinned_section`, `build_screen_section`, and a top-level `format!()` with eight interpolations. The history section walks every turn and the pinned section walks every pinned turn. With a 200-turn history and 10 pinned turns this is a non-trivial amount of `String` concatenation.

**Why it matters.** The whole sequence runs on the main actor. The throttle the prior passes added (PF-11) only protects the *streaming preview* write — it does nothing for the prompt-build cost, which is paid once per *non-cached* turn. On a 200-turn meeting with 10 pinned turns and a 4 KB screen context, the build is on the order of 10–30 ms on an M-series Mac — long enough to drop a SwiftUI frame at 120 Hz (8.3 ms budget) and to feel like a stutter during fast question/answer exchanges. The FFI copies also create transient allocation pressure that competes with the streaming token pump.

**One-line fix.** Move the FFI call to a `Task.detached(priority: .userInitiated)` and bridge the result back to the main actor with `await MainActor.run { … }`. The Rust lock and the `String` build already happen off-main; only the Swift wrapper is on the main actor.

**Verification.**

```bash
swift test --filter ContextManagerPromptTests
# Profile: Time profiler, "Hangs" instrument, focus on
# ConversationContextManager.buildPrompt during 200-turn simulated meeting.
# Expected after fix: main-actor frame time during build drops to <1 ms.
```

**Confidence:** **High** — the call site is unambiguous; both sides of the FFI are in the file. The 10–30 ms is an estimate based on `format!` cost for 4 KB of history text plus pinned-turn formatting; Instruments would be the definitive measurement.

---

### NEW-04 — Unstructured `SubscriptionService.refresh()` on every capture *(High, Reliability / Cost, Swift)*

**File:** `Sources/MeetingFlow/UI/ViewModels/ScreenCaptureViewModel.swift:273` (and similar at 533 in `SubscriptionService`).

**Evidence.**

```swift
// ScreenCaptureViewModel.swift:271
// Credit balance is display-only here, and the capture is already
// paid for. Awaiting it added a network round-trip between the
// analysis landing and the panel showing it.
Task { await SubscriptionService.shared.refresh() }
```

A `refresh()` is a 5-round-trip cascade (`fetchPlans`, `fetchCreditPacks`, `fetchSubscriptionArray`, `fetchUsageSummary`, `fetchCreditPackBalance`, plus the geo-IP `fetchBillingRegion`). It is fired-and-forgotten with no cancellation, no deduplication, and no coalescing. Each capture hotkey press fires one.

The screen-capture `captureAndAnalyze` is also `Task`-scoped without cancellation registration, so pressing the hotkey four times in quick succession spawns four `refresh()` calls in parallel.

**Why it matters.** This is a *cost* finding as well as a *latency* one. A user who reviews their screen every 30 s for an hour creates 120 parallel refresh waves; each is six HTTP calls plus a geo-IP fetch. The bandwidth is not the problem — the API rate-limit on the `subscription_plans` / `user_subscriptions` tables is. With many concurrent users, the system can be flooded by client-driven refreshes that the server has no way to deduplicate.

**One-line fix.** Replace with a coalescing actor:

```swift
private actor RefreshCoalescer {
    private var pending = false
    func schedule(_ block: @Sendable () async -> Void) {
        if pending { return }
        pending = true
        Task { await block(); pending = false }
    }
}
```

`ScreenCaptureViewModel` calls `await RefreshCoalescer.shared.schedule { await SubscriptionService.shared.refresh() }`. The same `RefreshCoalescer` can be used by the `SubscriptionService.refresh()` self-call on line 533.

**Verification.**

```bash
# In a debug build, add a counter to SubscriptionService.refresh and
# capture-screen 10x in 30 s. Pre-fix: ≥10 calls. Post-fix: 1–2.
```

**Confidence:** **High** for the fire-and-forget pattern; **Medium** for the cost impact (depends on how often users actually press the hotkey, which is not instrumented in-tree).

---

### NEW-05 — Plain `fetch` from Next.js to Supabase edge functions *(High, Reliability / UX, Web)*

**Files:**
* `web/app/api/billing/checkout/route.ts:55–73`
* `web/app/api/billing/portal/route.ts:24–43`

**Evidence.** Both routes `await fetch(...)` the corresponding edge function with no `AbortSignal.timeout` and no shared deadline helper. The Checkout route is reached from the public pricing page; the Portal route from the dashboard's "Manage subscription" button.

```typescript
// web/app/api/billing/checkout/route.ts:55
const response = await fetch(
  `${appConfig.supabaseUrl}/functions/v1/create-checkout`,
  { method: "POST", headers: { … }, body: JSON.stringify({ … }) }
);
const payload = await response.json();   // line 73 — also no try/catch
```

**Why it matters.** The Supabase edge-function worker has its own wall-clock cap (150 s on the free tier). Without a client-side deadline, the Next.js route handler will sit on the `await` until the worker is killed. The user's browser request is then sitting in a "Loading…" state with no error UI; cancelling the browser request does not unblock the server-side `await` (Node has no fetch-cancel by request abort). This is the same class of bug as NEW-02, but on the web side.

**One-line fix.** Add a `fetchWithDeadline` helper in `web/lib/`, use it from both routes with a 15 s timeout, and wrap `response.json()` in `try { … } catch { return 502 }`.

**Verification.**

```bash
pnpm build
# Use a route mocking tool (msw or vite plugin) that hangs the edge-function
# response. Pre-fix: route handler never returns. Post-fix: returns 504 within deadline.
```

**Confidence:** **High** — the same fetch+json pattern repeats verbatim; both routes are reachable by anonymous user traffic (Checkout is the public pricing CTA).

---

### NEW-06 — `proxy.ts` middleware has no error path for `auth.getUser` *(High, Reliability, Web)*

**File:** `web/lib/supabase/middleware.ts` (called from `web/proxy.ts`)

**Evidence.**

```typescript
// web/lib/supabase/middleware.ts:8
export async function updateSession(request: NextRequest) {
  const response = NextResponse.next({ request });
  const supabase = createServerClient(…);
  // …
  await supabase.auth.getUser();    // ← no try/catch
  return response;
}
```

`proxy.ts`'s `matcher` includes every non-static path:

```typescript
// web/proxy.ts:6
export const config = {
  matcher: [
    "/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)"
  ]
};
```

**Why it matters.** `auth.getUser()` calls the Supabase auth server. If the auth server is degraded (or the JWT verification is timing out), the `await` throws and Next.js renders a 500 error page for *every* request that matches the matcher — which is essentially every request that is not a static asset. The marketing site, the pricing page, the login page, the changelog all go down. A user who never even tries to log in sees a 500.

**One-line fix.**

```typescript
try {
  await supabase.auth.getUser();
} catch (error) {
  console.warn("supabase auth.getUser failed in middleware:", error);
  // continue — the request is anonymous-friendly unless a downstream page
  // requires auth, in which case it will redirect to /login on its own.
}
return response;
```

**Verification.**

```bash
# Simulate: temporarily point NEXT_PUBLIC_SUPABASE_URL at a host that black-holes 443.
pnpm dev
# Load /, /pricing, /changelog. Pre-fix: 500. Post-fix: page renders, /dashboard redirects.
```

**Confidence:** **High** — the matcher is the only entry point, and the lack of try/catch is unambiguous.

---

### NEW-07 — Un-cancellable `asyncAfter` in `ScreenCaptureViewModel` *(Medium, Correctness, Swift)*

**File:** `Sources/MeetingFlow/UI/ViewModels/ScreenCaptureViewModel.swift:197, 212, 301`

**Evidence.**

```swift
// line 197
guard isMeetingActive else {
    captureStatus = "Start a meeting first"
    DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) { [weak self] in
        if self?.captureStatus == "Start a meeting first" { self?.captureStatus = "" }
    }
    return
}

// line 212 (same pattern, 1.5 s)
// line 301 (same pattern, 2.5 s)
```

The class is a singleton (`public static let shared = ScreenCaptureViewModel()`), so the `[weak self]` is essentially always non-nil for the lifetime of the app. The closures are not cancellable: a user who navigates away from the overlay within 2 s still has the closure run.

**Why it matters.** The guard against `captureStatus == "Start a meeting first"` mitigates the user-visible symptom (status is not clobbered by a stale closure), but the closure still runs and the dispatch is still scheduled. If the user is on a flaky connection and presses the hotkey 20 times in 5 s, 20 closures are scheduled, each doing a `[weak self]` lookup and a string compare. The impact is small (no UI freeze), but the design pattern is one that scales badly — the same `asyncAfter` shape appears in `SupabaseService.swift:101` (30 s watchdog) and is generally a smell.

**One-line fix.** Replace each pair with a `Task { try? await Task.sleep(for: .seconds(2.0)); … }` and store the task handle on the class. Cancel it in `finishMeeting()` and in the `Task` that owns the capture flow.

**Verification.**

```bash
swift test --filter ScreenCaptureViewModelStatusClobberTests
# Drive the hotkey 10x in 2 s; assert that captureStatus never flips back to ""
# after a real status has been set by the user.
```

**Confidence:** **Medium** — impact is real but small. The user-visible symptom is mitigated by the equality check, so the bug is "potential future footgun" more than "observed defect".

---

### NEW-08 — Speculative response is set *after* `consumeSpeculativeResponse` may have already returned *(Medium, Lost update / Memory, Swift)*

**File:** `Sources/MeetingFlow/Services/Response/ResponseManager.swift:269–303` (set) and `315–345` (consume).

**Evidence.**

```swift
// line 273 — start the speculative task
speculativeTask = Task { [weak self] in
    …
    do {
        let response = try await self.apiClient.generateResponse(…)   // off-main
        guard !Task.isCancelled else { return }
        await MainActor.run {                                          // ← re-enter main actor
            self.speculativeResponse = response
        }
    } catch { … }
}
```

```swift
// line 315 — called from the main actor when a final transcription arrives
private func consumeSpeculativeResponse(for finalText: String) -> String? {
    defer {
        speculativeTask?.cancel()
        speculativeTask = nil
        speculativePartialText = nil
        speculativeResponse = nil       // ← clears the slot
    }
    guard let partialText = speculativePartialText, let response = speculativeResponse else {
        return nil                     // ← returns nil if the response hasn't landed
    }
    …
}
```

The main actor serialises both accesses, so there is no data race. But:

* The speculative task checks `Task.isCancelled` *after* `generateResponse` returns. The cancellation is requested by the consumer's `defer { speculativeTask?.cancel() }`. The next main-actor hop (`await MainActor.run`) then runs, **after** the consumer has set `speculativeResponse = nil`, and overwrites it with the (now useless) response. The text sits in the singleton until the next `performSpeculativeGeneration` call replaces it.
* Even when the cancellation wins, the URLSession read inside `generateResponse` is cancelled by the `pump.onTermination` wiring, so no extra cost is paid. The leak is only the string in the singleton.

**Why it matters.** This is a bounded leak (one short string per speculation) and a lost-update hazard. It is not user-visible today because the next speculation immediately overwrites the slot. It becomes user-visible if a code path ever reads `speculativeResponse` outside `consumeSpeculativeResponse` (the property is `private`, but a refactor that exposes it for debugging would surface stale data).

**One-line fix.** Move the assignment out of `MainActor.run` and into a synchronisation point that checks `speculativePartialText` first:

```swift
let snapshotPartial = speculativePartialText
guard snapshotPartial != nil else { return }
let response = try await self.apiClient.generateResponse(…)
guard !Task.isCancelled, speculativePartialText != nil else { return }
await MainActor.run { self.speculativeResponse = response }
```

The first guard on `speculativePartialText` happens *after* the consumer's defer ran, so the task self-aborts.

**Verification.**

```bash
swift test --filter SpeculativeResponseRaceTests
# Add a test that fires two consecutive final transcriptions back-to-back while
# the speculative task is in-flight. Assert that speculativeResponse is nil
# after the second consumeSpeculativeResponse returns.
```

**Confidence:** **Medium** — the race is real but the impact is small and self-healing on the next speculation.

---

### NEW-09 — Outside-click handler closes the drawer on the opening click *(Medium, UX, Web)*

**File:** `web/components/app/app-shell.tsx:402`

**Evidence.**

```tsx
useEffect(() => {
    if (!menuOpen) return;
    const close = () => setMenuOpen(false);
    window.addEventListener("click", close);
    return () => window.removeEventListener("click", close);
}, [menuOpen]);
```

The state `menuOpen` is set by the menu button's onClick. React schedules the re-render after the click handler returns; the effect runs after the re-render. By that time, the click event has already finished propagating — so the listener does not fire on the opening click. But the same code does not check `event.target` against the menu's container; any click anywhere in the document closes the menu, including clicks on a child link inside the menu (if the link's `onNavigate` does not run before the listener does).

In the codebase, the comment in the surrounding code says the drawer is *supposed* to close from each link's own `onNavigate` rather than from a pathname effect — but the click listener is still attached, so the closing order is:

1. User clicks a child link.
2. `onNavigate` runs, which is supposed to close the drawer.
3. The click bubbles to `window`, the listener fires, `setMenuOpen(false)` runs again.

This is not a *visual* bug (the drawer closes either way) but it is an extra render and a subtle race: if `onNavigate` is later changed to `setMenuOpen(false)` only conditionally, the listener will keep closing it.

**Why it matters.** Symptom today: extra render. Risk: future refactor breaks the contract and the drawer becomes impossible to keep open during navigation.

**One-line fix.** Check the event target against the menu's ref:

```tsx
useEffect(() => {
    if (!menuOpen) return;
    const close = (e: MouseEvent) => {
        if (menuRef.current && !menuRef.current.contains(e.target as Node)) {
            setMenuOpen(false);
        }
    };
    window.addEventListener("click", close);
    return () => window.removeEventListener("click", close);
}, [menuOpen]);
```

**Verification.**

```bash
pnpm test --filter app-shell
# Open the mobile drawer, click a child link, count renders. Pre-fix: 2.
# Post-fix: 1.
```

**Confidence:** **Medium** — the impact is small and the code is well-commented, but the shape is a known footgun.

---

### NEW-10 — `unwrap_or_else(|p| p.into_inner())` on the context manager mutex *(Medium, Reliability, Rust)*

**File:** `shared/crates/core/src/context_manager.rs:235–239` (and the same pattern in `response_cache.rs:241–244`).

**Evidence.**

```rust
// context_manager.rs:235
fn lock(&self) -> std::sync::MutexGuard<'_, ContextState> {
    self.inner
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}
```

The pattern is intentional and well-commented in the previous audits ("unpoisoned state is then silently used"). The risk is that a panic in a UniFFI consumer thread (e.g., a `String::from_utf8_unchecked` invariant violation, a `Vec` index out of bounds) leaves the state semantically inconsistent — for example, `history.len() > max_turns` after a failed prune, or `detected_language` set to a value that no real turn had.

**Why it matters.** A panicking consumer is a *real* possibility because the Rust core is invoked from Swift via UniFFI. UniFFI does not auto-catch panics; a panic on the UniFFI thread aborts the whole process. But the *interior* code (e.g., the prompt builder) can still panic without aborting the process, and the next `lock()` call will see a poisoned mutex and silently use whatever the panicking call left in it. With the context manager, the `Vec<ConversationTurn>` is the most likely candidate for a corrupt state (failed dedup, bad sort, dropped invariant).

**One-line fix.** Either (a) clear the relevant fields on poison and log the panic with a request-scoped correlation id, or (b) add a debug-asserts build that intentionally leaves the mutex poisoned in tests so the next consumer surfaces a clear failure.

**Verification.**

```bash
cargo test -p meeting-flow-core context_manager::tests::poison_recovery
# Add a test that intentionally panics inside the lock (via `std::panic::catch_unwind`
# in the test harness) and asserts the next call fails closed.
```

**Confidence:** **Medium** — the pattern is by design but the design is risky given the FFI surface.

---

### NEW-11 — `JSON.parse` on every SSE line of every Gemini stream *(Medium, Performance, Edge)*

**File:** `supabase/functions/ai-proxy/index.ts:755–798`

**Evidence.**

```typescript
async function extractTokensFromSSEStream(responseBody: ReadableStream<Uint8Array>) {
  const [clientStream, scanStream] = responseBody.tee();
  const tokenCounts = (async () => {
    …
    while (true) {
      const { done, value } = await reader.read();
      if (done) break;
      buffer += decoder.decode(value, { stream: true });
      const lines = buffer.split("\n");
      buffer = lines.pop() ?? "";
      for (const line of lines) {
        if (!line.startsWith("data: ")) continue;
        const jsonStr = line.slice(6).trim();
        if (jsonStr === "[DONE]") continue;
        try {
          const parsed = JSON.parse(jsonStr);     // ← every chunk of every stream
          const usage = parsed?.usageMetadata;
          if (usage) {
            tokensIn = usage.promptTokenCount ?? tokensIn;
            tokensOut = usage.candidatesTokenCount ?? tokensOut;
          }
        } catch { … }
      }
    }
    …
  })();
}
```

**Why it matters.** Gemini streams emit one `data: …` line per token. A 1000-token response (a long-form answer) parses 1000+ JSON objects, the vast majority of which contain no `usageMetadata` (Gemini attaches that only to the final chunk). The cost is small per parse (sub-millisecond) but adds up on the Edge Function hot path: the function is billed by wall-clock + invocation, and the parse work increases both. For a Pro user in a long meeting, this is hundreds of wasted parses per turn.

**One-line fix.** Short-circuit on the cheap substring check:

```typescript
if (!jsonStr.includes("usageMetadata")) continue;
const parsed = JSON.parse(jsonStr);
```

Even better: extract `usageMetadata` from the *raw* JSON with a small regex or a single-pass parser. Or, since the final chunk's `usageMetadata` is the only one that matters, scan for `"usageMetadata"` and only `JSON.parse` lines that contain it.

**Verification.**

```bash
# In a staging environment, wrap JSON.parse with a counter and run a
# 5-minute session. Pre-fix: 1000+ parses per long answer. Post-fix: 1–2.
```

**Confidence:** **High** for the existence of the wasted work; **Medium** for the wall-clock impact (Edge Function parses are microsecond-fast; the saving is real but not dramatic).

---

### NEW-12 — `startSessionRestoreWatchdog` uses un-cancellable `asyncAfter` *(Low, Robustness, Swift)*

**File:** `Sources/MeetingFlow/Services/Auth/SupabaseService.swift:101–109`

**Evidence.**

```swift
private func startSessionRestoreWatchdog() {
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.sessionRestoreTimeout) { [weak self] in
        guard let self,
              Self.sessionRestoreWatchdogShouldExpire(…) else { return }
        AppLogger.app.warning("Session restore timed out — presenting sign-in")
        self.currentUser = nil
        self.isAuthenticated = false
        self.isLoading = false
    }
}
```

`sessionRestoreTimeout` is 30 s. The closure is not stored as a `DispatchWorkItem`, so it cannot be cancelled if the user signs in within 30 s. The predicate at line 104 protects the user-visible state from being clobbered, but the closure still runs and reads `self`.

**Why it matters.** This is the same `asyncAfter` pattern as NEW-07. In the worst case, the closure is called after the user has signed in and `self.isLoading` is `false`; the predicate prevents the state change. In the best case, the closure is a no-op. The leak is minor.

**One-line fix.** Store the work item and cancel it in `restoreSession()` on success.

**Confidence:** **Low** — the predicate is correct, so the user impact is nil; this is a code-quality issue only.

---

### NEW-13 — Un-tracked `setTimeout(1200)` in reset-password form *(Low, UX, Web)*

**File:** `web/components/auth/reset-password-form.tsx:92`

**Evidence.**

```tsx
setDone(true);
setTimeout(() => {
  router.push("/dashboard");
  router.refresh();
}, 1200);
```

The timeout handle is not stored. If the user navigates away within 1.2 s, the callback still runs and `router.push` fires on a component the user has already left. React will warn about a state update on an unmounted component; Next.js will still perform the navigation.

**Why it matters.** Minor: the navigation is idempotent, and the next page renders correctly. The real cost is a React warning in the console and a tiny memory leak (the closure captures `router`).

**One-line fix.** Use `useRef<number | null>(null)`, store the handle, clear it in a `useEffect` cleanup. Or use a `useTransition` to defer the navigation cleanly.

**Confidence:** **Low**.

---

### NEW-14 — `tokio::sync::broadcast(256)` in the Rust event bus *(Info, Performance, Rust)*

**File:** `shared/crates/core/src/event_bus.rs:57, 89`

**Evidence.** `Self::new(256)` is the default capacity for the broadcast channel. A slow consumer (one whose `recv()` loop is starved) will see `RecvError::Lagged(n)` after the sender has written 256 more events, and will silently miss them. The Swift event bus is the one that actually fans events out to UI; the Rust event bus is used by the Rust core internally and is comparatively low-traffic.

**Why it matters.** The Rust bus is unlikely to be the user-facing bottleneck, but a hung receiver (e.g., during a long FFI call) silently drops events with no metric. The publish site (line 63) returns the error and discards it.

**One-line fix.** Log a warning on `Lagged`, or surface a counter on the bus struct.

**Confidence:** **Info / by design.**

---

## 4. Cross-verification summary

For every High/Critical finding, the evidence quoted above was checked twice in this session (once during the layer audit, once during the cross-verification pass). The line numbers in the file are accurate as of this audit. The "Confidence" rating in each finding reflects:

* **High** — the line of code is unambiguous, the consequence is reproducible by hand-test, and the fix is mechanical.
* **Medium** — the code path is real but the user-visible impact is small or conditional on a code change in another file.
* **Low** — the code path exists but the user impact is nil today and the cost of the fix is comparable to the cost of leaving the pattern.

The two Critical findings (NEW-01, NEW-02) were both verified by `grep`-ing every edge function and every model-fallback site in `GeminiAPIClient.swift`; they are not duplicates of each other and not already in the prior audits' fix lists.

---

## 5. Suggested fix order (impact / effort)

1. **NEW-01** (Critical, ~3 lines): one-line `await rateLimiter.recordSuccess()` in two places. Add a regression test.
2. **NEW-02** (Critical, ~2 lines): one import + one parameter on `fetch`. Verify with the existing `outbound-fetch.test.ts`.
3. **NEW-03** (High, ~10 lines): move the FFI call to a `Task.detached(priority: .userInitiated)`. Re-run `swift test`.
4. **NEW-05** (High, ~30 lines): add a `fetchWithDeadline` in `web/lib/` and use it from the two billing routes + `account/delete`.
5. **NEW-06** (High, ~5 lines): wrap the `getUser` call in `try/catch` in `updateSession`.
6. **NEW-04** (High, ~20 lines): add the `RefreshCoalescer` actor and use it from the two `Task { await SubscriptionService.shared.refresh() }` sites.
7. **NEW-07, NEW-08, NEW-09, NEW-10, NEW-11** (Medium): grouped, ~150 lines total.
8. **NEW-12, NEW-13, NEW-14** (Low / Info): opportunistic, fix when the surrounding file is next touched.

---

## 6. Items NOT investigated

* **Windows code (`windows/`)** — out of scope; the prior `PERFORMANCE_BOTTLENECKS_AND_CONCURRENCY_AUDIT_REPORT.md` flagged WIN-01 / WIN-02 as unbuilt on this machine.
* **Cross-platform parity between macOS and Windows C#** — same as above; the prior pass could not build it.
* **Stress testing / load generation** — the audit is read-only by user constraint; no new benchmarks were run. The existing `scripts/benchmark-live-stt.py` and `benchmark-openrouter-stt.mjs` would be the right harness.
* **Supabase migrations** — partially surveyed. The credit-reservation lifecycle is sound (`reserve_usage_credits_v2` → `settle_reserved_usage` / `refund_usage_credits_v2`); the `apply_stripe_subscription_event` RPC enforces monotonic ordering. No new findings.

---

## 7. Conclusion

The two prior audit passes addressed a long tail of high-consequence defects; the codebase is in materially better shape than it was. This pass surfaces **two correctness bugs that are easy to miss because the surrounding code looks correct** (NEW-01's rate-limiter asymmetry, NEW-02's missing fetch deadline in `sync-subscription`), plus three high-impact performance/reliability issues (NEW-03 main-actor prompt build, NEW-04 unbounded subscription refreshes, NEW-05/NEW-06 web fetch and middleware resilience). The Medium/Low items are the kind of polish that a multi-pass audit picks up after the big rocks have been moved.

The most important next step is **NEW-01** — a three-line fix with a real, user-visible consequence on flaky networks.
