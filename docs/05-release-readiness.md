# Release Readiness

## 2026-08-31 release audit decision

**Not ready for public release.** The local web and macOS release candidates
build successfully, and the confirmed source-level security defects found in
this audit have local remediations. The release remains blocked until every
item in **Required before release** is evidenced in its owning environment.

### Verified in this audit

- Web customer/admin data loaders fail closed on Supabase/RLS/RPC errors instead
  of rendering valid-looking empty or zero states.
- Web error boundaries and mutations keep provider details in server logs and
  return safe user-facing errors.
- Public SEO routes are indexable; authenticated/admin/auth/API routes remain
  excluded. Desktop and mobile public pages, redirects, robots, sitemap, and
  security headers were checked locally.
- Windows Google sign-in now uses a one-use PKCE code exchange, a per-attempt
  nonce, an exact callback URI, and captured-attempt completion checks. Direct
  bearer tokens from custom URIs are rejected.
- macOS sessions, indexes, and profiles use AES-GCM with a device-bound Keychain
  key. Windows sessions, profiles, and preferences use CurrentUser DPAPI; global
  preference files no longer serialize account profile mirrors.
- Legacy plaintext migration verifies protected destinations before deleting
  recovery sources, and the full-wipe path covers every account scope.
- Web lint, TypeScript, production build, and production dependency audit pass.
- The macOS unit suite passes 561 tests (52 explicitly skipped live/fixture
  tests), and the optimized application bundle builds successfully.
- Rust workspace tests and focused Edge Function tests pass. Live read-only
  Supabase inspection found no confirmed RLS/admin/billing authorization bypass.

### Required before release

- Build and test the Windows solution on the Windows release host, including
  PKCE callback/race cases, DPAPI migration/tamper cases, C# bindings, and the
  packaged application. Source review on macOS is not Windows runtime proof.
- Enable Supabase leaked-password protection and re-run the Auth security
  advisor. This changes production Auth configuration and requires explicit
  authorization.
- Test representative authenticated customer and administrator accounts in a
  browser and reconcile every displayed usage, billing, subscription, session,
  and role value with its live authoritative record.
- Run an authenticated success and negative-case probe against the currently
  deployed AI proxy. Historical version-40 logs contained post-provider 502s;
  the repository fix is present in version 41, but current authenticated success
  was not observed during this audit.
- Produce a Developer ID Application-signed archive, notarize it, staple the
  ticket, and pass Gatekeeper assessment. The current optimized bundle is an
  Apple Development build and is rejected for distribution.
- Complete the paid graded production-model QA and real Zoom/Meet/Teams meeting
  matrix, including permission denial, provider/network failure, headphones,
  speakers, overlapping speech, and non-English audio.

No deployment, production database migration, Auth configuration mutation,
notarization submission, commit, or push was performed by this audit.

## Meeting-helper baseline

A releasable meeting/interview helper should provide reliable capture-state visibility, speaker-attributed timestamps, editable/exportable transcripts, search, summaries, decisions, action items, follow-up suggestions, retention controls, consent guidance, and measurable latency/error telemetry. Accuracy must be reported separately for transcription, speaker attribution, and generated answers.

## Current release gate

- [x] Independent microphone and system-audio capture paths
- [x] Bounded cross-source speaker arbitration and late-final repair
- [x] Source-aware speculative response generation
- [x] Server-only OpenRouter integration with provider fallback
- [x] Repeatable live latency/constraint benchmark
- [x] macOS focused regression tests and release build
- [x] Live Mac UI checks for remote `SPEAKER`, mic-only `YOU`, unclipped transcript/answer layout, stop flow, and nonzero report duration
- [x] Shared Rust tests
- [x] Whole Swift suite runs unfiltered and green (`make test`)
- [x] Context QA probes green (`make test-probes`)
- [x] Prompt goldens agree across the Rust and Swift harnesses
- [x] Supabase migrations applied in production (verified 2026-08-26)
- [x] All edge functions deployed, including `admin-users` (2026-08-26)
- [x] Admin RPCs verified to reject non-admin callers
- [ ] Windows build/test on Windows with .NET 10
- [ ] C# bindings regenerated (`sync-rust-core.ps1`) so `ExtractLiveFacts` is callable
- [ ] Supabase leaked-password protection enabled
- [ ] Graded model QA run against the production model (`--model deepseek-v4-flash --repeat 3`)
- [ ] Signed Developer ID distribution artifact notarized and stapled — pipeline ready (`make release`, see [release-macos.md](release-macos.md)); blocked on the Developer ID certificate, notary profile and Sparkle key
- [ ] Real Zoom/Meet/Teams dual-speaker acceptance matrix completed

See [Testing and QA](06-testing-and-qa.md) for what each gate runs, and
[the latest QA findings](archive/2026-08-26-qa-findings.md) for the last full pass.

## Acceptance matrix

For each supported call app, test headphones and speakers, quiet and noisy rooms, local interruption during remote speech, short acknowledgements, non-English speech, network loss, provider failure, and permission denial. Record transcript word error rate, speaker-attribution error rate, end-of-turn latency, AI TTFT, empty-response rate, and correction/recovery rate.

Named diarization of multiple remote participants is a separate release capability. It requires a diarization provider, finalized speaker segments, participant identity mapping, and explicit consent/retention controls.
