# Meeting Flow: Performance, Race Condition & Concurrency Audit — Verified & Remediated

**Audit date:** 2026-08-27
**Verification & remediation:** 2026-08-27, on top of `03addeb3`
**Platforms:** macOS (Swift), Windows (C#/WinUI 3), shared Rust core (UniFFI), Supabase edge
**Verification:** `swift build` clean, `swift test` **542 tests / 0 failures** (was 511 at the start of this pass). `#else` fallback branches type-checked separately.

---

## 1. Summary

30 findings were reported. Each was checked against the code it cites.

- **21 confirmed and fixed.**
- **1 whose premise did not survive measurement** — PF-01; the cited chunk rate is ~3× too high and the pipeline uses ~0.6% of the main actor. The prescribed rewrite was declined and the one part worth doing was done instead; see §5.
- **1 confirmed but the prescribed fix is dangerous** — WIN-01; applying it as written would replace a leak with a use-after-free. See §4.
- **3 not live** — they cite the `#else` branch of a `#if canImport(MeetingFlowCore)` façade, which never compiles in a shipping build.
- **2 incorrect** — INF-01 and INF-08.
- **4 unverified** — Windows/web items that cannot be built on this machine.

Two findings audit code I wrote in the previous two passes (AUD-02, INF-07). Both were real regressions of mine and are fixed.

### The most consequential finding

**INF-02** is rated Critical for "corrupts turn ordering". It is worse than that, and the report understates it. `ConversationTurn.toRust()` stamped `Date()` instead of the turn's own timestamp. The shared core's `is_cross_speaker_duplicate` admits a pair as microphone/speaker bleed only when they fall within `CROSS_SPEAKER_DEDUP_WINDOW_MS` (8s):

```rust
let gap_ms = (existing.timestamp_ms - turn.timestamp_ms).abs();
if gap_ms > CROSS_SPEAKER_DEDUP_WINDOW_MS { return false; }
```

Callers convert whole histories at once (`recentTurns.map { $0.toRust() }`), so every turn in a batch received the same instant, every pair computed `gap_ms ≈ 0`, and **the 8-second window admitted every pair in the meeting**. Two turns twenty minutes apart that shared vocabulary became eligible for deduplication against each other — deleting a real utterance. This is a known reported symptom on macOS, and this conversion is the mechanism.

---

## 2. Verification matrix

| ID | Reported | Verdict | Status |
|:---|:---|:---|:---|
| **INF-02** | Critical | **Confirmed — understated** | ✅ Fixed + tests |
| **INF-01** | Critical | **Incorrect** — `generateResponse`, which `retryAll` calls, contains no `enqueue` and never delegates to the streaming path. The amplification loop cannot occur. | No change |
| **WIN-01** | Critical | **Confirmed — prescribed fix is unsafe** | ⚠️ Documented, §4 |
| **PF-01** | High | **Premise measured wrong** — the rate is 3.3 chunks/s per source, not "20+/s", and per-chunk main-actor cost is ~0.96ms against a 300ms budget (~0.6% utilisation with both sources). | ✅ Detection moved off main; actor rewrite declined, §5 |
| **AUD-01** | High | **Confirmed — proven empirically** | ✅ Fixed |
| **AUD-02** | High | Confirmed (my regression) | ✅ Fixed |
| **AUD-03** | High | Confirmed | ✅ Fixed |
| **AI-01** | High | Confirmed | ✅ Fixed |
| **AI-02** | High | Confirmed | ✅ Fixed + tests |
| **INF-03** | High | Confirmed — subsystem entirely dead | ✅ Fixed |
| **INF-04** | High | Confirmed | ✅ Fixed |
| **INF-05** | High | Confirmed | ✅ Fixed |
| **AUD-04** | Medium | Confirmed | ✅ Fixed |
| **AUD-05** | Medium | Confirmed (my code) | ✅ Fixed |
| **AUD-06** | Medium | Confirmed | ✅ Fixed + differential tests |
| **AUD-07** | Medium | Confirmed | ✅ Fixed |
| **AI-06** | Medium | Confirmed | ✅ Fixed + tests |
| **AI-07** | Medium | Confirmed | ✅ Fixed |
| **INF-06** | Medium | Confirmed | ✅ Fixed |
| **INF-07** | Medium | Confirmed (my regression) | ✅ Fixed |
| **WIN-02** | High | Confirmed | ✅ Fixed (unbuilt, §4) |
| **AI-05** | Medium | **Not live** — `#else` fallback only; "80+ regexes" is 13 | ✅ Fixed for parity |
| **INF-08** | Medium | **Incorrect** — same claim as the previously-audited RC-01. Combine subjects synchronize `send`; the proposed lock would deadlock, since filters run on the publishing thread. | No change |
| **AI-03** | Medium | Confirmed | ✅ Fixed + tests |
| **AI-04**, **AI-08** | Medium | Not verified in depth | ⚠️ Open, §5 |
| **WIN-03**, **WIN-04**, **WIN-05** | Med/High | Plausible, unbuilt | ⚠️ Open, §4 |

---

## 3. Fixes in detail

### INF-02 — turn timestamps erased at the FFI boundary
`toRust()` now sends `timestamp`; `toSwift()` reconstructs it from `timestampMs` instead of defaulting to `Date()`. Covered by `TurnConversionTests`, including the property that actually matters — a batch conversion preserves the *relative* gaps the dedup window reads.

Noted in the conversion: `transcriptSource` **cannot** survive the round trip, because the shared record has no such field. Anything gating on provenance (`ResponseManager` skips `.microphoneOnly`) must read it from the Swift-side turn, never from a converted one.

### AUD-01 — `frameLength = frameCapacity` injected uninitialized memory
The existing comment claimed "AVAudioConverter does not update frameLength". Measured directly against this exact call shape:

```
48000 -> 16000, 4096 in : capacity 1365, produced 1360
44100 -> 16000, 4096 in : capacity 1486, produced 1480
96000 -> 16000, 4096 in : capacity  682, produced  680
```

The converter *does* set it, and always short of capacity when resampling. Forcing capacity appended 2–6 frames of uninitialized heap to **every** buffer, continuously, straight into Whisper and Deepgram. Now takes the converter's count, accepts `.inputRanDry` (the expected status), and drops zero-length results rather than padding them.

### AI-01 — `ensureReady()` defined but never called
SQLite setup runs detached from `init`. Until it lands, `database` is nil, which the read path treats as a miss and the write path as "silently skip". Every public entry point now awaits `ensureReady()`, so startup-window responses are neither falsely missed nor dropped.

### AI-02 — prompt cache thrashed across models
One shared slot, and a turn is answered on the primary model while alternatives, filler intents and prefetch run on Flash/Flash-Lite. Whichever finished last won, so the next user turn missed its own cache and resent the full system instruction — 1,000–3,000 tokens at full rate, per turn, on the latency-critical path. Each model now gets its own cache instance, keeping the shared core's state machine as the source of truth for what a valid entry is.

### INF-03 / INF-05 — dead memory subsystem, and data loss on quit
`MemoryPressureHandler.shared.start()` was never called anywhere — the kernel source was never created, so the `.normal`-reset work done in the previous audit pass was to code that never ran. Now started in `applicationDidFinishLaunching`. Its escalation bug is fixed too: `.critical` may now pre-empt an in-progress `.warning`, which is exactly when the kernel escalates and previously the critical pass was dropped.

`applicationWillTerminate` now publishes `.appWillTerminate` and flushes both stores. This matters more because of a change I made in the previous pass: profile writes became asynchronous, which widened this window.

### INF-04 — WebSocket slots leaked until restart
Pings were sent every 15s; the receive loop discarded all inbound bytes, so pongs were never observed and nothing tracked liveness. A phone dropping Wi-Fi leaves no FIN, so the socket stayed `.ready` forever; eight ghosts filled `maxWebSocketConnections` and every later pairing got 503 until relaunch. Any inbound bytes now count as liveness, and the heartbeat reclaims connections silent for 45s (three missed beats).

### AUD-02 / INF-07 — my own regressions
- **AUD-02:** `rebindToDefaultInputDevice()` had no `isObserving` guard, so a HAL notification already in flight re-registered listeners after `stop()`. Because `stop()` guards on the same flag, every later stop was a no-op and the listeners lived for the process. Guard added there and in `refresh()`.
- **INF-07:** `storeData` used delete-then-add. Harmless while stores ran on the main actor; once I moved them to `writeQueue` while reads stayed off it, the window became reachable and `retrieve` could return `errSecItemNotFound` for a credential merely being refreshed. Now `SecItemUpdate`, falling back to add — the item is never absent.

### AI-03 — token metrics belonged to whichever request finished last

`latestTokenUsage` and `latestTTFTMs` were two `private var`s on the `GeminiAPIClient` singleton, written by whichever request happened to be parsing, and collected afterwards by `consumeLatestTokenUsage()`. One slot, shared by every request in flight — and this app routinely has several: a streamed answer alongside background prefetch, alternatives, and vision. Whichever finished last won, so a user's answer could be billed and profiled with a prefetch's numbers.

The vision path made it concrete: it *wrote* the slot on every call, while its only caller (`CodeAnalysisService`) discards usage entirely. Every screenshot analysis therefore clobbered the slot for whoever actually was waiting on it.

Fixed structurally rather than by locking, so the mix-up is unrepresentable:

- `GeminiStreamEvent.completed(cleanly:usage:ttftMs:)` carries the metrics for its own stream.
- `processSSEStream` returns a `GeminiStreamOutcome` instead of writing actor state.
- `ResponseStreamConsumptionState` and `StreamTextState` carry them through to `consumeStreamUsageMetrics`.
- Non-streaming callers that need usage use a new `generateResponseDetailed` returning `GeminiGenerationResult`; the plain `generateResponse` delegates and returns just text, so the 11 callers that ignore metrics are untouched.
- **Both stored properties and both `consume*` accessors are deleted.** There is no shared slot left to race.

Covered by `StreamMetricsCorrelationTests`, including two concurrent streams finishing out of order — the exact interleaving that used to overwrite the answer's usage.

### Remaining fixes
- **AUD-03** — `unload()` now cancels `loadTask` and pending inference. Previously an in-flight load resumed and reassigned `whisper`, resurrecting the ~150MB model after it was explicitly released.
- **AUD-04** — the SCK output handler is deactivated at the top of `stopCapture`, before the async teardown, so queued frames stop reaching `EventBus` after the capture ended.
- **AUD-05** — the 63-tap FIR kernel is memoized instead of rebuilt (63 sines, cosines and divisions) on every buffer, ~100×/second.
- **AUD-06** — `RecentSampleBuffer` append/drain are now at most two contiguous range copies instead of 4,800 per-sample modulo iterations under the lock. Rewritten index math, so it is covered by a differential test against a naive reference across every capacity/chunk combination, plus the production 480,000-sample shape.
- **AUD-07** — `isCapturing` and `isAnalyzing` never overlap (the first is cleared to show the thumbnail immediately), so both were false in between and a second hotkey press started a second billable vision call. A flow-scoped gate now spans the whole Task.
- **AI-06** — `hitCount` was written as 0 and never incremented, zeroing its term in `evictionScore`; a question asked every interview was evicted as readily as one asked once. Reads now record hits, kept distinct from the insert path so inserting is not counted as reading.
- **AI-07** — vision requests used `URLSession.shared`, bypassing the configured session's pooling and TLS 1.3 floor.
- **INF-06** — `loadFullSession` decodes on `persistenceQueue`; the call site guards against a slow earlier load overwriting a later selection.
- **AI-05** — the `#else` sanitizer memoizes its 13 regexes rather than recompiling per call. Not live (the Rust core sanitizes), fixed for parity.

---

## 4. Windows & web

`dotnet` is not available on this machine, so **nothing in this section is compiled or tested**.

### WIN-01 — real leak, but the prescribed fix would corrupt memory

`CallWithPointer` clones the Rust `Arc` and never releases it, so every FFI method call permanently increments the refcount and the object can never drop. That much is confirmed.

The report's remediation — *"Pass `this.pointer` directly to `action(...)`"* — **must not be applied**. `Lower` is implemented as:

```csharp
public override IntPtr Lower(ContextManager value) {
    return value.CallWithPointer(thisPtr => thisPtr);
}
```

`Lower` transfers ownership to Rust, which will free that pointer. The clone is precisely what makes it correct. Removing it hands Rust a borrowed pointer it then frees — a use-after-free, and a far worse failure than the leak.

The two uses genuinely conflict: method calls borrow, `Lower` transfers. One `CallWithPointer` cannot serve both. A correct fix separates them, which is a change to the `uniffi-bindgen-cs` template rather than to this file — and this is generated code, regenerated by `windows/scripts/sync-rust-core.ps1`, so an edit here is lost on the next sync. `Lower` currently has no call sites (no Rust function takes one of these objects as an argument), so the leak is live and the hazard is dormant — but that inverts the moment anyone adds such a function.

**Recommendation:** fix upstream in the generator, or add a carefully tested transformation to `Copy-GeneratedBinding` so it survives regeneration. Validate on Windows with a refcount assertion before shipping.

### WIN-02 — fixed, unbuilt
`SubscriptionService.Shared.InitializeDispatcher()` is now called in `OnLaunchedCore`, next to the other dispatcher-bound singletons. Without it `_dispatcherQueue` stayed null and `PropertyChanged` fired on the worker thread that `RefreshAsync` runs on. One line, alongside existing identical calls, but it needs a Windows build to confirm.

### WIN-03, WIN-04, WIN-05 — not verified
`Task.Delay` chunk drift, `SetField` from TCP listener threads, and `sync-subscription` bypassing `apply_stripe_subscription_event`. All plausible on reading. WIN-05 in particular is a monotonicity hazard worth taking seriously — a manual sync racing a newer Stripe webhook can overwrite newer state — but changing a deployed edge function is a deployment decision, not a code cleanup, and belongs with someone who can stage and verify it.

---

## 5. Open items

### PF-01 — STT pipeline on the main actor *(premise measured wrong; the real part fixed)*

The audit's claim is "VAD, noise-floor adaptation, turn assembly and Whisper triggering on the main actor at 20+ chunks/second". The rate is wrong, and it is the rate that carried the argument.

`AppConfig.audioChunkDuration` is 0.3s and `AudioCaptureService` chunks at `sampleRate × chunkDuration` = 4,800 samples, so each source emits **3.3 chunks/second** — 6.7/s with mic and system audio both live, not 20+.

Measured per-chunk cost (2,000 iterations each, 4,800-sample chunks):

| Stage | Cost | Notes |
|:---|---:|:---|
| VAD `process` | 0.85ms | the dominant term |
| RMS | 0.34ms | already off-main before this pass |
| `trimSpeechFrames` | 0.11ms | worst case, at the full 30s window |
| **Total on main** | **~0.96ms** | against a **300ms** budget per chunk |

That is ~0.3% main-actor utilisation per source, ~0.6% with both. **The per-chunk pipeline is not saturating the main actor**, so the recommended `STTAudioCoordinator` rewrite — a large change to a ~2,400-line class whose turn assembly and cross-lane suppression are interdependent, whose failure mode is dropped or misattributed turns — would be substantial risk for a sub-1% gain. Declined on the measurement, not on effort.

**What was fixed.** Detection moved off the main actor anyway, because it is 0.85ms of the 0.96ms and the move is nearly free:

- `VADProcessor` already guards its own state (a `Mutex` in the shared Rust core, an `NSLock` in the fallback), so the only thing it needs from a caller is capture-order delivery — which the per-source `EventBus` queues already are, serially, one per source.
- The detectors now live in `STTService.vads` (`nonisolated let`), reachable without the main actor, and `process()` runs in the subscription closure alongside the RMS that was already computed there. `handleAudioChunk` receives a `VADDecision` instead of computing one.
- Both `STTPipelineState`s are constructed with those same instances, so `pipeline.reset()` still resets the detector the capture queue drives. `STTPipelineState.vad` became `let` so that invariant cannot be broken by a later reassignment.

Beyond removing the work from main, the decision now reflects **capture** time rather than post-queueing time.

The pipeline-lag telemetry stays. If it still fires, the measurement above says the cause is elsewhere on the main queue — SwiftUI rendering of the overlay is the obvious candidate — and moving more STT work would not have helped.

### AI-04, AI-08 — not verified in depth
Prefetch staleness/key collision and speculative-generation races. Both plausible; neither examined closely enough to act on.

---

### PF-12 subscribers — fixed

`.memoryPressureChanged` had zero subscribers. Two of the three actions it should have driven were already written and simply never called: `PrefetchManager.pause()`/`resume()` had no callers anywhere despite the type's own doc-comment claiming *"Respects memory pressure"*, and `CodeAnalysisService.clearAnalysisCache()` was only reached from meeting teardown.

`MemoryPressureResponder` is now that subscriber — one object, started next to `MemoryPressureHandler.shared.start()`, with the policy written down as data:

| Level | Action | Why |
|:---|:---|:---|
| `.warning` | pause prefetching (cancels in flight), drop screen-reading cache | costs nothing to rebuild; the reading cache is the largest of the three |
| `.critical` | the above **plus** drop suggestion caches | each entry re-costs an API call, so only justified when the process may be killed |
| `.normal` | resume prefetching | lifts restraint; drops nothing, since the pressure has passed |

Kept separate from `MemoryPressureHandler` deliberately: the handler decides *that* pressure happened and must stay cheap on the kernel's queue; this decides what the app gives up, which is a product question that changes more often. It de-duplicates repeats (the kernel re-sends `.warning` while the condition holds) while still letting a warning→critical escalation through, and `stop()` lifts restraint so teardown cannot strand prefetching paused forever.

`actions(for:)` is `nonisolated` and pure, so the policy is asserted directly in tests with no kernel source, no `EventBus` traffic and no singletons.

---

## 6. Verification

```
swift build   # clean, no new warnings
swift test    # 542 tests, 52 skipped, 0 failures
```

`#else` fallback branches type-checked by temporarily inverting `canImport` — 0 errors — then restored and the real build re-verified.

Tests added this pass: `MemoryPressureResponderTests` (9), `VADOffMainActorTests` (5), `TurnConversionTests` (3), `RecentSampleBufferTests` (+10, originals preserved), `ResponseCacheHitCountTests` (2), `SystemPromptCacheTests` (+2), `StreamMetricsCorrelationTests` (3).

AUD-01 was resolved by direct measurement against `AVAudioConverter` rather than by reading, because both possible answers were plausible and getting it wrong either corrupts audio or drops it entirely.
