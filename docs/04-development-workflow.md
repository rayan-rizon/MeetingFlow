# Development Workflow

## Audience

This file is the contributor playbook for building, testing, and packaging the current repository state.

## Prerequisites

### macOS

- Xcode Command Line Tools
- Swift 5.9+
- macOS environment capable of building a macOS 14-targeted app

### Windows

- .NET 10 SDK
- Windows machine or equivalent environment for WPF builds
- Visual Studio 2022 recommended for interactive debugging

## macOS Commands

Run these from the repository root:

```bash
make help
make build
make bundle
make run
make test
make whisper-model
```

What they do:

- `make build` builds the debug binary with SwiftPM.
- `make bundle` wraps the binary in a `.app` bundle and applies signing if available.
- `make run` launches the bundled app.
- `make test` runs the Swift test suite with `swift test --parallel`.
- `make whisper-model` downloads the local Whisper model resource if needed.

Useful maintenance targets:

```bash
make bundle-fresh
make run-fresh
make reset-permissions
make clean
```

## Windows Commands

Run these from the repository root on Windows:

```powershell
dotnet build windows/MeetingFlow.sln
# Or build WinUI specifically
dotnet build windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj
dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj
```

Practical notes:

- `windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj` is the primary WinUI 3 app project.
- `windows/MeetingFlow.Windows/MeetingFlow.Windows.csproj` is the fallback WPF app project.
- `windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj` is the Windows test entrypoint.
- There is no maintained root-level `run.bat` launcher in this repository.

## Test Surface

### macOS

- Swift tests live in `Tests/MeetingFlowTests/`.
- Coverage is focused on service/domain behavior such as VAD, classification, caching, prompt handling, response policy, and STT hardening.

### Windows

- Windows tests live in `windows/MeetingFlow.Tests/`.
- Coverage includes service/integration-oriented checks for audio utilities, credentials, session lifecycle, and Whisper-related helpers.

## Packaging Status

### macOS

- The repository includes a working app-bundle packaging path in the Makefile.
- Codesigning is attempted with an `Apple Development` identity when available and otherwise falls back to ad-hoc signing.
- The entitlements file is part of the shipped build path.

### Windows

- The WinUI 3 and WPF projects build cleanly through the solution/project structure.
- The repository contains project metadata suitable for `dotnet build` and `dotnet test`.
- End-to-end release packaging automation is not maintained here as a first-class contributor workflow document; keep Windows packaging instructions close to the project/tooling actually in use when you add them.

## Documentation Maintenance Rules

- Keep docs aligned to code and checked-in tooling, not aspirational platform plans.
- Prefer exact commands that exist in the repo over generic instructions.
- If a flow depends on hosted infrastructure outside this repo, say that plainly rather than inventing missing setup scripts or deployment steps.
