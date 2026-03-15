# Meeting Flow

Meeting Flow is a desktop interview-assistance application with native macOS and Windows clients. This repository is aimed at contributors and maintainers working on the current codebase, not a product roadmap or marketing site.

> Intended use is limited to lawful practice, mock interviews, and study scenarios. Users are responsible for complying with the rules of any platform, employer, or institution involved.

## Current Product Shape

- macOS app built with Swift, AppKit, and SwiftUI.
- Windows app built with .NET 8, WPF, and MVVM-style services/view models.
- Shared Rust core exposed through generated Swift and C# bindings.
- Hybrid speech pipeline combining local transcription and cloud transcription.
- Supabase-backed authentication, subscription state, and AI proxy access.
- LAN-based Mobile Sync that mirrors hints to a phone browser through a local companion server.

## Maintained Docs

- [Architecture](docs/01-architecture.md)
- [Runtime Flows](docs/02-runtime-flows.md)
- [Security and Privacy](docs/03-security-and-privacy.md)
- [Development Workflow](docs/04-development-workflow.md)

## Repository Layout

```text
Sources/MeetingFlow/           macOS app code
Tests/MeetingFlowTests/        macOS Swift test suite
windows/MeetingFlow.Windows/   Windows WPF app
windows/MeetingFlow.Tests/     Windows test project
windows/MeetingFlow.Core/      Shared Windows-side support library
shared/crates/core/            Rust shared core
shared/bindings/               Generated Swift and C# bindings
docs/                          Maintained contributor documentation
```

## Platform Requirements

### macOS

- macOS 14 runtime target
- Xcode Command Line Tools
- Swift 5.9+ / SwiftPM

### Windows

- Windows 10/11
- .NET 8 SDK
- Visual Studio 2022 or equivalent Windows build environment for WPF work

## Common Contributor Tasks

### macOS

```bash
make help
make run
make test
make whisper-model
```

Notes:

- `make run` builds a `.app` bundle and launches it.
- `make bundle` is the safer choice when you want to preserve macOS permission prompts across rebuilds.
- `make whisper-model` downloads the bundled local Whisper model if it is missing.

### Windows

```powershell
dotnet build windows/MeetingFlow.sln
dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj
```

Notes:

- The old `run.bat` path referenced by earlier docs does not exist in this repository.
- For interactive Windows development, open `windows/MeetingFlow.sln` in Visual Studio or run the WPF project directly from your normal .NET tooling.

## Working Assumptions

- Authenticated AI and subscription flows depend on the configured Supabase project and network access.
- Some runtime behavior is platform-specific even where the repo also contains shared Rust abstractions.
- `islands-dark/` is unrelated to the Meeting Flow app itself and is not part of the maintained app docs set.
