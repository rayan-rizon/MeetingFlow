# Windows WinUI Parity Checklist

Use this checklist before declaring WinUI parity complete against macOS source behavior.

## 1. Build and Test Gate

Run on Windows machine:

```powershell
cd windows
./scripts/verify-winui-parity.ps1 -Configuration Release
```

Required:
- Solution build passes.
- All tests pass.
- Parity suites pass:
  - `WinUiParityTests`
  - `AdaptivePolicyParityTests`

## 2. Core Functional Parity

Verify manually in WinUI build:
- Authentication flow works (sign-in, restore session, sign-out).
- Overlay starts/stops session correctly.
- Live transcription appears and updates smoothly.
- AI response streaming appears token-by-token.
- Prompt history and category behavior are correct for follow-up turns.
- Adaptive response length behavior matches profile settings.
- Settings persist after app restart.

## 3. Interaction and UX Parity

Verify:
- Overlay compact/expanded transitions.
- Transcript actions: search, copy, clear, undo.
- Hotkeys trigger intended actions.
- Stealth behavior for capture-sensitive scenarios.
- Follow-up suggestions appear for eligible turns.
- Theme switches (dark/light) update all surfaces.

## 4. Performance Gate

Target checks:
- Startup is stable and consistent.
- No major UI stutter during transcription/streaming.
- Memory does not continuously climb in 30+ minute sessions.
- No crashes during repeated start/stop cycles.

## 5. Release Readiness

Before release ring rollout:
- Windows CI workflow uses current project names (`MeetingFlow.*`).
- WPF fallback remains buildable.
- WinUI parity suites are included in regular CI test runs.
- Manual QA sign-off completed for Windows 10 and Windows 11.

## 6. Notes

This repository currently requires validation on an actual Windows environment for full build/test execution.
On non-Windows development machines, use code diagnostics plus CI to validate parity changes.
