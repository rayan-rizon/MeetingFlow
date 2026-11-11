# Overlay window refactor verification - 12 November 2026

## Result and scope

The attached diagnostics identify `OverlayWindow.xaml.cs`. Its current starting
Code Health was **2.41**. The final CodeScene CLI review scores it **10.00**, and
the main file falls from **3,059 to 358 physical lines**. All 27 newly extracted
partials score **9.04-10.00**. The five pre-existing partials retain their scores
(9.10-10.00); both updated source-contract test files score 10.00.

The main file retains state declarations, initialized fields, native-window
construction and cleanup. Feature files group answer actions, composer layout and
input, capture controls and presentation, content sizing, live-bar layout, menus,
preflight, reports, resizing, transcript rows and ticker, window geometry/shape,
glass/theme resources, hover and status/meeting indicators. The prior uncommitted
Settings refactor is preserved.

The follow-up refinements reduce branching in composer updates, content sizing,
capture notification dispatch, popover construction and live-bar layout. The live
bar uses an immutable layout value and shared visibility conversions, retaining
the original thresholds and conditions. No XAML, macOS source, STT/provider logic,
native bindings, commands, labels, colors or preference values were changed.

## Behavior preservation

Roslyn verifies **227 of the original 237 members are token-identical** after
relocation, including the constructor, cleanup and transcript rendering. Every
original field declaration and initializer remains in its original order.
All partials parse without C# syntax errors.

Eight changed methods reconstruct exactly to their original token sequences when
the extracted helpers, predicates, layout values and visibility conversions are
expanded. This covers composer side-effect order, thumbnail loading, menu/card
creation, content-height calculations, queued sizing and live-bar decisions.
All capture-notification labels retain their original ordering and case effects;
grouped `or` patterns preserve the former fallthrough cases. The solution guards
retain their original short-circuit order. These are source checks, not proof of
all runtime schedules or hardware behavior.

The stealth-rim and glass-theme source contracts now read their respective partial
files. Their assertions are unchanged. The full policy suite includes the existing
Mac geometry, presentation, transcript and settings contracts.

## Fresh verification

Baseline commands ran before editing: **875 native tests passed, 1 capture test
skipped**, and **750 policy tests passed**.

| Final check | Result |
| --- | --- |
| WinUI Release x64 build and native tests, isolated output | 875 passed, 1 capture test skipped, 0 failures |
| Windows policy suite using the optimized native core | 750 passed, 0 failures |
| Managed recovery | 14 passed, 0 failures |
| Full STT script with `RUST_TEST_THREADS=1` | Passed, exit 0 |
| Rust debug suite in that script | 919 unit, 2 integration, 10 context probes, 1 benchmark test passed |
| Optimized neural cold-start gate | Passed |
| Roslyn preservation checks | Passed |
| Git whitespace check | Passed |
| Graph refresh without clustering | Completed; existing Swift/Cargo parser warnings retained |

The previous task's missing/corrupt debug artifacts were repaired with Cargo's
package-scoped `clean --profile dev -p meeting-flow-core`, preserving source and
the Release output. Cargo reported removing 8.2 GiB of generated artifacts, which
were then rebuilt. The first full parallel debug run had **918 passes and one
failure** in `first_capture_waits_for_a_reference_arriving_within_the_startup_budget`.
The failed test passed in isolation, and the entire STT script passed with Rust
tests serialized. The original concurrent failure is retained as evidence of
timing sensitivity; an unconditional parallel-test pass is not claimed. No Rust
source was changed to make the test pass.

## Native preview and parity limits

The rebuilt isolated executable was launched in UI-review/layout-preview mode.
Observed checks included rendering the folded transcript and answer, navigating
from answer 4 to 3 and back to the latest, opening/focusing Ctrl+F search, typing
`project` and observing one matching transcript line, returning to the folded
view, rendering the settings flyout, closing it, and restoring the expanded
preview. Only the task's preview process was stopped. No audio capture or paid AI
action was started.

This preserves existing Windows behavior and Mac source contracts. Full Mac
runtime/pixel parity, live-provider replays and physical-device acceptance were
not verified on this Windows host.

## CodeScene safeguard boundary

CLI OAuth works. MCP review, score and pre-commit tools were attempted but still
reject the configured token; installation verification confirms API 401 while CLI
connectivity works. No Code Health rule or threshold was altered.

The ordinary whole-workspace delta reports inherited findings as new when code
moves into new files, and also includes the prior uncommitted Settings work. It
does not pass unconditionally. A separate comparison repository places the exact
original overlay member bodies at their final file locations, then compares the
actual refinements and the two source-contract test changes. **That relocation-aware
`delta --git-hook` passes, exit 0**. This distinguishes moved debt from introduced
regressions without staging or committing the user's work.

Ignored evidence includes `out/overlay-next-before-health.json`,
`overlay-next-health-final.json`, `overlay-next-equivalence.log`,
`overlay-next-baseline-native.log`, `overlay-next-baseline-policy.log`,
`overlay-next-native-final.log`, `overlay-next-policy-final.log`,
`overlay-next-stt-final.log`, `overlay-next-startup-recheck.log`,
`overlay-next-stt-serialized.log`, `overlay-next-relocation-safeguard.log`,
`overlay-next-workspace-delta.log` and `overlay-next-graph-final.log`.
