# MeetingFlow: Performance & Concurrency Audit — Verified and Remediated

**Audit date:** 2026-08-27
**Verification & remediation:** 2026-08-27
**Scope:** `Sources/MeetingFlow/` (Swift 5.9 / Swift Concurrency / Combine / Rust FFI via UniFFI / CoreAudio / ScreenCaptureKit)
**Status:** every claim below was re-checked against the source. Confirmed issues are fixed; disproved and overstated claims are recorded as such.
**Verification:** `swift build` clean, `swift test` 502 tests / 0 failures (was 493 before this work).

---

## What changed after verification

The original audit reported 24 issues. Reading each claim against the code it cites:

- **13 were real** and are now fixed.
- **4 were real but materially overstated** — the mechanism was right, the severity or the blast radius was not. Fixed anyway, at their true severity.
- **3 pointed at dead code.** `DeadLetterQueue`, `VADProcessor` and `SystemPromptCache` each have two implementations behind `#if canImport(MeetingFlowCore)`. The shipping build uses the Rust core, which is already correct; the audit cited line numbers inside the `#else` fallback. Fixed there for parity, but these were not live bugs.
- **2 were wrong.** `SessionStore`'s index load is already off the main thread, and `EventBus`'s `PassthroughSubject` is not the data race the report describes.
- **1 is real and deliberately not fixed** — see [Not fixed](#not-fixed).

The single most valuable finding, RC-02, was under-described rather than over-: it is not only a premature timeout, it silently truncates answers, and the same code carried an unrelated exclusivity violation.

---

## Findings

| ID | Severity (audited → actual) | File | Status |
|:---|:---|:---|:---|
| RC-02 | CRITICAL → **CRITICAL** | `ResponseStreamConsumer.swift` | **Fixed** |
| PF-03 | HIGH → **HIGH** | `SystemAudioCaptureService.swift` | **Fixed** |
| RC-03 | HIGH → **HIGH** | `ResponseManager.swift` | **Fixed** |
| PF-07 | HIGH → **HIGH** | `SystemPromptCache.swift`, `GeminiAPIClient.swift` | **Fixed** |
| PF-06 | HIGH → **HIGH** | `ResponseManager.swift` | **Fixed** |
| PF-15 | LOW → **MEDIUM** | `GeminiAPIClient.swift` | **Fixed** |
| PF-11 | MEDIUM → **MEDIUM** | `ResponseStreamConsumer.swift` | **Fixed** |
| RC-09 | MEDIUM → **MEDIUM** | `ScreenCaptureService.swift` | **Fixed** |
| PF-05 | HIGH → **MEDIUM** | `ScreenCaptureService.swift` | **Fixed** |
| PF-12 | MEDIUM → **MEDIUM** | `MemoryPressureHandler.swift` | **Partly fixed** |
| RC-07 | HIGH → **MEDIUM** | `SessionStore.swift` | **Fixed** |
| RC-08 | MEDIUM → **MEDIUM** | `SystemAudioCaptureService.swift` | **Fixed** |
| PF-13 | LOW → **LOW** | `MicrophoneMuteMonitor.swift` | **Fixed** |
| PF-14 | LOW → **LOW** | `NetworkMonitorService.swift` | **Fixed** |
| PF-02 | HIGH → **MEDIUM** (overstated) | `AudioCaptureService.swift` | **Fixed** |
| PF-04 | HIGH → **LOW** (overstated) | `SupabaseService.swift`, `KeychainService.swift` | **Fixed** |
| PF-08 | MEDIUM → **LOW** (overstated) | `WhisperEngine.swift` | **Fixed** |
| RC-06 | HIGH → **LOW** (wrong mechanism, real bug) | `LocalWebServer.swift` | **Fixed** |
| RC-04 | HIGH → **none live** (fallback only) | `DeadLetterQueue.swift` | Fixed in fallback |
| RC-05 | HIGH → **none live** (fallback only) | `VADProcessor.swift` | Fixed in fallback |
| PF-09 | MEDIUM → **partly mitigated already** | `WhisperEngine.swift` | No change |
| PF-10 | MEDIUM → **mostly incorrect** | `SessionStore.swift`, `ProfileManager.swift` | Partly fixed |
| RC-01 | CRITICAL → **not a defect** | `EventBus.swift` | **No change — see below** |
| PF-01 | CRITICAL → **real, architectural** | `STTService.swift` | **Not fixed — see below** |

---

## Confirmed and fixed

### RC-02 — a frozen timestamp truncated long answers *(critical)*

`StreamBuffer` is a struct. `consume()` passed it *by value* into `monitorStreamTimeouts`, which held that copy for the life of the monitor loop. `lastTokenTime` therefore never advanced, and `idleElapsed` measured the age of the whole stream rather than the gap since the last token. Any answer that took longer to stream than the model's idle timeout (2.2s for Flash, up to 4.2s for Pro) was cut off mid-sentence and logged as a stall.

The same code also passed `state` as `inout` into an escaping async closure, so the monitor held an exclusive access across every `await` while the consuming loop took its own on each token — overlapping exclusive access to the same variable.

Both now share a `StreamProgress` reference type, confined to the main actor by the enclosing `@MainActor`.

Regression test: `StreamTimeoutRegressionTests`. Reverting to the value-copy behaviour makes it fail, and the failure output shows the truncation directly — the last two sentences of a six-sentence answer are simply gone.

### PF-03 — unfiltered decimation aliased the speaker lane *(high)*

`normalizeTo16kMono` downsampled 48 kHz system audio to 16 kHz by linear interpolation with no anti-alias filter. Interpolation resamples but does not band-limit, so every component between 8 kHz and 24 kHz folded back into 0–8 kHz — the speech band, and where sibilance sits. This degraded transcription on the speaker lane specifically.

Now low-passes with a 63-tap Hann-windowed sinc FIR (`vDSP_conv`, cutoff 0.45 × target rate, unit DC gain) before decimating. The downmix helpers were also rewritten onto `vDSP_vadd`/`vDSP_vsmul`/`vDSP_vflt16`, removing per-frame slice and accumulator allocations from a path that runs ~100×/second.

Measured: an 11 kHz tone previously came through at full amplitude (1.0) aliased to 5 kHz; it is now attenuated below 0.1, while a 1 kHz tone passes above 0.85. Tests in `SystemAudioResamplingTests`.

> One existing test, `testSystemAudioSampleConverterDownsamples48kTo16k`, asserted exact output for the first and last samples of a ramp. Those assertions were pinning the unfiltered behaviour — every FIR settles at buffer edges. It now asserts on the interior, where the symmetric unit-gain kernel reproduces the ramp exactly (120 / 240 / 360).

### RC-03 — superseded generations overwrote live UI state *(high)*

Cancellation is cooperative, so a superseded generation keeps running to its next suspension point and then reports a `CancellationError` of its own. Every terminal path acted on that unconditionally, clearing `isGenerating`, `streamingText` and `streamingQuestionText` for the turn the user was actually waiting on.

The audit found the cancellation branch. Two further paths had the same defect and are also fixed: `presentGenerationFailure` (a stale *failure* posted its error over the live turn) and `deliver` (a stale *success* replaced the live answer).

All three now check `isActiveGeneration(_:)`. All three entry points that start a generation — `generateResponse`, regeneration, intent refinement — claim the id.

### PF-07 — prompt cache ignored the model *(high)*

Gemini's cached-content resources are bound to the model that created them. The cache keyed on prompt and profile only, so an `AdaptiveModelSelector` switch (which happens automatically on network degradation) or a compatibility fallback replayed the wrong name and the request failed.

The model is now part of the key, folded into the profile dimension so the Rust and Windows ports keep one key shape. Both the lookup and the store use `requestCompatibleModel(for:)` — the model the proxy is actually asked for, which is not always the one the caller named. Test: `testCachedNameIsNotReusedAcrossModels`.

### PF-06 — up to eight independent quality retries per turn *(high)*

Eight call sites reach `qualityRetry`, each deciding independently, each a blocking non-streaming round trip. They compose: one question could chain five or more before anything reached the screen — latency the user sees, and credits they are metered for.

All eight funnel through one method, which now enforces `maxQualityRetriesPerTurn = 1`, reset per generation and skipped entirely for superseded ones.

### PF-15 — abandoned streams kept downloading *(low → medium)*

Neither `AsyncThrowingStream` wired `continuation.onTermination`. A consumer that stopped iterating — the normal case when a new question supersedes the current answer — left the task reading the response to completion. The proxy kept generating and the user was billed for tokens nobody saw. Raised above the audit's "LOW" because it costs real money on the most common interaction.

### PF-11 — per-token cost grew with answer length *(medium)*

`handleToken` evaluated `shouldDisplayStreamingPreview` — which normalizes and word-splits the entire accumulated answer — *before* the 16 ms throttle, then discarded the result for all but ~60 tokens a second. Cost grew with response length, on the main actor. The guard order is reversed; the throttle is one `Date` comparison.

The audit also attributed a per-chunk `NLLanguageRecognizer` call to this path. That was wrong — it sits behind `streamHealthCheckIntervalChars` and does not run per token.

### RC-09 — screen capture double-charged *(medium)*

`captureScreen` sets `isCapturing` but never checked it. It suspends at `await captureImage`, and the cooldown, hourly-cap and credit gates are all read before `recordCapture()` runs after it — so a second invocation in that window passed every gate against the first one's pre-capture counters. Both `captureScreen` and `captureRegion` now gate on `isCapturing`.

### PF-05 — screenshot encoding on the main actor *(high → medium)*

`imageToBase64` ran a high-quality `CGContext` redraw, a JPEG pass and a base64 pass on `@MainActor`. Now `nonisolated` and awaited off-actor. Downgraded from HIGH because it is per-capture, not per-frame — but it lands exactly when the user is waiting on an answer.

### RC-07 — deletes raced queued writes *(high → medium)*

Not the race the audit described, but a real one. Writes go through `persistenceQueue`; `deleteSession` and `clearAll` removed files synchronously on the main actor. A queued `persistSession` could recreate a file *after* the delete removed it, and the session returned on next launch. `clearAll` was worse — it removed the directory a queued write would recreate underneath it. Both now go through the same queue, which also takes the I/O off the main thread.

### RC-08 — restart raced teardown *(medium)*

`SCStream.stopCapture` is asynchronous and was fired into an unstructured `Task`. Starting a new stream before it finished failed with -3801 — the shape of toggling system audio off and back on. `startCapture` now awaits the retained teardown task.

### PF-13 — a 1-second timer that never stopped *(low)*

`MicrophoneMuteMonitor` polled CoreAudio every second for as long as the app ran, keeping macOS from granting App Nap. Replaced with `AudioObjectAddPropertyListenerBlock` listeners on both the device's mute property and the default-input-device property, so input changes rebind correctly. The code comment justifying the poll ("listeners require a C callback") was out of date — the block-based API needs no C callback.

### PF-14 — idle network probing *(low)*

A 90-second HTTPS probe ran for the life of the process to feed `AdaptiveModelSelector`, which only has a decision to make during a meeting. Now gated by `setMeetingActive(_:)`, driven from `startListening`/`stopListening`. Path monitoring is push-based and still always on.

### PF-02 — conversion inside the tap callback *(high → medium)*

The tap did `AVAudioPCMBuffer` allocation and an `AVAudioConverter` pass inline. The tap now only copies the buffer (unavoidable — the engine reuses it) and conversion moved to `processingQueue`.

Downgraded: `installTap` does **not** run on CoreAudio's real-time render thread, so the audit's "hard real-time deadline ~5–10 ms / priority inversion" framing is wrong. It is an engine-internal serial queue that feeds the capture pipeline, so work queued on it is still latency charged to transcription — worth fixing, not a real-time safety violation.

### PF-04 — synchronous Keychain IPC on the main actor *(high → low)*

Real: `SecItemAdd`/`SecItemDelete` are synchronous Mach IPC to `securityd`, called from a `didSet` on `@MainActor`. Overstated: this fires on sign-in, sign-out and token refresh — a handful of times per session, not "full UI beachballs".

Stores are now async on a serial queue. **Deletes are deliberately still synchronous** (`deleteSyncing`), draining that queue first: a delete queued asynchronously is lost if the process exits before it runs, and the app would restore a supposedly signed-out session on next launch. Going through the same serial queue also stops a late-landing refresh resurrecting the token a sign-out just removed.

### PF-08 — `concurrentWorkerCount: 4` *(medium → low)*

Set to 1. The workers parallelize across the 30-second windows of one `transcribe` call, and this engine is fed short realtime chunks — one window each — so the other three had nothing to divide and only allocated decoder state. The audit's "thrashes the ANE" is overstated for single-window input, but 1 is still the correct value.

### RC-06 — dead connections were never pruned *(high → low)*

The audit's mechanism is wrong: `NWConnection.state` is safe to read across threads, and `wsConnections` is only mutated on the main actor, so there is no data race and no crash. The real bug is in the same line: `state == .failed(NWError.posix(.ENOTCONN))` matches exactly *one* of the errors a connection can fail with, so a connection failing any other way stayed in the set being written to forever. Now matches the `.failed` case rather than one error inside it.

---

## Fixed but not live

`DeadLetterQueue`, `VADProcessor` and `SystemPromptCache` each have two implementations behind `#if canImport(MeetingFlowCore)`. The shipping build takes the Rust core path.

- **RC-04** — the Rust `DeadLetterQueue` removes by id (`record_retry_success` / `record_retry_failure`); it never had the `queue = remaining` overwrite. The Swift fallback did, and now removes by id too.
- **RC-05** — the Rust `VadProcessor` holds its state in a `Mutex`. The Swift fallback had none; it now takes an `NSLock`, which makes its `@unchecked Sendable` honest.

Both were reported HIGH on the strength of line numbers inside the fallback. Worth keeping correct for parity — the fallback is what a build without the core compiles — but neither was reachable in a shipping build.

---

## Not defects

### RC-01 — `EventBus` `PassthroughSubject.send()`

Reported CRITICAL: "concurrent `send()` mutates internal subscriber arrays without locks", with a recommended `NSLock` around `publish`.

Combine's subjects synchronize `send()` internally; concurrent sends are safe, and the ordering between them is simply unspecified. There is no memory-safety defect here and no evidence of one in the codebase.

The recommended fix would also be actively harmful. `send()` delivers synchronously to each subscriber before returning, and `EventBus.subscribe` runs its filter on the publishing thread by design (documented at length in the file, for good reasons about main-queue traffic). Holding a non-recursive `NSLock` across that delivery introduces a deadlock the current code cannot have: any filter or handler that publishes re-enters the lock on the same thread.

**No change made.** Adding the lock would trade a hypothetical race for a real deadlock.

### PF-10 — main-thread disk I/O in `SessionStore`

Reported as "synchronous JSON decoding & file loading on UI thread" at `SessionStore.swift:139-151`. `loadIndex` already dispatches to `persistenceQueue` and guards the main-actor hand-back on scope. The claim does not hold.

Two smaller things in the same area are real and are addressed above under RC-07. `loadFullSession` does decode synchronously on the main actor, but only when the user opens a specific session — left as is. `ProfileManager.persistProfiles` also writes synchronously; profiles are small and it runs rarely, so it was left alone rather than churned.

### PF-09 — unbounded Whisper task queue

Partly mitigated already: `transcribe` cancels the previous partial for a lane before chaining, since a newer request's audio window is a strict superset. The `inferenceTail` chain is deliberate serialization, not an oversight — two Whisper runs racing one neural engine finish later than the same two in sequence. Left as is.

---

## Not fixed

### PF-01 — STT pipeline runs on the main actor *(confirmed, architectural)*

This one is real and correctly described. `STTService` subscribes to both audio streams and hops every chunk to `DispatchQueue.main`; `handleAudioChunk` then runs VAD, noise-floor adaptation, turn assembly and Whisper triggering on the main actor at 20+ chunks/second. The code even ships its own symptom: *"Audio pipeline is 2.00s behind real time. The main thread is not keeping up with capture."*

Two mitigations are already in place — `EventBus` delivers chunks on dedicated per-source queues, and RMS is precomputed off-actor before the hop — so the audit's framing of this as unmitigated is not quite right.

It is **not fixed here** because the fix is not a patch. `STTService` is a ~2,400-line `@MainActor` class whose pipeline state, turn assembly, `@Published` UI properties and cross-lane suppression logic are all main-actor-confined and interdependent. Moving the pipeline to a background actor means re-establishing ordering guarantees across two audio sources, the Flux lanes and the deferred-turn machinery — the parts of this codebase with the most hard-won correctness, judging by the density of the comments explaining past failures. Done carelessly it would trade main-thread latency for dropped or misattributed turns, which is a worse bug.

**Recommended shape**, if taken on as its own piece of work:

1. Extract `STTPipelineState` + VAD + chunk accumulation into an `STTAudioCoordinator` actor, one serial lane per source.
2. Keep the existing per-source `EventBus` queues; deliver into the actor rather than to `.main`.
3. Have the coordinator publish aggregated UI state (`partialTranscript`, `audioLevel`) to `@MainActor` on a throttle at 15–30 Hz rather than per chunk.
4. Land it behind the existing pipeline-lag telemetry so the before/after is measurable.

The remaining fixes in this document are independent of it and do not conflict with it.

---

## Verification

```
swift build   # clean, no new warnings
swift test    # 502 tests, 52 skipped, 0 failures
```

Tests added: `SystemAudioResamplingTests` (6), `StreamTimeoutRegressionTests` (2), `testCachedNameIsNotReusedAcrossModels` (1).
Tests amended: `testSystemAudioSampleConverterDownsamples48kTo16k`, `testStoreAndInvalidateRoundTripsOnlyForMatchingPrompt`.

Both new regression suites were confirmed to fail against the pre-fix behaviour, not merely to pass against the new.
