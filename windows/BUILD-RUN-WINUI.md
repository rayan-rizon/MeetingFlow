# How to Build and Run MeetingFlow WinUI 3 (Windows)

## Prerequisites
- Windows 10 (build 19041) or Windows 11
- .NET 10 SDK ([download](https://dotnet.microsoft.com/download))
- Visual Studio 2022 (recommended for debugging)

## Build Steps

Open PowerShell in the repository root and run:

```powershell
./windows/scripts/sync-rust-core.ps1
```

Then build:

```
dotnet build windows/MeetingFlow.sln
```

Or for Release configuration:

```
dotnet build windows/MeetingFlow.sln --configuration Release
```

## Run the App

### Build and launch the current executable

```powershell
./windows/scripts/run-winui.ps1
```

The script defaults to Release, builds the current project, restarts the running MeetingFlow process, and launches the exact output. Save any ongoing meeting before restarting.

To launch an already built app:

```powershell
./windows/scripts/run-winui.ps1 -NoBuild
```

To inspect all onboarding screens without changing the saved profile or onboarding completion, use:

```powershell
./windows/scripts/run-winui.ps1 -NoBuild -Onboarding -ReviewUI
```

`-ReviewUI` is a process-local development option. It makes the overlay targetable by screenshot tools and does not change saved Stealth Mode preferences. Use the normal launch for meetings.

The current default output is `windows/MeetingFlow.WinUI/bin/Release/net10.0-windows10.0.19041.0/MeetingFlow.WinUI.exe`. A `win-x64` subfolder can contain an older build; do not select it solely because it exists.

## Verify with Parity Tests

To verify the build and run parity tests:

```powershell
./windows/scripts/verify-winui-parity.ps1 -Configuration Release
```

## Open in Visual Studio

1. Open `windows/MeetingFlow.sln` in Visual Studio 2022
2. Set `MeetingFlow.WinUI` as the startup project
3. Press F5 to build and run

## Project Structure
- Startup: `windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj`
- Shared core: `windows/MeetingFlow.Core/MeetingFlow.Core.csproj`
- Tests: `windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj`

---

For more, see `docs/04-development-workflow.md` and `docs/2026-08-26-macos-windows-parity.md`.


## Portable policy checks (macOS/Linux)

With .NET 10, Rust, and a release core built for the current machine:

```sh
cargo build --release --manifest-path shared/Cargo.toml -p meeting-flow-core
MEETING_FLOW_CORE_LIBRARY="$PWD/shared/target/release/libmeeting_flow_core.dylib" \
  dotnet test windows/MeetingFlow.PolicyTests/MeetingFlow.PolicyTests.csproj -c Release
```

On Linux use `libmeeting_flow_core.so`. This suite links production transcript, capture-session, and action-limit policies, validates overlay visibility bindings, and invokes shared coaching/language policy through the generated FFI. It does not load WinUI or replace Windows build/runtime checks.

The Windows verification script checks every native command exit code. Keep its Rust synchronization enabled after shared-core changes; generated C# and the native DLL must come from the same source revision. See the current section of the parity ledger for the remaining device, UI, provider, and release gates.
