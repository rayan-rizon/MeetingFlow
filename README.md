# Meeting Flow

Meeting Flow is a desktop interview-assistance application with native macOS and Windows clients. This repository is aimed at contributors and maintainers working on the current codebase, not a product roadmap or marketing site.

> Intended use is limited to lawful practice, mock interviews, and study scenarios. Users are responsible for complying with the rules of any platform, employer, or institution involved.

## Current Product Shape

- macOS app built with Swift, AppKit, and SwiftUI.
- Windows app built with .NET 10 and WinUI 3 (with a WPF fallback), utilizing MVVM-style architecture.
- Shared Rust core exposed through generated Swift and C# bindings.
- Hybrid speech pipeline combining local transcription and cloud transcription.
- Supabase-backed authentication, subscription state, and AI proxy access.
- LAN-based Mobile Sync that mirrors hints to a phone browser through a local companion server.

## Maintained Docs

- [Architecture](docs/01-architecture.md)
- [Runtime Flows](docs/02-runtime-flows.md)
- [Security and Privacy](docs/03-security-and-privacy.md)
- [Development Workflow](docs/04-development-workflow.md)
- [Release Readiness](docs/05-release-readiness.md)
- [Testing and QA](docs/06-testing-and-qa.md)
- [Build and test Windows from macOS](docs/remote-windows-from-macos.md)
- [macOS ↔ Windows parity audit](docs/2026-08-26-macos-windows-parity.md) — shared logic, native boundaries, and current host gates

`docs/` holds the live decision records and the current cross-platform parity audit;
`docs/archive/` holds point-in-time analyses and designs whose work has shipped.

## Repository Layout

```text
Sources/MeetingFlow/           macOS app code
Tests/MeetingFlowTests/        macOS Swift test suite
windows/MeetingFlow.WinUI/     Windows WinUI 3 app (Primary)
windows/MeetingFlow.Windows/   Windows WPF app (Fallback)
windows/MeetingFlow.Tests/     Windows test project
windows/MeetingFlow.Core/      Shared Windows-side support library
shared/crates/core/            Rust shared core
shared/bindings/               Generated Swift and C# bindings
supabase/                      Migrations and edge functions
scripts/qa-eval/               Model-agnostic QA harness (see docs/06)
scripts/                       Benchmarks and dev helpers
assets/                        Brand masters and UI screenshots
docs/                          Maintained contributor documentation
web/                           Primary Next.js web app served on port 3000
```

## Web Front End

- `web/` is the canonical web app. Use this for the landing page, auth, pricing, billing, dashboard, SEO, and app routes.

## Platform Requirements

### macOS

- macOS 14 runtime target
- Xcode Command Line Tools
- Swift 5.9+ / SwiftPM

### Windows

- Windows 10/11
- .NET 10 SDK
- Visual Studio 2022 with Windows App SDK / WinUI 3 workloads

## Common Contributor Tasks

### macOS

```bash
make help
make run
make test          # whole Swift suite, ~10s
make test-probes   # context QA probes
make test-core     # shared Rust core
make whisper-model
```

Notes:

- `make run` builds a `.app` bundle and launches it.
- `make bundle` is the safer choice when you want to preserve macOS permission prompts across rebuilds.
- `make whisper-model` downloads the bundled local Whisper model if it is missing.
- Suites that call a live AI provider skip themselves unless `RUN_LIVE_API_TESTS=1`.

### Windows

```powershell
dotnet build windows/MeetingFlow.sln
# WinUI 3 Specific Build (Multi-arch)
dotnet build windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj -r win-x64
dotnet build windows/MeetingFlow.WinUI/MeetingFlow.WinUI.csproj -r win-arm64
# Run Tests
dotnet test windows/MeetingFlow.Tests/MeetingFlow.Tests.csproj
```

Notes:

- The old `run.bat` path referenced by earlier docs does not exist in this repository.
- For interactive Windows development, open `windows/MeetingFlow.sln` in Visual Studio or run the WinUI project directly from your normal .NET tooling.
- WinUI is the primary target. WPF remains as a fallback.
- **CI Build Verification**: When setting up CI/CD pipelines (e.g., GitHub Actions), ensure the Windows runner has the .NET 10 SDK installed. The WinUI project uses runtime identifiers (`win-x64;win-arm64`) and can be published as a self-contained or framework-dependent MSIX/unpackaged app.

## Working Assumptions

- Authenticated AI and subscription flows depend on the configured Supabase project and network access.
- Some runtime behavior is platform-specific even where the repo also contains shared Rust abstractions.
- Prompt text is split across copies: the user prompt is built in Rust, the macOS system instruction in Swift. The [parity audit](docs/2026-08-26-macos-windows-parity.md) and [Testing and QA](docs/06-testing-and-qa.md) explain which copy is authoritative and how the goldens enforce it.
