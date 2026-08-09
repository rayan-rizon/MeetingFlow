# Development Workflow

## Prerequisites

- macOS 14+, Swift 5.9+, Xcode Command Line Tools
- Rust toolchain for `shared/`
- Node.js 22+ for `web/` and current Supabase tooling
- Supabase CLI
- .NET 10 SDK on Windows for WinUI/WPF verification

## Deterministic checks

```bash
swift build
swift test --filter STTHardeningTests
swift test --skip 'ModelLatencyBenchmarkTests|SmokeTest|RoleSpecificResponseTests|SettingsImpactTests|ContextRelevanceTests|ComprehensiveAIEvaluationTests|AllModelsQualityTests|NaturalnessValidationTests'
cargo test --manifest-path shared/Cargo.toml
cd web && npm ci && npm run lint && npm run build
```

Live model tests require explicit test credentials and are not part of deterministic CI. For a direct OpenRouter smoke benchmark:

```bash
OPENROUTER_API_KEY=... node scripts/benchmark-openrouter.mjs
```

The script never prints the key. Do not save the key in the repository.

## Cross-platform rule

Business decisions belong in `shared/crates/core` first. Native audio capture, UI, OS permissions, and async transport orchestration remain platform-specific. When native parity code changes, update `PARITY.md` and add matching Swift and C# tests.

## Database and function changes

Create migrations with `supabase migration new <name>`. Validate locally or on staging before production. A migration file, local function edit, build, commit, and deployed function are separate states; report them separately.

## Release artifacts

- `make bundle-release` creates `.build/release/MeetingFlow.app` and validates its local signature.
- A distributable build still requires an Apple Developer ID Application identity, hardened-runtime verification, archive packaging, notarization, stapling, and Gatekeeper assessment.
- Windows release requires building and testing both `win-x64` and `win-arm64` on a Windows runner.
