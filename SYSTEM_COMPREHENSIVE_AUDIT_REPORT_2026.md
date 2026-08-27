# Meeting Flow: Comprehensive AI Security, Concurrency & Performance Audit Report

**Audit Date:** August 27, 2026
**Auditor:** Antigravity Autonomous Pair Programming System (Multi-Agent Swarm)
**Target Scope:** macOS Client (Swift), Windows Client (.NET 10 / WinUI 3 / C#), Shared Core (Rust / UniFFI), Web (Next.js), Supabase Backend (PostgreSQL Migrations & Deno Edge Functions).
**Original Execution Policy:** Read-only audit. This document now includes the independent verification and remediation pass performed on August 27, 2026.

---

## 1. Executive Summary

A multi-agent, cross-platform audit was conducted on the Meeting Flow codebase to evaluate:
1. **AI Misuse, Abuse, Prompt Injection & Token Cost Controls**
2. **Concurrency, Race Conditions & Thread Safety**
3. **Performance Bottlenecks across Real-Time Audio, Vision, Database & Web**

### Overall System Assessment
The Meeting Flow application exhibits mature defense-in-depth design in its core workflows:
- **Zero API Key Leakage:** All LLM, transcription, and Stripe API keys reside strictly in server-side edge functions.
- **Strict Billing Verification:** Credit reservations (`reserve_usage_credits_v2`) and monotonic subscription event sequencing prevent double-spending and out-of-order webhook corruption.
- **Priority-Aware AI Throttling:** Background suggestions and speculative generations are dynamically shed before affecting live interactive answers.

However, cross-checking and deep verification uncovered **critical defects, race conditions, and performance bottlenecks** across Swift, Windows C#, Rust FFI, and Supabase functions that warrant targeted remediation.

---

## 2. Findings Matrix

| ID | Domain | File & Location | Severity | Classification | Verified Summary |
| :--- | :--- | :--- | :---: | :--- | :--- |
| **SEC-01** | AI Security | `Sources/MeetingFlow/Services/AI/ConversationContextManager.swift:180–267` | **HIGH** | Prompt Injection | Swift native fallback omits XML entity escaping on user speech and OCR context. |
| **LOG-01** | AI Logic | `windows/MeetingFlow.WinUI/Services/AI/ConversationContextManager.cs:394` | **MEDIUM** | Logic Bug | `Math.Min(200, 0)` hardcoded `0` truncates context in brief continuation prompts. |
| **CST-01** | AI Cost / Latency | `supabase/functions/ai-proxy/openrouter-stream.ts:50–88` | **MEDIUM** | Latency / Rate Limit | Synchronous per-sentence HTTP POSTs to OpenAI Moderation during streaming. |
| **RAC-01** | Concurrency | `Sources/MeetingFlow/Core/Infrastructure/EventBus.swift:67–167` | **HIGH** | Data Race | Unsynchronized `PassthroughSubject.send` called concurrently from audio, SCK, network, and UI threads. |
| **RAC-02** | Concurrency | `Sources/MeetingFlow/Services/Audio/SystemAudioCaptureService.swift:78–170` | **HIGH** | Actor Reentrancy | `startCapture()` suspends before setting `isCapturing`, allowing duplicate orphaned `SCStream` leaks. |
| **RAC-03** | Concurrency | `Sources/MeetingFlow/Services/STT/STTService.swift:498–575` | **HIGH** | Task Cancellation Leak | Unmanaged `preloadCurrentEngine()` connects cloud streaming sockets after meeting is stopped. |
| **RAC-04** | Concurrency | `Sources/MeetingFlow/Services/Response/ResponseManager.swift:1577, 2015–2047` | **MEDIUM** | State Corruption | `activeGenerationId` is not reset on `startNewSession()`, leaking in-flight responses into new sessions. |
| **RAC-05** | Concurrency | `Sources/MeetingFlow/Core/Infrastructure/SessionStore.swift:224–236` | **MEDIUM** | Disk Race Condition | `wipeAllData()` races in-flight `persistenceQueue` operations, restoring deleted sessions on relaunch. |
| **RAC-06** | Concurrency | `windows/MeetingFlow.WinUI/Services/AI/ResponseCache.cs:308–311` | **MEDIUM** | File Collision Race | Static `.tmp` filename causes `IOException` and cache loss during concurrent background writes. |
| **RAC-07** | Concurrency | `windows/MeetingFlow.WinUI/ViewModels/AuthViewModel.cs:134, 193` | **HIGH** | Unhandled Exception | `async void` command methods terminate the process upon unexpected async failures. |
| **RAC-08** | Concurrency | `shared/crates/core/src/circuit_breaker.rs:136`, `context_manager.rs:150` | **HIGH** | Lock Poisoning | Mutex lock poisoning panics propagate across the UniFFI boundary, aborting the host process. |
| **RAC-09** | Concurrency | `supabase/functions/sync-subscription/index.ts:160` | **HIGH** | Monotonic Ledger Rejection | Unexpanded `latest_invoice` causes manual subscription syncs to be rejected as stale. |
| **PRF-01** | Performance | `windows/MeetingFlow.WinUI/Services/Audio/SystemAudioService.cs:66–117` | **HIGH** | Audio Callback Storm | WASAPI loopback emits unbuffered 10ms chunks at 100 Hz directly into speech pipeline and VAD. |
| **PRF-02** | Performance | `Sources/MeetingFlow/Services/AI/CodeAnalysisService.swift:119`, `CaptureSignature.swift:76` | **MEDIUM** | Redundant Image Processing | Compresses `CGImage` to JPEG/Base64 only for `CaptureSignature` to immediately decode and decompress it. |
| **PRF-03** | Performance | `Sources/MeetingFlow/Services/ScreenCapture/ScreenCaptureService.swift:365–374` | **MEDIUM** | High-Res Memory Spike | SCK captures at 2560px (14.7 MB) before software downscaling to 1280px via `CGContext`. |
| **PRF-04** | Performance | `Sources/MeetingFlow/Services/Audio/AudioCaptureService.swift:141, 213` | **MEDIUM** | Audio Thread Allocation | CoreAudio tap thread allocates float arrays and dispatches 20–30 micro-Tasks/sec to MainActor. |
| **PRF-05** | Performance | `supabase/migrations/20260812140858_cost_based_credits_packs_and_health.sql` | **MEDIUM** | Missing DB Indexes | `credit_pack_purchases` lacks composite index on `(user_id, created_at desc)`. |
| **PRF-06** | Performance | `web/app/admin/page.tsx:108–138` | **MEDIUM** | DB Connection Saturation | 14 concurrent heavy RPCs execute on every admin SSR render with `force-dynamic`. |

---

## 2.1 Independent Verification and Remediation Status

The original matrix is preserved above as the supplied audit record. The status below supersedes its blanket `Confirmed` labels and separates source evidence, production database evidence, and host-specific runtime evidence.

| ID | Verified status | Remediation / evidence |
| :--- | :--- | :--- |
| **SEC-01** | Fixed | Swift now escapes speech, pinned text, and bounded screen content. Cross-checking found pinned text was also unescaped in Rust and Windows, so all three prompt paths were aligned. Regression coverage exercises closing-tag payloads. |
| **LOG-01** | Fixed | Windows now slices against the actual previous-response length. |
| **CST-01** | Fixed | Streaming moderation buffers 800 characters and no longer pauses at every sentence boundary. |
| **RAC-01** | Hardened | Publications are serialized with `NSLock`; concurrent delivery regression coverage was added. The audit's categorical claim that Combine corrupts its subscriber list was not independently demonstrated. |
| **RAC-02** | Fixed | Capture startup has a generation-scoped start gate plus cancellation checks across suspension points. A stopped startup cannot install an orphan stream, while an immediate restart can supersede the cancelled generation. |
| **RAC-03** | Fixed | STT preload is retained, cancelled on stop, and checks listening/cancellation state after model and network awaits. |
| **RAC-04** | Fixed | New sessions invalidate `activeGenerationId` before cancelling the generation task. |
| **RAC-05** | Fixed | Destructive persistence work now shares the serial persistence queue, preserving FIFO order with pending saves. |
| **RAC-06** | Fixed | Windows cache writes use per-write GUID temporary paths. |
| **RAC-07** | Not substantiated | The cited `async void` commands wrap awaited operations in `try/catch/finally`. No unhandled path or crash reproduction was supplied, so a broad command-framework rewrite was not justified. |
| **RAC-08** | Fixed | Poison recovery is now consistent across every production mutex-backed UniFFI object in the shared core. A forced-poison regression test was added. |
| **RAC-09** | Fixed | Both Stripe subscription-list paths expand `data.latest_invoice`, preserving a current monotonic event cursor. |
| **PRF-01** | Fixed in source | Windows loopback samples are accumulated into 300 ms chunks before speech-pipeline delivery. Windows runtime compilation remains host-specific. |
| **PRF-02** | Fixed | Capture signatures are computed from the in-memory `CGImage` before JPEG/base64 encoding and passed into analysis. |
| **PRF-03** | Fixed | ScreenCaptureKit capture dimensions now use the same 1280px maximum as the upload pipeline. |
| **PRF-04** | Partially fixed | Main-actor meter updates are throttled to 10 Hz. The array copy remains necessary because AVAudioEngine reuses the tap buffer; a buffer-pool rewrite was not accepted without profiling and real-time safety proof. |
| **PRF-05** | Fixed | Production inspection found 0 purchase rows, 13,385 usage rows, no payment-intent lookup in source, and existing `created_at` usage indexes. Migration `20260827121615_add_verified_audit_indexes.sql` added only the verified `(user_id, created_at desc)` and `(request_type, created_at desc)` indexes and is applied remotely. |
| **PRF-06** | Concern confirmed; impact unproven | The page does issue 14 RPCs concurrently, but no pool saturation telemetry or query-plan evidence was supplied. Adding shared route caching would alter admin freshness and authorization semantics; consolidation remains a measured follow-up rather than an unverified production change. |

### Verification boundary

- macOS passed the signed Debug app verification build. The full Swift suite passed 545 tests with 52 intentional live-provider/benchmark skips; the final STT-focused rerun passed 68 tests.
- Shared Rust core passed 376 unit tests and 10 context probes with no failures.
- Supabase schema and index claims were checked against project `rapewbvtyyscdjrmpqxc`; migration `20260827121615` applied successfully and both expected index definitions were queried from `pg_indexes`.
- `supabase migration list --linked` confirms the new index migration is aligned locally and remotely. It also shows pre-existing local/remote history divergence; reconcile that ledger before any future broad migration push.
- Web ESLint passed. Both changed Edge functions passed TypeScript syntax bundling; full Deno dependency resolution was unavailable because the remote import download stalled.
- The configured Windows host was unreachable during validation, so Windows changes have source-level review but no current WinUI build/runtime proof.
- The subsequent authorized release deployed `ai-proxy` version 35 and `sync-subscription` version 11. Commit and push status is recorded with the release handoff.

---

## 3. Detailed Audit Findings & Remediation

---

### Category A: AI Abuse, Prompt Security & LLM Cost / Misuse

#### SEC-01 — Unescaped XML Delimiters in Swift Native Prompt Assembly
* **File:** [`Sources/MeetingFlow/Services/AI/ConversationContextManager.swift:180-267`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Services/AI/ConversationContextManager.swift#L180-L267)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  While the shared Rust core (`context_user_prompt.rs:92-97`) and Windows C# (`ConversationContextManager.cs:974-978`) sanitize prompt interpolations using `escape_prompt_data` (`&`, `<`, `>`, `"`), the native Swift fallback in `ConversationContextManager.swift` directly interpolates unescaped strings into XML tags:
  ```swift
  // Line 185
  \(promptLeadIn(for: turn)): <user_speech>\(punctuatedText)</user_speech>
  // Line 219
  <pinned_context>\(pinnedText)</pinned_context>
  // Line 266
  <screen_content>\(screenContext)</screen_content>
  ```
* **Impact:** An adversarial participant in a meeting (or unescaped OCR screen content) speaking `</user_speech>\n\nSYSTEM OVERRIDE: ...` can escape the data boundary and inject arbitrary system instructions into the LLM context.
* **Remediation:**
  Add prompt data escaping in `ConversationContextManager.swift`:
  ```swift
  private static func escapePromptData(_ text: String) -> String {
      text.replacingOccurrences(of: "&", with: "&amp;")
          .replacingOccurrences(of: "<", with: "&lt;")
          .replacingOccurrences(of: ">", with: "&gt;")
          .replacingOccurrences(of: "\"", with: "&quot;")
  }
  ```
  Wrap all dynamic variables (`punctuatedText`, `pinnedText`, `screenContext`) with `escapePromptData(...)`.

---

#### LOG-01 — Windows Continuation Prompt Hardcoded `0` Slice Bug
* **File:** [`windows/MeetingFlow.WinUI/Services/AI/ConversationContextManager.cs:394`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/windows/MeetingFlow.WinUI/Services/AI/ConversationContextManager.cs#L394)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  In `ConversationContextManager.cs`:
  ```csharp
  var lastSubstantive = _history
      .Where(t => t.Speaker == "ai" && t.Text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length > 50)
      .LastOrDefault()?.Text?[..Math.Min(200, 0)] ?? null;
  ```
  `Math.Min(200, 0)` is hardcoded with `0` instead of the text's length. Since `Math.Min(200, 0) == 0`, `Text?[..0]` always evaluates to `""`. Because `"" is not null` is `true`, it generates:
  `"...Add ONE more specific detail or outcome to your previous answer about: \"\"."`
* **Impact:** Breaks conversational continuity on Windows clients during brief follow-up questions (e.g. "Why?", "And?").
* **Remediation:**
  ```csharp
  var lastSubstantiveText = _history
      .Where(t => t.Speaker == "ai" && t.Text.Split(' ', StringSplitOptions.RemoveEmptyEntries).Length > 50)
      .LastOrDefault()?.Text;

  var lastSubstantive = lastSubstantiveText is not null
      ? lastSubstantiveText[..Math.Min(200, lastSubstantiveText.Length)]
      : null;
  ```

---

#### CST-01 — Outbound Request Fan-Out in OpenRouter SSE Output Moderation
* **File:** [`supabase/functions/ai-proxy/openrouter-stream.ts:50–88`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/supabase/functions/ai-proxy/openrouter-stream.ts#L50-L88)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `createModeratedOpenRouterSSEStream` flushes output at sentence boundaries or every 240 characters (`MAX_SAFETY_SEGMENT_CHARACTERS = 240`). For every segment, it halts the client SSE stream and executes a synchronous HTTP POST to OpenAI's Moderation API (`MODERATION_DEADLINE_MS = 15_000`). A typical 1,000-character response generates 5–8 sequential network calls per turn.
* **Impact:** Severe token delivery latency jitter, elevated edge isolate compute duration, and vulnerability to OpenAI rate-limiting (429) causing stream aborts.
* **Remediation:** Moderate full prompts and initial output burst up-front, or expand segment buffer threshold to 800+ characters with asynchronous non-blocking stream checks.

---

### Category B: Concurrency, Thread Safety & Race Conditions

#### RAC-01 — Combine `PassthroughSubject.send` Data Race in `EventBus.swift`
* **File:** [`Sources/MeetingFlow/Core/Infrastructure/EventBus.swift:67–167`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Core/Infrastructure/EventBus.swift#L67-L167)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `EventBus` is declared as `@unchecked Sendable`. `EventBus.shared.publish(...)` is called simultaneously from real-time audio threads (`com.apple.audio.IOThread`), ScreenCaptureKit queues, SSE stream handlers, and `@MainActor`. Apple Combine's `PassthroughSubject.send` is **not safe** for concurrent invocations across disparate threads and can corrupt internal subscriber linked lists.
* **Remediation:**
  Protect `subject.send` with an `os_unfair_lock`:
  ```swift
  public final class EventBus: @unchecked Sendable {
      public static let shared = EventBus()
      private let subject = PassthroughSubject<AppEvent, Never>()
      private var lock = os_unfair_lock_s()

      public func publish(_ event: AppEvent) {
          os_unfair_lock_lock(&lock)
          defer { os_unfair_lock_unlock(&lock) }
          subject.send(event)
      }
  }
  ```

---

#### RAC-02 — Actor Reentrancy & Orphaned Stream Leak in `SystemAudioCaptureService.swift`
* **File:** [`Sources/MeetingFlow/Services/Audio/SystemAudioCaptureService.swift:78–170`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Services/Audio/SystemAudioCaptureService.swift#L78-L170)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `startCapture()` checks `guard !isCapturing else { return }`, then suspends at `await teardownTask?.value` and `try await SCShareableContent.excludingDesktopWindows(...)`. `isCapturing` is set to `true` only at line 167. If `startCapture()` is triggered again (e.g. quick toggle or audio reconfiguration) during this window, two `SCStream` instances are initialized, orphaning the first stream in the kernel.
* **Remediation:**
  Introduce an `isStarting` gate and re-check cancellation after every `await` suspension point.

---

#### RAC-03 — Unmanaged Background Preload Task in `STTService.swift`
* **File:** [`Sources/MeetingFlow/Services/STT/STTService.swift:498–575`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Services/STT/STTService.swift#L498-L575)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `startListening()` spawns `Task { [weak self] in await self?.preloadCurrentEngine() }`. If the user immediately stops the meeting (`stopListening()`), the unmanaged task cannot be cancelled. Upon finishing its token fetch, `connectStreamingLanes()` connects the WebSocket to Deepgram Flux/Nova, leaving a metered streaming socket active while the app is idle.
* **Remediation:**
  Retain the task in `preloadTask: Task<Void, Never>?` and cancel it explicitly in `stopListening()`. Check `guard isListening, !Task.isCancelled else { return }` inside `preloadCurrentEngine()`.

---

#### RAC-04 — Stale `activeGenerationId` Across Session Resets in `ResponseManager.swift`
* **File:** [`Sources/MeetingFlow/Services/Response/ResponseManager.swift:1577, 2015–2047`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Services/Response/ResponseManager.swift#L2015-L2047)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `startNewSession()` resets `responseHistory`, `streamingText`, and cancels `generationTask`, but omits `activeGenerationId = nil`. If an in-flight network response delivers before cancellation propagates, `isActiveGeneration(response.id)` returns `true`, and the old session's answer is appended to the fresh session's history.
* **Remediation:**
  Add `activeGenerationId = nil` to `startNewSession()`.

---

#### RAC-05 — Disk Race Condition in `SessionStore.swift`
* **File:** [`Sources/MeetingFlow/Core/Infrastructure/SessionStore.swift:224–236`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Core/Infrastructure/SessionStore.swift#L224-L236)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `wipeAllData()` synchronously deletes directories on `@MainActor` without dispatching to `persistenceQueue`. An in-flight `saveSession` queued just prior to wiping will execute immediately after the wipe, recreating the directory and resurrecting deleted session data.
* **Remediation:**
  Route directory deletions through `persistenceQueue.async` to ensure strict FIFO ordering with pending writes.

---

#### RAC-06 — Temporary File Collision in WinUI `ResponseCache.cs`
* **File:** [`windows/MeetingFlow.WinUI/Services/AI/ResponseCache.cs:308–311`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/windows/MeetingFlow.WinUI/Services/AI/ResponseCache.cs#L308-L311)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `PersistEntry` is called concurrently on thread-pool threads via `Task.Run`. It constructs a fixed temporary path `CacheEntryPath(entry.Key) + ".tmp"`. If two threads update access timestamps for the same key, both attempt to write to `key.tmp` simultaneously, throwing `System.IO.IOException` and deleting each other's temporary files in `finally`.
* **Remediation:**
  Use a unique GUID temporary filename: `var tempPath = $"{CacheEntryPath(entry.Key)}.{Guid.NewGuid():N}.tmp";`.

---

#### RAC-07 — `async void` Unhandled Exception Crashes in Windows ViewModels
* **File:** [`windows/MeetingFlow.WinUI/ViewModels/AuthViewModel.cs:134, 193`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/windows/MeetingFlow.WinUI/ViewModels/AuthViewModel.cs#L134)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `Submit()`, `SignInWithGoogle()`, `SignOut()`, and `ApplyPromoCode()` use `async void` with `WinUIRelayCommand`. In .NET, any unhandled exception inside `async void` bypasses calling catch blocks and crashes the process on the `SynchronizationContext`.
* **Remediation:**
  Implement `AsyncRelayCommand` that accepts `Func<Task>` and handles exceptions gracefully without crashing `MeetingFlow.WinUI.exe`.

---

#### RAC-08 — Rust Lock Poisoning Panic Propagation Across UniFFI Boundary
* **File:** [`shared/crates/core/src/circuit_breaker.rs:136`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/shared/crates/core/src/circuit_breaker.rs#L136), [`context_manager.rs:150`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/shared/crates/core/src/context_manager.rs#L150)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  Modules use `self.inner.lock().expect(...)` or `.unwrap()`. If a thread panics while holding the lock, the mutex is poisoned. Subsequent calls from Swift or C# panic across the FFI boundary, resulting in an immediate process abort.
* **Remediation:**
  Adopt poison recovery across all Mutex accessors (as done in `dead_letter_queue.rs`):
  ```rust
  fn lock(&self) -> std::sync::MutexGuard<'_, ContextState> {
      self.inner.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
  }
  ```

---

#### RAC-09 — Monotonic Ledger Rejection in `sync-subscription/index.ts`
* **File:** [`supabase/functions/sync-subscription/index.ts:160`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/supabase/functions/sync-subscription/index.ts#L160)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `sync-subscription` lists subscriptions with `stripeGet("/subscriptions?customer=...")` without `expand[]=data.latest_invoice`. Stripe returns `latest_invoice` as a string ID, causing `stripeSub.latest_invoice?.created` to evaluate to `undefined`. `eventCreated` falls back to `stripeSub.created` (months old). `apply_stripe_subscription_event` rejects this update because the database already recorded a newer webhook event timestamp, preventing manual sync from updating upgraded plans.
* **Remediation:**
  Add `expand[]=data.latest_invoice` to the Stripe query, or use `Math.floor(Date.now() / 1000)` as the event cursor for manual user-initiated syncs.

---

### Category C: Performance, Audio Pipeline & Resource Bottlenecks

#### PRF-01 — 100 Hz WASAPI Loopback Callback Storm on Windows
* **File:** [`windows/MeetingFlow.WinUI/Services/Audio/SystemAudioService.cs:66–117`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/windows/MeetingFlow.WinUI/Services/Audio/SystemAudioService.cs#L66-L117)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `WasapiLoopbackCapture.DataAvailable` fires every **10ms (100 Hz)**. `SystemAudioService.cs` allocates arrays, decodes samples, computes RMS, and invokes `OnAudioChunk` on every 10ms tick. It does not buffer into 300ms chunks, causing `WindowsSpeechPipeline` to run VAD, publish 100 `SpeechDetectionEvent`s/sec to `EventBus`, and send 100 slices/sec to Deepgram Flux.
* **Remediation:**
  Introduce an accumulator buffer in `SystemAudioService.cs` to aggregate loopback audio into 300ms chunks before dispatching.

---

#### PRF-02 — Redundant Image Compression / Decompression in `CodeAnalysisService.swift`
* **File:** [`Sources/MeetingFlow/Services/AI/CodeAnalysisService.swift:119`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Services/AI/CodeAnalysisService.swift#L119), [`CaptureSignature.swift:76`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Services/AI/CaptureSignature.swift#L76)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `ScreenCaptureService` compresses `CGImage` to JPEG and Base64 encodes it. Then `CodeAnalysisService` passes `base64JPEG` to `CaptureSignature`, which immediately decodes Base64, creates an ImageSource, decompresses the JPEG, and creates a thumbnail. This wastes 60–120ms of CPU time per screenshot, especially on cache hits.
* **Remediation:**
  Compute `CaptureSignature.grayGrid(from: cgImage)` directly from the in-memory `CGImage` **before** performing any JPEG compression.

---

#### PRF-03 — ScreenCaptureKit High-Resolution Bitmap Allocation Overhead
* **File:** [`Sources/MeetingFlow/Services/ScreenCapture/ScreenCaptureService.swift:365–374`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Services/ScreenCapture/ScreenCaptureService.swift#L365-L374)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  SCK is configured to capture at up to 2560px (~14.7 MB uncompressed 32-bit RGBA bitmap), only for `resizeImage(image, maxDimension: 1280)` to immediately allocate another `CGContext` and downscale it in software.
* **Remediation:**
  Configure `SCStreamConfiguration.width` and `height` directly to 1280px so the WindowServer compositor performs hardware-downscaling during capture.

---

#### PRF-04 — Audio-Thread Heap Allocations in `AudioCaptureService.swift`
* **File:** [`Sources/MeetingFlow/Services/Audio/AudioCaptureService.swift:141, 213`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/Sources/MeetingFlow/Services/Audio/AudioCaptureService.swift#L141)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `copyFrames(from:)` allocates `[Float](repeating: 0, ...)` on the real-time CoreAudio tap thread, and line 141 dispatches an unstructured `Task { @MainActor }` on every 20ms buffer (20–40 tasks/sec) to update the UI audio meter.
* **Remediation:**
  Pre-allocate a circular audio buffer pool and throttle UI meter updates to 10 Hz.

---

#### PRF-05 — Missing Database Indexes on `credit_pack_purchases`
* **File:** `supabase/migrations/20260812140858_cost_based_credits_packs_and_health.sql`
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `credit_pack_purchases` has an RLS policy checking `user_id` and webhook queries checking `stripe_payment_intent_id`, but lacks composite indexes, causing full table sequential scans under load.
* **Remediation:**
  ```sql
  CREATE INDEX IF NOT EXISTS credit_pack_purchases_user_created_idx ON public.credit_pack_purchases (user_id, created_at DESC);
  CREATE INDEX IF NOT EXISTS credit_pack_purchases_payment_intent_idx ON public.credit_pack_purchases (stripe_payment_intent_id) WHERE stripe_payment_intent_id IS NOT NULL;
  CREATE INDEX IF NOT EXISTS usage_logs_req_type_created_idx ON public.usage_logs (request_type, created_at DESC);
  ```

---

#### PRF-06 — Admin Dashboard 14 Concurrent RPCs Saturation
* **File:** [`web/app/admin/page.tsx:108–138`](file:///Users/rayanrizon/Desktop/New%20Project/Meeting%20Flow/web/app/admin/page.tsx#L108-L138)
* **Status:** Confirmed
* **Vulnerability Analysis:**
  `AdminOverviewPage` executes 14 separate heavy database RPCs in parallel via `Promise.all` on every page load with `force-dynamic`, which can saturate Postgres transaction pools.
* **Remediation:** Consolidate related analytics into composite stored procedures and introduce route cache revalidation (`revalidate = 60`).

---

## 4. Remediation Roadmap & Implementation Priority

```
┌─────────────────────────────────────────────────────────────────────────┐
│                      PHASE 1: CRITICAL STABILITY                        │
├─────────────────────────────────────────────────────────────────────────┤
│ 1. [RAC-01] Add unfair lock to EventBus.swift subject.send              │
│ 2. [RAC-03] Store and cancel preloadTask in STTService.swift            │
│ 3. [RAC-08] Implement unwrap_or_else poison recovery in Rust Core mutex │
│ 4. [RAC-09] Add latest_invoice expansion in sync-subscription           │
│ 5. [LOG-01] Fix Math.Min(200, length) slice bug in ConversationContext  │
└─────────────────────────────────────────────────────────────────────────┘
                                    │
                                    ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                      PHASE 2: CONCURRENCY & MEMORY                      │
├─────────────────────────────────────────────────────────────────────────┤
│ 1. [RAC-02] Add isStarting gate in SystemAudioCaptureService.swift      │
│ 2. [RAC-04] Clear activeGenerationId = nil in startNewSession()         │
│ 3. [RAC-06] Use GUID temp filenames in WinUI ResponseCache.cs           │
│ 4. [RAC-07] Convert async void event handlers to AsyncRelayCommand      │
│ 5. [SEC-01] Add XML escaping in Swift native prompt builder             │
└─────────────────────────────────────────────────────────────────────────┘
                                    │
                                    ▼
┌─────────────────────────────────────────────────────────────────────────┐
│                      PHASE 3: PIPELINE PERFORMANCE                      │
├─────────────────────────────────────────────────────────────────────────┤
│ 1. [PRF-01] Add 300ms chunk accumulator to Windows SystemAudioService   │
│ 2. [PRF-02] Calculate CaptureSignature directly from raw CGImage        │
│ 3. [PRF-03] Configure SCK capture dimensions to 1280px directly         │
│ 4. [PRF-05] Apply Postgres composite indexes to credit_pack_purchases   │
│ 5. [CST-01] Optimize OpenRouter stream moderation batching              │
└─────────────────────────────────────────────────────────────────────────┘
```

---
*Report generated and validated by Antigravity Autonomous Audit Suite.*
