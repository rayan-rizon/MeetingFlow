# Turn finalization implementation and verification — 3 November 2026

## Result

Implemented architecture-review candidate 2 with macOS as the reference. Both
desktops' `TurnFinalization` modules own confirmed text, ordered final jobs,
pending heads, reset identity and the bounded attribution wait. Native capture,
language gates, echo evidence and presentation retain their existing owners.
See [the contract](../qa/turn-finalization-contract.md).

The Swift `TurnAssembly` and Windows `TranscriptTurnCoordinator` state holders
were replaced. Removed duplicate task/head collections, separate attribution-clock
state, obsolete final-task retirement helpers and Windows's drain/restore commit
path. Windows final judgement and confirmation now run as one module transaction.
Both Windows lanes share one state lock while provider awaits remain independent.

Regression tests exposed and fixed duplicate/retired Windows completions changing
another final's pending count, an empty Windows final starting attribution, and a
macOS provider end buffered behind batch work applying after a reset. Source
cross-checking also found a deferred Windows commit bypassing attribution; it
now uses the common gate. A new ticket cannot be retired by old
work even while the new final is still active. No Rust FFI/schema changes or
audio/DSP threshold changes accompany this extraction.

The eventual commit also includes the earlier authorized answer-lifecycle and
metered-request changes, previously verified in their separate records. No push,
deployment or Windows release is part of this work.

## Fresh automated verification

`bash scripts/verify-stt.sh` completed with exit code 0 after all source changes
and deliberate mutations were restored. Its final run was
`20261103T143817Z`.

| Check | Result |
| --- | --- |
| Rust library | 716 passed |
| Rust context probes / benchmark | 10 / 1 passed |
| Swift XCTest | 1,719 executions, 56 skipped, zero failures |
| Swift Testing | 6 passed |
| Windows portable policy, actual Rust FFI | 513 passed |
| Windows managed recovery | 12 passed |
| Edge/security/relay/shared Deno suites | 300 passed |
| Fresh macOS bundle and process launch | `./scripts/build-and-run.sh --verify`, exit 0 |
| Strict deep bundle signature | Passed |
| CodeScene new Swift/C# module and new tests | 10/10 |
| CodeScene modified/staged safeguard | Passed |
| Tracked/staged whitespace | Passed |

Existing Keychain tests remain excluded from the unattended command; reported
Swift skips remain skips. Existing compiler warnings and unrelated CodeScene
findings remain visible. An intermediate focused .NET command omitted the native
library environment variable; rerunning with the actual release dylib passed.
Moving Swift turn state to the main actor also required actor annotations on its
existing synchronous tests. No failed intermediate run was counted as passing.

Four deliberate mutations each failed the expected test:

1. Bypass the Swift final ticket's epoch.
2. Allow a buffered Swift provider end through a reset.
3. Allow a duplicate Windows final to consume another pending slot.
4. Give Windows lanes separate locks, allowing cross-lane lock inversion.

The first three failed assertions; the lock-inversion case failed its bounded
timeout. All mutations were restored. The concurrent test exercises 500 commit
and cross-lane-read transitions per lane. Shared JSON timeline fixtures exercise
the actual implementations, rather than matching source text.

## Actual macOS app and provider replay

Built, signed and launched the real `.app` and drove its existing development
PCM replay route through the actual STT service and native event/UI pipeline.
The synthetic voice samples run in real time; they are not injected transcript
strings. Live transcripts and commits were observed in unified logs. AI replies
were already set to Only when I ask, and no answer was requested.

| Engine/scenario | Observed result |
| --- | --- |
| Local Whisper base: one speaker question, one candidate answer and two separate identical replies | All four expected turns matched their source/text; each repeated reply committed separately without another utterance; `SETTLED true` |
| Soniox: candidate overlaps a longer speaker scenario, speaker audio copied onto mic as echo, two repeated replies and a later question | Intended candidate answer and both repeats survived and committed separately; speaker scenario remained in history; `SETTLED true`. The entire scenario is not a clean ASR/echo pass; see below. |
| Same Soniox scenario with pre-extraction STT implementation | Reproduced the same extra candidate “Alright.” and the later question's wording error; intended answer/repeats/scenario retained; `SETTLED true` |

The Soniox run emitted an unrequested “Alright.” candidate turn and recognized
“What would you monitor…” as “What will the monitor…”. These also occurred with
the old STT implementation under the same scripted replay. They are recorded as
existing ASR/echo limitations, not silently counted as passing or fixed here.
This comparison does not establish broad provider equivalence or perfect accuracy.

After restoring the current source and rebuilding, the same Soniox scenario was
repeated again and settled with the same seven history turns and the same known
ASR limitations. The real app's accessibility tree showed the intended answer,
both separate repeated replies and the preceding speaker scenario. Pause/resume
preserved those rows. Stop Meeting succeeded through its existing confirmation
after the required pointer-settling delay. Synthetic context was cleared before
stop; its expected empty-report warning was dismissed and the app left idle.
Cloud Quality/Soniox and the original stealth preference were restored; reply
mode remained Only when I ask.

The first local replay command accidentally URL-encoded spaces as `+`, which the
existing debug route treated literally. That input-harness run is excluded from
the acceptance result. The corrected command uses percent-encoded spaces and
produced the four exact expected local turns.

For the baseline comparison only, task-owned STT source was backed up, replaced
with its pre-extraction HEAD version and built. It was restored byte-for-byte
before the final full gate and fresh app build. Other pending modules were kept
constant. The final app uses the restored current implementation.

## Windows and acceptance limits

The actual C# module compiles/runs in the portable policy project with the actual
Rust library. Full native WinUI acceptance still requires Windows. A fresh managed
diagnostic compile on this Mac reported 798 missing/generated UI diagnostics and
zero diagnostics in the changed AI/STT source. The overall compile failed; this
is not a passing WinUI build.

No physical speaker/headphone/microphone acceptance, other cloud-provider replay,
or native Windows device test was run. Shared observable lifecycle rules and
portable parity tests do not prove those device/provider behaviors. Native
Windows CI and the full physical checklist remain release acceptance steps.

## Cleanup

The source tests, shared fixtures and validation contracts are intentional source
artifacts. Task-only mutation scripts, temporary baseline backups, exploratory
architecture HTML/scripts and temporary logs are removed after recording results.
Task-owned ignored STT evidence directories are also disposable; this record
retains their run ID and result. App bundles, model assets, native libraries,
build caches and the required graphify knowledge graph remain useful project
artifacts and are retained. Unrelated user files are not purged with `git clean`.

Graphify's final AST update completed. Nine partially extracted source files and
an empty Cargo.toml result remain parser coverage limitations, as in earlier runs.

Reproduce the automated gate with `bash scripts/verify-stt.sh`. Run
`./scripts/build-and-run.sh --verify` for the native macOS package. The edge test
command and local database instructions are in the metered-request record.
