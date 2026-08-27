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

### Using .NET CLI (Recommended for Dev)

Open PowerShell in the repository root and run:

```powershell
dotnet run --project "windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj"
```

### From Build Output

After building, run:

```powershell
./windows/MeetingFlow.WinUI/bin/Debug/net10.0-windows10.0.19041.0/win-x64/MeetingFlow.WinUI.exe
```

Or for Release:

```powershell
./windows/MeetingFlow.WinUI/bin/Release/net10.0-windows10.0.19041.0/win-x64/MeetingFlow.WinUI.exe
```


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
