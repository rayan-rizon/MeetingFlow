# Code Health follow-up — 28 October 2026

Continues the profiles-editor refactor through the seven other large application
modules in the initial assessment. These are bounded structural improvements,
not a claim that all debt in the repository is resolved.

## CodeScene measurements

Authenticated CodeScene local analysis; same rules and thresholds before/after.
No rule weights or quality gates were relaxed.

| Module | Before | After |
| --- | ---: | ---: |
| Windows OverlayViewModel | 4.61 | 5.80 |
| macOS STTService | 5.16 | 5.67 |
| Windows WindowsResponseManager | 5.29 | 5.64 |
| macOS ResponseManager | 5.83 | 6.09 |
| AI proxy entry point | 6.20 | 6.78 |
| macOS AppDelegate | 6.25 | 9.53 |
| macOS ConversationContextManager | 6.59 | 7.09 |
| Web profiles editor (previous pass) | 4.57 | 8.83 |

The final CodeScene safeguard passes: all eight original modules are marked
`improved`, with no degraded files. New production files for debug actions,
provider diagnostics, token estimation, and overlay models/policies have no
reported Code Health issues. Major coordinators still have residual complexity
and responsibility-count findings; improvement is intentionally partial.

## Changes

- **Overlay:** independent display-model types move to their own files with the
  same namespaces and APIs. Transcript filtering and language-code lookup become
  small, independently executable policies. Command setup is split by purpose.
- **Speech:** connected/disconnected/end-of-turn handling becomes separate methods;
  the streaming-audio path is separated from batch/VAD routing. Ordering of VAD,
  suppression, synchronous socket sending, deduplication, finalization, and voice
  reset is preserved. No concurrency or timing policy changes are introduced.
- **Responses:** relevance, continuation, and depth retries remain sequential but
  have separate methods. Delivery validation is separated from UI/history
  publication. Windows turn storage is separated from routing; HTTP refusal
  handling retains the original statuses, disposal, messages, and token refresh.
- **Conversation history:** voice numbering, inherited names, and matching-voice
  selection are separated from turn admission/cache invalidation. Prompt strings,
  summarization algorithms, caps, and language decisions are unchanged.
- **App lifecycle:** development URL actions move into a DEBUG-only dispatcher with
  individual handlers. Start/stop keep the existing lifecycle guards in AppDelegate.
  All 62 original routes remain registered, including combined history routes and
  the guarded replay action. Snapshot access retains the same settings window.
- **Proxy:** provider-failure classification and text-token estimation become pure
  modules. Marker precedence, the 2,000-character diagnostic bound, Unicode ranges,
  sampling stride, rounding, credit calculations and response contracts are retained.
  The provider-failure tests now import production code instead of a duplicate.

## Verification

### macOS

- Baseline and post-refactor full suite before the additional debug-action tests:
  `swift test --skip 'ModelLatencyBenchmarkTests|ComprehensiveAIEvaluationTests'`
  — 1,019 XCTest cases, 31 skipped, zero failures, plus six Swift Testing checks.
- Four additional `DebugURLActionsTests` pass: opacity clamping, distinct history
  notifications, optional reply-mode values, and unknown-route isolation.
- Final combined rerun: 1,023 XCTest cases, 31 skipped, zero failures, plus six
  Swift Testing checks. The final Release rebuild also passed after cleanup.
- Route inventory comparison: 62 before / 62 after; no missing or added routes.
- Production compilation: `swift build -c release` passed.
- Live paid-provider benchmark/evaluation suites were excluded. Other live-test
  gates account for the 31 skipped cases. No live meeting reliability claim is made.

### Windows

The host `meeting-flow-windows` could not be reached by SSH. A temporary .NET 10
SDK was installed outside the repository to run the portable suite locally.

- Baseline PolicyTests: 163 passed, 21 failed.
- After refactor: 174 passed, 21 failed. The failing test-name sets are identical;
  no new failures. The 11 added cases pass, covering all language names/defaults,
  all pinned/search combinations, ordering, and transcript property notifications.
- Roslyn parses all eight changed/new C# source/test files with zero syntax errors.
- Full WinUI build attempt could not complete: this Mac lacks the
  `Microsoft.WindowsDesktop.App.WindowsForms` targeting pack (NETSDK1127).
  This is not a successful WinUI semantic build or Windows runtime verification.
- Existing failures include native Rust DLL calls and UI/accessibility/geometry
  contract expectations. They are recorded as baseline debt, not fixed here.

### Proxy and repository

- `deno test --allow-env --allow-read supabase/functions/ai-proxy`: 21 registered
  tests pass, along with the existing top-level assertion suites. New cases compare
  Unicode boundaries, surrogate behavior, long-prompt sampling and diagnostic
  precedence against the old behavior.
- Full entry-point `deno check` was blocked fetching the existing floating
  `https://esm.sh/@supabase/supabase-js@2` dependency. A separate HTTPS request also
  timed out; the stalled check was stopped. The extracted modules type-check as
  part of the passing tests. No dependency URL was changed to bypass this issue.
- `git diff --check`: passed.
- `graphify update .`: refreshes the AST graph. Existing Swift parser limitations
  and unsupported Cargo.toml extraction warnings remain outside this refactor.

Changes are local and uncommitted. No migration, deployment, release publication,
or live profile/account changes are included.
