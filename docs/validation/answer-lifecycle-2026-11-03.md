# Answer lifecycle implementation and verification — 3 November 2026

## Result and scope

Implemented `AnswerLifecycle` on macOS first and connected Windows to the same
identity/evidence/retry/refinement rules. The reference behavior is macOS.
Shared JSON fixtures exercise the actual Swift and C# lifecycle implementations;
the existing shared Rust refinement decisions and native bindings did not change.

The module owns identity, evidence validity and cache context, the one quality
retry, recovery ordering, refinement verdict and cache-write eligibility. The
native managers retain transport, accounting and presentation. macOS refinement
measurements now take explicit meeting context. Windows's former independent
validator/retry ladder uses the macOS shared-core gate order instead, and its
recovery follows the existing macOS `StreamRecovery` ladder.

Windows also adopts macOS cache eligibility and fixes the focused-task response
ID mismatch: the focused result uses the identity actually claimed for its task.
Stopped/superseded results cannot reuse a newer task's identity or retry budget.
Existing ordinary recovery and quality retries remain distinct. This work does
not change STT capture, attribution, provider selection, prompts, subscriptions,
cloud deployment or generated bindings. No commit, push or release was made.

See [answer lifecycle contract](../qa/answer-lifecycle-contract.md).

A later cleanup removed the remaining unused Windows `WordCount` helper and
corrected stale refinement comments. The desktop gate was rerun successfully in
`out/stt-validation/20261103T135721Z/`, with the same counts shown below. See the
[metered request verification](metered-request-2026-11-03.md) for that later run
and architecture-review candidate 3.

## Fresh final verification

`bash scripts/verify-stt.sh` completed with exit code 0. Evidence is in
`out/stt-validation/20261103T124030Z/` (ignored local output).

| Check | Final result |
| --- | --- |
| Rust library tests | 716 passed, zero failed |
| Rust context probes | 10 passed |
| Rust benchmark integration test | 1 passed |
| Swift XCTest | 1,712 executions, 56 skipped, zero failures |
| Swift Testing | 6 passed |
| Windows portable policy / actual Rust FFI | 505 passed, zero skipped/failed |
| Windows managed recovery | 12 passed |
| Tracked/staged whitespace checks | Passed |
| `make bundle` | Passed, exit code 0 |
| `codesign --verify --deep --strict --verbose=2 .build/MeetingFlow.app` | Passed, exit code 0 |
| CodeScene pre-commit safeguard | `quality_gates: passed` |
| Graphify AST update | Completed, exit code 0 |

The unattended Swift command excludes interactive Keychain tests. The 56 reported
skips remain visible in the Swift evidence; no skipped/provider case is counted
as a pass. The full run produced existing compiler warnings (including the Rust
preview echo constructor and Swift concurrency/dependency warnings); it was not a
warning-free run.

CodeScene reviewed changed handwritten source and tests. After correcting the
introduced C# complexity and primitive-argument findings, the final safeguard
passed. Confirmed scores: both new `AnswerLifecycle` files 10; Windows recovery
and refinement 10; macOS `ResponseManager` 9.09 (review baseline 8.81). The larger
native managers retain pre-existing unrelated code-health findings.

Graphify reported nine partially extracted files and an empty Cargo.toml node
result. This is an AST parser coverage limitation; source was also read directly.
No new full semantic graph extraction was run.

## Failure sensitivity and resolved intermediate runs

Before implementation, lifecycle tests could not compile because the module was
absent. Missing recovery/cache behavior similarly failed before it was added.
Four deliberate behavioral mutations then failed assertions as intended:

1. macOS: bypass the shared quality-retry budget.
2. Windows: bypass the shared quality-retry budget.
3. macOS: deny the refinement plan its otherwise available retry.
4. Windows: deny the refinement plan its otherwise available retry.

All mutations were restored before final verification. Shared recovery tests
also assert that a recovery retry spends the same budget used by refinement.

An initial fixture expected a three-word fragment to trigger an eight-word
cut-off signal. Both platforms returned the same result; the fixture was changed
to a genuinely cut-off sentence above the signal floor. No production threshold
was changed to satisfy it. A missing local dylib and a Swift test import name
collision caused intermediate harness failures; the library was rebuilt and the
import corrected before the successful full run. A concurrent incremental Swift
link attempt also failed while a new getter was being added; the later complete
build/test and bundle checks passed.

## Windows and live acceptance limits

The actual C# lifecycle and recovery files compile and run in the portable policy
project with the native Rust dylib. Full native Windows/WinUI build was attempted
on this Mac, but both XAML compiler modes failed before a native build completed:

- The executable XAML path did not produce output.json.
- The managed XAML path could not complete its platform-specific task.

An additional Roslyn/managed diagnostic compile reported no errors in the changed
AI/lifecycle files. Its overall result was still failure: missing generated XAML
members caused 798 diagnostics in App, Views and Controls. This diagnostic is not
a passing WinUI build or integration run.

Native Windows CI, Windows UI/device acceptance, physical macOS audio acceptance,
provider replays and live semantic answer quality were not executed for this
change. They remain release acceptance steps; local portable parity is not proof
of those behaviors. No assertion of universal absence of regressions is made.

Task cleanup after turn-finalization verification removed temporary `/tmp` logs
and task-owned ignored evidence directories. Paths above identify historical
runs; this record retains their commands and results.
