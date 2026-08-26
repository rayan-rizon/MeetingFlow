# Development Workflow

## Prerequisites

- macOS 14+, Swift 5.9+, Xcode Command Line Tools
- Rust toolchain for `shared/`
- Node.js 22+ for `web/` and current Supabase tooling
- Supabase CLI
- .NET 10 SDK on Windows for WinUI/WPF verification

## Deterministic checks

```bash
make test          # whole Swift suite (~10s); live-API suites skip themselves
make test-probes   # context QA probes — recall, attribution, prompt budget
make test-core     # shared Rust core
make bundle        # build check
cd web && npm ci && npm run lint && npm run build
```

No `--skip` list is needed: suites that call a live provider gate themselves
behind `RUN_LIVE_API_TESTS=1`. See [Testing and QA](06-testing-and-qa.md) for the
three testing layers and the prompt-golden procedure.

Live model work needs a key in the environment — never in the repository:

```bash
export OPENROUTER_API_KEY=...
node scripts/qa-eval/run.mjs --model deepseek-v4-flash --repeat 3   # graded QA suite
node scripts/benchmark-openrouter.mjs                                # latency smoke
```

Neither script prints the key.

## Cross-platform rule

Business decisions belong in `shared/crates/core` first. Native audio capture, UI, OS permissions, and async transport orchestration remain platform-specific. When native parity code changes, update the [macOS ↔ Windows parity audit](2026-08-26-macos-windows-parity.md) and add matching Swift and C# tests.

## Database and function changes

Create migrations with `supabase migration new <name>`. Validate locally or on staging before production. A migration file, local function edit, build, commit, and deployed function are separate states; report them separately.

## Release artifacts

- `make bundle-release` creates `.build/release/MeetingFlow.app` and validates its local signature.
- A distributable build still requires an Apple Developer ID Application identity, hardened-runtime verification, archive packaging, notarization, stapling, and Gatekeeper assessment.
- Windows release requires building and testing both `win-x64` and `win-arm64` on a Windows runner.
