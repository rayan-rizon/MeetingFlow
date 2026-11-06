# Overlay parity and view-model verification - 6 November 2026

## Result and scope

Windows now follows the requested Mac toolbar: no standalone search or destructive
clear icon, no duplicated question or invented CURRENT ANSWER title. Search remains
available with window-local Ctrl+F and filters on every text change. Existing session
commands remain available. The checked-in Mac source still includes search/clear in
some states; the requested toolbar follows the user's description of the running Mac.

Refine chips use the Mac source dimensions: 26 high, 11-point medium labels, 11-point
horizontal insets, and a fixed 14-point icon/shortcut slot with 9.5-point bold icons.
Hover, pressed and disabled states share one template. Toolbar icons use regular
outlines; capture options and text controls use mapped glyphs. Category badges use
the same icon renderer. Answer text uses Segoe UI Variable Text and explicit normal
weight, with a Windows baseline approximation of the Mac seven-point line spacing.
The debug preview contains realistic prose rather than artificial markdown headings.

Width comparison found one mismatch: Windows could enlarge a single-column overlay
to fit its toolbar. It now uses the same fixed **760 logical units** as Mac. Both bar
and expanded overlay retain that width. Two-column mode defaults to **880**, retaining
saved widths through **1040** on both platforms. Available screen bounds can constrain
these sizes. Windows display scaling and Mac display scaling need not produce the
same physical size on different monitors. Existing Windows toolbar density handling
continues to adapt its labels and keycaps within the selected width.
The running default-output app was left open; its executable initially blocked a
build to that directory. The subsequent x64 output rebuilt successfully and passed
the native tests. Restart into that rebuilt app to see the source changes.

## Code Health and behavior preservation

The authenticated CodeScene CLI measured OverlayViewModel.cs at **6.30 before** and
**9.68 after**. Commands, presentation, shortcuts and transcript timing are separated
into four partial files, each scoring **10**; MeetingActionChip also scores **10**.
The root retains one existing primitive-obsession finding. AppIcon improves from
9.66 to 9.68. FormattedResponseText remains 7.76, CategoryBadge is 9.58, and the
OverlayWindow is 2.81 after the final safeguard cleanup, with substantial existing
debt. Pause-chip appearance, panel-layer corners and transcript-toggle colors have
focused helpers; their styling order is preserved.

All 151 original field/property initializers remain in their original order.
The constructor, event subscriptions and disposal remain unchanged. The Roslyn
comparison verifies 514 untouched members, five extracted handler effects, command
captures, two split guards, seven preference-notification groups and the unchanged
accepted-caption visibility predicate. Only unused detector/provider arguments were
removed from that predicate. Audio capture, provider routing and native bindings
were not changed by this task.

CodeScene MCP review/score/safeguard requests were attempted but its configured
token is invalid or expired; installation verification confirms the API returns
401 while CLI connectivity succeeds. CLI OAuth works. The equivalent CLI
`delta --git-hook` passes against an isolated repository containing exact starting
snapshots and this task's changes. It does not certify unrelated changes already in
the working copy. No rules or thresholds were changed. At commit preparation,
the full staged CLI safeguard against HEAD also passes. The overlay presentation
tests were split by behavior to restore their original 9.38 score, preserving all
assertions. Only overlay-related files are staged; the unrelated Rust
test-environment change remains outside this commit.
Shell scripts are unsupported by this CodeScene version; the STT script is checked
by Bash syntax validation and by running its gates.

## Verification and limits

| Check | Result |
| --- | --- |
| WinUI Release x64 build and native tests | 853 passed, 1 explicit-window capture test skipped |
| Windows policy suite using optimized Windows native DLL | 604 passed after splitting presentation tests (previous run: 598) |
| Windows managed recovery suite | 14 passed |
| Rust STT tests | 815 unit, 2 integration, 10 context probes, 1 benchmark test passed |
| Optimized neural cold-start regression | Passed |
| Roslyn member/initializer equivalence checks | Passed |
| Task-scoped and full staged CLI Code Health safeguards | Passed, exit 0 |
| Whitespace checks | Passed |

The shared caption fixture covers accepted words, stopped listening, pending history,
final handoff, unrelated finals and whitespace. Windows exercises its actual
LiveTranscriptLane and visibility predicate. Additional tests cover detector/provider
flags, separate identical replies, preserving the other lane on finalization, answer
history, shortcut slots, chip dimensions and search update behavior. A Swift test
uses the same fixture with the actual Mac caption presentation rule; it is added
but was not executed on Windows.

The native layout preview was inspected interactively: requested toolbar icons are
absent, refine icons and labels render, duplicated heading/question are absent,
Ctrl+F opens/focuses search, and typing `idempotent` immediately filters two sample
transcript lines to one while focus stays in the search field. Search closes back
to the folded transcript. No meeting capture or paid AI action was started.

`scripts/verify-stt.sh` previously selected a Linux .so on every non-Mac host. It
now selects meeting_flow_core.dll on MINGW/MSYS/CYGWIN, preserves the Mac/Linux
branches, and the complete script passes under Git Bash with the optimized DLL.
An earlier retry encountered damaged compiler artifacts after the disk-full
incident; subsequent Rust rebuilds and the full gate pass supersede that retry.

Provider recordings/replays: not performed. Physical audio-device verification:
not performed. Mac runtime, screenshot comparison and Swift execution: unavailable
on this Windows host. Source/shared-fixture parity and a Windows preview do not
prove pixel-identical rendering or universal recognition accuracy.

Evidence is under ignored out/: overlay-visual-health-final.json,
viewmodel-health-final.json, viewmodel-equivalence-final.log,
overlay-visual-native-final.log, overlay-width-native-final.log,
overlay-visual-policy-final.log, viewmodel-recovery-tests.log,
overlay-parity-stt-fixed.log, overlay-combined-safeguard-final.log and
overlay-parity-graph-final.log. Commit verification adds overlay-contract-health-final.json,
overlay-commit-window-health.json, overlay-staged-safeguard.log,
overlay-commit-policy-final.log, overlay-commit-native-final.log,
overlay-commit-stt-final.log and overlay-commit-graph-final.log.
Graph refresh uses AST extraction without clustering;
existing Swift parser limitations are reported rather than treated as full extraction.
