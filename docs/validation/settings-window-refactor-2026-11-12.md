# Settings window refactor - 12 November 2026

Follow-up: the [overlay refactor verification](overlay-window-refactor-2026-11-12.md)
records repair of the compiler cache and a complete serialized STT-script pass
against the working copy containing this Settings refactor. The debug/cache
failures described below remain the historical results of the earlier attempt.

## Target and result

`SettingsWindow.xaml.cs` now scores **9.29**, meeting the requested minimum of 9.
It was 4.18 before the first theme refactor and 5.03 at the start of this follow-up.
Its physical line count falls from **1,865 to 324**. The constructor and property
notification handler still have existing length/complexity findings; no threshold
was disabled or altered to meet the target.

Behavior is grouped into Billing, Profiles, Audio, Selections, Navigation,
Appearance, Account, SyncPresentation, Bindings and Initialization partials. Fields
stay in the main file in their original declaration order, including initializers.
All handler names and XAML bindings are retained. The palette/gradient helper from
the preceding change remains in Theme.

| New or modified C# file | Code Health |
| --- | --- |
| SettingsWindow.xaml.cs | 9.29 |
| SettingsWindow.Account.cs | 10.00 |
| SettingsWindow.Appearance.cs | 9.38 |
| SettingsWindow.Audio.cs | 9.09 |
| SettingsWindow.Billing.cs | 9.05 |
| SettingsWindow.Bindings.cs | 10.00 |
| SettingsWindow.Initialization.cs | 10.00 |
| SettingsWindow.Navigation.cs | 9.45 |
| SettingsWindow.Profiles.cs | 9.09 |
| SettingsWindow.Selections.cs | 9.68 |
| SettingsWindow.SyncPresentation.cs | 9.68 |
| SettingsWindow.Theme.cs | 10.00 |
| SettingsTabSwitchTests.cs | 10.00 |

The pre-existing Shortcuts and SyncCard partials were not edited; they retain their
existing 7.41 and 8.67 scores. This change does not claim all Settings-related code
is above 9.

## Preservation checks

Roslyn verifies that **125 of the original 131 members are token-identical** after
moving them, and all field declarations remain in their original order. The six
changed members are the constructor, combo selection, two routing handlers, the
microphone format predicate and resume application. Additional expansion checks
confirm constructor event-registration order, identical RMS calculation after
inlining the format predicate, and identical resume comparison/assignment order.
Routing guards preserve their short-circuit order. Combo selection retains the
original null/empty guards, case-insensitive exact-before-prefix rules, prefix
null handling, and ordered first-match loop. Billing code, destructive-action
confirmation, subscriptions, disposal and capture callbacks remain token-identical.

The tab-switch source contracts now read all Settings partials instead of assuming
the handlers are in one file. Their original assertions remain. XAML, Mac source,
native bindings and Rust source are unchanged by this follow-up.

## Fresh verification

| Check | Result |
| --- | --- |
| WinUI Release x64 build and native tests, isolated output | 875 passed, 1 capture test skipped, 0 failures |
| Windows policy suite, actual optimized Rust DLL | 750 passed, 0 skipped, 0 failures |
| Windows managed recovery | 14 passed, 0 failures |
| Full Rust Release suite | 920 unit, 2 integration, 10 context probes, 1 benchmark test passed |
| Optimized neural cold-start test | Passed as part of the full Release suite |
| Roslyn preservation and syntax checks | Passed |
| Whitespace | Passed |
| Graph refresh, without clustering | Completed; existing Swift/Cargo parser warnings remain |

`bash scripts/verify-stt.sh` was attempted twice. The debug build first exhausted
disk space, then failed on missing/corrupt cached rlib artifacts. It is **not** a
passing script run. `cargo test --release --locked --manifest-path shared/Cargo.toml`
subsequently passed the full Rust suite using optimized artifacts, and policy and
recovery suites passed separately. These are reported independently of the failed
debug script. No provider replay or physical-device test was performed.

CodeScene CLI OAuth works. MCP review, score and safeguard requests still fail
because the MCP token is expired/invalid. The ordinary full CLI delta flags
inherited findings as new when unchanged methods move into new files. A separate
comparison repository places the exact original member bodies at their new file
locations before comparing the actual refinements; **that relocation-aware
`delta --git-hook` passes (exit 0)**. The original full-delta warnings are retained,
and an unconditional whole-workspace safeguard pass is not claimed.

Existing Mac settings geometry/navigation contracts pass in the policy suite.
Source checks preserve the current Windows behavior and existing parity choices;
Mac runtime/visual parity and interactive device acceptance were not verified on
this Windows host. No universal feature-correctness claim is made.

Evidence is retained in ignored `out/settings-full-health-final.json`,
`settings-full-equivalence.log`, `settings-full-native-tests.log`,
`settings-full-policy-tests.log`, `settings-full-recovery-tests.log`,
`settings-full-rust-release.log`, `settings-full-stt.log`,
`settings-full-stt-retry.log`, `settings-full-safeguard.log`,
`settings-relocation-safeguard.log` and `settings-full-graph.log`.
