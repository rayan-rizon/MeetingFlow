# App health, overlay search and stealth verification — 2026-11-12

## Changes

`windows/MeetingFlow.WinUI/App.cs`: CodeScene **5.56 → 10**, **1,625 → 86 lines**.
Moved lifecycle responsibilities into 14 partial files. Every App partial scores
at least **9.07**; Composition and Stealth score **10** after simplifying extracted
helpers. No CodeScene rules or thresholds changed.

Roslyn verification checks all **90 original members**: token-identical after
expanding the extracted helpers and joining the two disjoint settings-tab maps.
All original field declarations, initializers and their order are unchanged.
This includes URL callback validation, cancellation behavior and asynchronous
subscription refresh timing. Evidence: `out/app-structure` verification command.

Overlay transcript search now registers Ctrl+F only in `--ui-review` mode,
following the user's explicit preview/debug-only choice. Normal overlay toolbar
search stays absent. History/meeting search is unchanged. Mac source retains
`debugTranscriptSearch` and internal transcript search support; this work does
not claim Mac runtime or pixel parity.

Stealth sweeps now include pre-created hidden popup hosts. Overlay flyout
Opening/Opened events sweep synchronously; toolbar ShowAt is bracketed by
sweeps. The 250 ms timer remains a fallback for other framework windows.
Protection removed on disabling stealth applies only to HWNDs changed by the
sweeper; previously protected HWNDs retain their affinity.

An explicit `--ui-review --preview-layout --verify-stealth-popovers` probe
opens the real WinUI settings, profile, capture-options and quick-settings
flyouts with the fallback timer disabled. It records owned native HWND display
affinity, restores process-local policy, writes an optional JSON result and exits.
It never changes saved stealth preferences. Native diagnostics and probe files
score 10.

## Dead-code audit

Removed two unused overlay fields (`_resizeStartPointer`,
`_liveScreenKeycapFits`), the uncalled `MeasureBarOnlyWidth`, and an orphan comment.
Removed ConversationContextManager's never-read `_cachedHistorySection`, its
null-only invalidator, seven no-op calls and three null writes. The real system
prompt cache and historical summary remain. Its Code Health stays **7.66**;
that service was not broadly refactored as part of this cleanup.

Retained the hidden TranscriptSearchBar XAML references: they have a documented
XBF loading workaround. Retained App.StopMeeting, response-complete handling
and question counters because production shutdown/tray behavior uses them.
This is a scoped audit, not a claim that the entire repository has no dead code.
The Rust build still reports pre-existing unused-code warnings.

## Fresh verification

- Release WinUI app and native tests built in an isolated temporary OutDir,
  leaving the user's running standard-build process untouched.
- `dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj
  --configuration Release -p:Platform=x64 -p:OutDir=<review output>` with
  `MEETING_FLOW_CORE_LIBRARY` and `MEETINGFLOW_CAPTURE_TESTS=1`:
  **878 passed, 0 failed, 0 skipped** (`out/app-verified-native.log`).
- Policy tests: **750 passed**. Recovery tests: **14 passed**.
- `RUST_TEST_THREADS=1 bash scripts/verify-stt.sh`: **passed**
  (`out/app-verified-stt.log`). Rust: **919 unit tests, 2 integrations,
  10 context probes, 1 benchmark**, plus optimized neural-startup check.
  STT evidence directory: `out/stt-validation/20261111T202101Z`.
- Native hidden-popup regression was first verified RED (expected affinity17,
  actual0), then GREEN after the fix; both stealth regression tests pass.
  Logs: `out/stealth-regression-red.log`, `stealth-regression-green.log`.
- Final rebuilt executable launched and completed the native popup probe:
  **4/4 passed**, each real `Microsoft.UI.Content.PopupWindowSiteBridge` and
  visible overlay HWND reported **0x11** while open, with timer disabled.
  Evidence: `out/app-verified-stealth-probe.json`.
- An additional ordinary preview launch exposed no targetable window to Sky;
  it was stopped by its recorded task PID. The successful native probe above
  is the final runtime evidence, not a claim of a fresh visual interaction pass.
- Physical microphone/system-audio device acceptance and live-provider replays
  were not performed. Native graphics capture testing passed. HWND flags do not
  constitute frame-by-frame acceptance in every screen-sharing application.
- `git diff --check`: passed. Source graph updated with AST-only graphify;
  graphify reports parser limitations in 32 files and no nodes for Cargo.toml.

## CodeScene safeguard boundary

CodeScene CLI OAuth works; final review evidence is
`out/app-verified-health.json`. MCP review, score and safeguard were retried but
still reject the configured expired/invalid token. No credentials were changed.

Ordinary whole-workspace `delta --git-hook` exits1 because it treats inherited
findings moved to new partials as newly introduced, and includes the earlier
uncommitted Settings/Overlay work (`out/app-workspace-safeguard.log`).

A separate comparison repository places the exact original App members at their
final file locations, retaining original bodies before refinements. It includes
the prior overlay state and original service sources, then applies this task's
actual changes. Its **`delta --git-hook` passes, exit0**
(`out/app-relocation-safeguard.log`). This separates relocation from introduced
regressions without staging or committing the user's working tree. Earlier
Settings and Overlay relocation gates are documented in their validation reports.

Changes remain uncommitted.
