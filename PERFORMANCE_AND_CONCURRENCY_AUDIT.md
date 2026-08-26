# MeetingFlow: Performance & Concurrency Audit — Post-Fix Verification

**Audit date:** 2026-08-27
**Baseline commit:** `fa5c1c33` (23 files)
**Follow-up fixes:** working tree, on top of `fa5c1c33`
**Platform:** macOS 14+
**Target:** `Sources/MeetingFlow/` (Swift 5.9 / Swift Concurrency / Combine / Rust FFI via UniFFI / CoreAudio / ScreenCaptureKit)
**Verification:** `swift build` clean, `swift test` **508 tests / 0 failures** (493 before this work began).

---

## 1. Summary

`fa5c1c33` resolved 18 of the 24 originally reported issues. Re-auditing it surfaced six further items; **five are now fixed** in this follow-up, and the sixth (PF-01) remains open by design.

One correction to the previous draft of this document, which claimed *"0 Regressions Introduced"*: that was wrong, and its own findings list contradicted it. `fa5c1c33` **did** introduce a regression — a duplicated `remove`/`replace` pair in `DeadLetterQueue`'s `#else` branch. It was invisible because that branch never compiles in a normal build, and it would have been a redeclaration error for anyone building without `MeetingFlowCore`. It is fixed below, and the class of bug is now guarded against (§4).

### Current state
- **23 issues resolved and verified.**
- **1 open by design** — PF-01, an architectural change scoped as its own piece of work.
- **1 partially resolved** — PF-12; the level-reset half is fixed, the subscriber half is not.

---

## 2. Verification matrix

| ID | Area | File | Status | Notes |
|:---|:---|:---|:---:|:---|
| RC-01 | Combine | `EventBus.swift` | ✅ **Sound — no change** | Not a defect. `PassthroughSubject.send` is internally synchronized; the originally recommended lock would deadlock, since filters run on the publishing thread. |
| RC-02 | AI streaming | `ResponseStreamConsumer.swift` | ✅ **Fixed** | `StreamProgress` reference type; `lastTokenTime` advances. Also removed an `inout`-across-`await` exclusivity violation. |
| RC-03 | Concurrency | `ResponseManager.swift` | ✅ **Fixed** | `activeGenerationId` guards cancellation, failure **and** delivery — the latter two were not in the original report. |
| RC-04 | Actor reentrancy | `DeadLetterQueue.swift` | ✅ **Fixed (fallback only)** | Not live: the shipping build uses the Rust core, which already removed by id. Fixed in `#else` for parity. |
| RC-05 | Thread safety | `VADProcessor.swift` | ✅ **Fixed (fallback only)** | Not live: Rust `VadProcessor` holds a `Mutex`. `NSLock` added to `#else` so `@unchecked Sendable` is honest in both builds. |
| RC-06 | Networking | `LocalWebServer.swift` | ✅ **Fixed** | Prunes on any `.failed`, not one specific `NWError`. The 8-connection cap and 5s handshake timeout are **pre-existing**, not part of this fix. |
| RC-07 | Storage | `SessionStore.swift` | ✅ **Fixed** | Deletes routed through `persistenceQueue`, ordered against queued writes. |
| RC-08 | ScreenCaptureKit | `SystemAudioCaptureService.swift` | ✅ **Fixed** | `startCapture` awaits the retained `teardownTask`; no more `-3801` on quick toggles. |
| RC-09 | Re-entrancy | `ScreenCaptureService.swift` | ✅ **Fixed** | `guard !isCapturing` added to `captureScreen`/`captureRegion`. The view-model gate is **pre-existing**; the service had none, which is where the double-charge came from. |
| PF-01 | Real-time STT | `STTService.swift` | ⚠️ **Open by design** | See §5. |
| PF-02 | CoreAudio | `AudioCaptureService.swift` | ✅ **Fixed** | Tap **copies** samples (the engine reuses the buffer, so a pointer cannot be forwarded); `AVAudioConverter` moved to `processingQueue`. |
| PF-03 | Audio DSP | `SystemAudioCaptureService.swift` | ✅ **Fixed** | 63-tap Hann-windowed sinc low-pass before decimation; vDSP downmix. |
| PF-04 | Security / UI | `KeychainService.swift`, `SupabaseService.swift` | ✅ **Fixed** | `storeAsync` on a serial queue. Deletes are **deliberately still synchronous** (`deleteSyncing`) — see §3.3. Session restoration was **not** changed. |
| PF-05 | Vision / UI | `ScreenCaptureService.swift` | ✅ **Fixed** | `encodeJPEGBase64` is `nonisolated`, awaited off-actor. |
| PF-06 | AI cost | `ResponseManager.swift` | ✅ **Fixed** | `maxQualityRetriesPerTurn = 1` at the single funnel all 8 rules pass through. |
| PF-07 | AI caching | `SystemPromptCache.swift`, `GeminiAPIClient.swift` | ✅ **Fixed** | Model folded into the key; keyed on `requestCompatibleModel`, the model actually sent. |
| PF-08 | CoreML | `WhisperEngine.swift` | ✅ **Fixed** | `concurrentWorkerCount = 1`. |
| PF-09 | Whisper queueing | `WhisperEngine.swift` | ✅ **No change needed** | Already mitigated: newer partials cancel older ones. The `inferenceTail` chain is deliberate — two runs racing one ANE finish later than the same two in sequence. |
| PF-10 | Disk I/O | `SessionStore.swift`, `ProfileManager.swift` | ✅ **Fixed** | The `SessionStore` half of the original claim was wrong (`loadIndex` was already off-main). The `ProfileManager` half was right — now fixed, see §3.3. |
| PF-11 | Streaming CPU | `ResponseStreamConsumer.swift` | ✅ **Fixed** | 16 ms throttle checked before the full-text preview policy, so per-token cost no longer grows with answer length. |
| PF-12 | Memory pressure | `MemoryPressureHandler.swift` | ⚠️ **Partial** | `.normal` edge subscribed and level reset — fixed. **Still zero subscribers** to `.memoryPressureChanged`, so no cache actually trims on it. See §5. |
| PF-13 | Battery | `MicrophoneMuteMonitor.swift` | ✅ **Fixed** | `AudioObjectAddPropertyListenerBlock` replaces the 1 Hz poll. |
| PF-14 | Battery | `NetworkMonitorService.swift` | ✅ **Fixed** | Probing gated by `setMeetingActive(_:)`. |
| PF-15 | Network / cost | `GeminiAPIClient.swift` | ✅ **Fixed** | `continuation.onTermination` cancels the SSE pump on both streams. |

### Follow-up fixes (this pass)

| ID | Area | File | Status |
|:---|:---|:---|:---:|
| FU-1 | Cache correctness | `ResponseCache.swift` | ✅ **Fixed** |
| FU-2 | Audio / privacy | `AudioCaptureService.swift` | ✅ **Fixed** |
| FU-3 | Streaming CPU | `ResponseStreamingPreviewPolicy.swift` | ✅ **Fixed** |
| FU-4 | Main-thread I/O | `ProfileManager.swift` | ✅ **Fixed** |
| FU-5 | Regression from `fa5c1c33` | `DeadLetterQueue.swift` | ✅ **Fixed** |

---

## 3. Follow-up fixes in detail

### 3.1. FU-1 — stale cached answers survived a profile change *(correctness)*

`invalidateStaleProfileEntries` evicted from L1 only, leaving stale rows in SQLite. Two things follow, and the second is worse than the "reloaded on relaunch" framing:

- `fetchFromDatabase` is consulted on an L1 miss, so a stale answer could be served **in the same session**, moments after the profile changed. This was never only a relaunch problem.
- The candidate set was `memoryCache.keys`, so entries persisted but never warmed into L1 were not even examined.

Now scans the union of both tiers and deletes from both. `deleteFromDatabase` already existed and was simply never called from this path.

### 3.2. FU-2 — the microphone could switch itself back on *(privacy)*

`handleEngineReconfiguration` debounces a route change for 2 seconds, then calls `stopCapture()` and `startCapture()`. It checked `isCapturing` on entry but never again after the sleep — so if the user stopped capture during those 2 seconds, the task woke and **restarted the microphone**.

`stopCapture` now cancels the pending task, and the recovery path re-checks `isCapturing` after the debounce. The recovery clears its own handle before calling `stopCapture`, so that cancellation is not a self-cancellation.

Reported as a hygiene item; it is a privacy bug.

### 3.3. FU-3 / FU-4 — repeated compilation and main-thread writes

- **FU-3:** `normalizedStreamingPreviewText` built an `NSRegularExpression` on every call — roughly 60×/second during streaming, plus twice a second from the timeout monitor — and `normalizedPreviewLine` compiled a second pattern **per line, per call**. Both are now `static let`, compiled once. Behaviour is pinned by `PreviewNormalizationTests`, including the anchored ordered-list prefix that an unanchored rewrite would corrupt.
- **FU-4:** `UserProfile` carries `resumeText` and `jobDescription` — full documents. `persistProfiles` encoded *every* profile and wrote two files synchronously on the main actor, and editing a resume drives that through a 400 ms debounce. Writes now snapshot on the main actor and run on a serial queue.

  `flushPendingSave()` now drains that queue before returning, because callers use it as a barrier before re-reading or discarding profile files — and because an async write is lost if the process exits first, which is not an acceptable trade for an edited resume. This is the same durability reasoning that keeps **Keychain deletes synchronous** (`deleteSyncing`) while stores are async: a delete that does not survive a quick quit would leave a signed-out session restorable.

  `migrateLegacyProfilesIfNeeded` stays synchronous on purpose — it is a one-time barrier that must land before `loadProfiles` reads it two lines later, and `reload` already drains before calling it.

### 3.4. FU-5 — regression introduced by `fa5c1c33`

Duplicate `remove`/`replace` definitions in `DeadLetterQueue`'s `#else` branch. Deduplicated; `replace` was additionally made **update-only** rather than appending, matching the Rust core's `record_retry_failure`. The append form could resurrect an entry that `clearAll` removed while a retry was suspended on its network call.

---

## 4. Guarding the `#if canImport` blind spot

Three services — `DeadLetterQueue`, `VADProcessor`, `SystemPromptCache` — keep their pre-port Swift implementation in an `#else` branch behind `#if canImport(MeetingFlowCore)`. The shipping build always takes the Rust path, so **those branches are never compiled**, which is how FU-5 shipped.

Both consequences are worth stating plainly:

1. **Edits there are unverified by a normal build.** After this pass, all three `#else` branches were type-checked by temporarily inverting the guard (`canImport(MeetingFlowCoreDISABLED)`) and building: **0 errors**. The guards were then restored and the real build re-verified.
2. **Line numbers in these files frequently point at dead code.** The original audit rated RC-04 and RC-05 HIGH on the strength of line numbers inside the `#else` branch, while the live Rust implementations were already correct. Any future finding in a façade file must state which branch it is in before it gets a severity.

---

## 5. Open items

### PF-01 — STT pipeline runs on the main actor *(confirmed, architectural)*

`STTService` hops every audio chunk to `DispatchQueue.main`; `handleAudioChunk` then runs VAD, noise-floor adaptation, turn assembly and Whisper triggering on the main actor at 20+ chunks/second. The code ships its own symptom: *"Audio pipeline is 2.00s behind real time. The main thread is not keeping up with capture."*

Two mitigations already exist — `EventBus` delivers chunks on dedicated per-source queues, and RMS is precomputed off-actor before the hop.

Not fixed here because it is not a patch. `STTService` is a ~2,400-line `@MainActor` class whose pipeline state, turn assembly, `@Published` properties and cross-lane suppression are all main-actor-confined and interdependent. Done carelessly it trades main-thread latency for dropped or misattributed turns, which is a worse bug.

**Recommended shape:**
1. Extract `STTPipelineState` + VAD + chunk accumulation into an `STTAudioCoordinator` actor, one serial lane per source.
2. Keep the existing per-source `EventBus` queues; deliver into the actor rather than to `.main`.
3. Publish aggregated UI state (`partialTranscript`, `audioLevel`) to `@MainActor` on a 15–30 Hz throttle rather than per chunk.
4. Land it behind the existing pipeline-lag telemetry so before/after is measurable.

### PF-12 — memory pressure has no subscribers *(partial)*

The level-reset half is fixed: `.normal` is now in the `eventMask`, `handleNormal()` publishes the transition, and `_currentLevel` returns to `.normal`.

The other half stands. `.memoryPressureChanged` still has **zero subscribers**, so under an OS memory warning no cache trims in response to it. `ResponseCache` is trimmed directly by the handler; the view-model caches named in the original report (`captureThumbnail`, `readingCache`, `sessionCaptures`) are not. Wiring those is a small, separate change with a real decision attached — what each cache should drop at `.warning` versus `.critical`.

---

## 6. Verification

```
swift build   # clean, no new warnings
swift test    # 508 tests, 52 skipped, 0 failures
```

`#else` branches type-checked separately by inverting `canImport` — 0 errors — then restored.

Tests added across both passes: `SystemAudioResamplingTests` (6), `StreamTimeoutRegressionTests` (2), `PreviewNormalizationTests` (6), `testCachedNameIsNotReusedAcrossModels` (1).
Tests amended: `testSystemAudioSampleConverterDownsamples48kTo16k`, `testStoreAndInvalidateRoundTripsOnlyForMatchingPrompt`.

Both regression suites were confirmed to **fail against the pre-fix behaviour**, not merely to pass against the new — the anti-alias test caught an 11 kHz tone at full amplitude, and the stream-timeout test caught a six-sentence answer losing its last two sentences.
