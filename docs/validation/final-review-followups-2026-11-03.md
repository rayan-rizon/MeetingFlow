# Final architecture review follow-ups — 3 November 2026

Implemented recommendations 1, 2 and 4 from the final review of `2377ade64`.

## Changes

- macOS focused rewrites now capture the target turn's answer evidence. Both
  ordinary and intent generation retire on nonempty interviewer partials.
  Windows focused rewrites also capture their target evidence. Candidate speech
  and empty interviewer partials retain the focused result.
- Removed Windows's detached paid-request queue, its only caller, and the now
  unused transient-error helper. Its generated results had no delivery consumer.
  Existing manual Retry remains. Automatic reconnect uses one identity/evidence
  checked failure within the existing 30-second window and restarts the normal
  generation/delivery/cancellation path. Taking the failed owner and claiming
  its replacement are atomic under the request lock. Reset, success and a
  non-connectivity failure clear automatic recovery.
- Removed the duplicate, test-only `parseNova`. Its three tests now exercise
  production `parseNovaStream`, including literal word timing. Stable-segment,
  empty-final and utterance-boundary behavior remains on that same implementation.

## Regression evidence

The new Swift manager tests use the real event bus, conversation context and
response manager with a suspended transport. The transport deliberately finishes
after cancellation to verify that stale results cannot publish. Both interviewer
partial and committed-evidence tests failed by delivering the old rewrite before
the fix; candidate/empty-partial cases passed and remain passing. An initial
test setup hit the real intent-button cooldown; the corrected setup waits for it.

The new Windows recovery tests compile the actual production module in the
portable policy project. The initial run failed because the module did not yet
exist. They cover supersession, invalidation/reset, changed evidence, expiry,
single consumption, success and non-connectivity outcomes. Deliberately bypassing
the identity/evidence check failed all three stale-owner cases. The source was
restored byte-for-byte and all five cases passed again.

The old Nova test parser failed the new literal audio-window assertion (`nil`
instead of `0.3...1.9`). The migrated production-parser test passes. No production
Nova parsing behavior or audio-processing threshold changed.

## Final checks

| Command / check | Result |
| --- | --- |
| `bash scripts/verify-stt.sh` | Exit 0; run `20261103T152854Z` |
| Rust library / context probes / benchmark | 716 / 10 / 1 passed |
| Swift XCTest | 1,723 executions, 56 skipped, zero failures |
| Swift Testing | 6 passed |
| Windows portable policy with actual Rust dylib | 518 passed |
| Windows managed recovery | 12 passed |
| Selected Swift response/lifecycle/Nova tests | 61 passed |
| Native/companion/single-source Node contracts | 10 passed |
| `make bundle` | Exit 0; fresh macOS package signed |
| `codesign --verify --deep --strict --verbose=1 .build/MeetingFlow.app` | Passed |
| CodeScene new recovery module and tests | 10/10 |
| CodeScene safeguard | Passed after resolving introduced dispatch complexity |
| `git diff --check` | Passed |
| `graphify update .` | Exit 0 |

Run the full portable gate with `bash scripts/verify-stt.sh`. Focused commands:

```sh
swift test --filter 'FocusedAnswerEvidenceTests|StreamingLaneEngineTests|AnswerLifecycle|ResponseTransportSeamTests|AlternativesCarouselTests'
MEETING_FLOW_CORE_LIBRARY="$PWD/shared/target/release/libmeeting_flow_core.dylib" \
  dotnet test windows/MeetingFlow.PolicyTests/MeetingFlow.PolicyTests.csproj \
  --configuration Release --filter AnswerConnectivityRetryTests
node --test Tests/security/companion-boundary.test.mjs \
  Tests/security/windows-single-source.test.mjs Tests/security/native-recovery.test.mjs
make bundle
codesign --verify --deep --strict --verbose=1 .build/MeetingFlow.app
```

## Limits

No live model/provider request, physical audio replay or UI acceptance was run
for these follow-ups. The native macOS package builds, while manager integration
tests use scripted transport and real production consumers. The full Windows
manager/UI requires Windows: a fresh managed diagnostic compile on this Mac
still failed with 798 generated/missing UI diagnostics and no errors in the
changed AI files. This is not a successful WinUI build or Windows device test.

Existing Swift dependency/concurrency warnings, Rust preview-echo dead-code
warning and xUnit assertion-order warnings remain. Graphify still reports nine
partially parsed files and an empty Cargo.toml extraction. CodeScene returns no
score for the streaming actor; its runtime behavior is covered by the tests,
not by an invented health score. Existing manager code-health findings remain;
the safeguard passes relative to the current committed baseline.
