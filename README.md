# Meeting Flow — macOS & Windows Interview Assistance Application

> **⚠️ Ethical Notice:** This tool is intended strictly for legal practice sessions, mock interviews, and study purposes. Users are responsible for ensuring their use complies with the policies of any platform, employer, or institution involved.

---

## Overview

Meeting Flow is a powerful, real-time AI assistant designed specifically for interviews. It transcribes conversations from multiple sources (microphone, system audio from Zoom/Meet/Teams) using fast cloud-based OpenAI transcription and provides contextual AI-generated hints and suggestions to help you perform your best. It features a robust multi-platform structure backed by Supabase.

## Key Capabilities

| Feature | Description |
|---|---|
| Platforms | macOS 13+ (Native Swift), Windows 10/11 (.NET 8 WPF) |
| Transcription | OpenAI `gpt-4o-mini-transcribe` via Supabase Edge Function Proxy |
| Backend & Auth | Supabase (Authentication, Metadata, Subscriptions) |
| UI Overlay | Stealthy, customizable floating window overlay |

---

## Documentation Index

| Document | Description |
|---|---|
| [Architecture](docs/01-architecture.md) | System design, component interaction, cloud infrastructure |
| [API Integration](docs/02-api-integration.md) | Supabase auth, OpenAI proxies, Gemini API, error handling |
| [Security](docs/03-security.md) | Supabase JWTs, Keychain/DPAPI, anti-detection, privacy |
| [Performance](docs/04-performance.md) | Transcription latency, caching, optimization |
| [Cost Analysis](docs/05-cost-analysis.md) | API usage, OpenAI STT pricing, Supabase infra, subscription tiers |
| [Testing](docs/06-testing.md) | Unit, integration (Supabase/Edge Functions), stealth frameworks |
| [Deployment](docs/07-deployment.md) | macOS code signing/notarization, Windows MSIX packaging |
| [Platform Migration](docs/08-platform-migration.md) | Windows port (Completed), Chrome extension, web app guides |
| [Development Phases](docs/09-development-phases.md) | Updated roadmap with milestones and deliverables |
| [UI/UX Rules](docs/10-ui-ux-rules.md) | Design rules covering macOS and Windows UI/UX |

---

## Tech Stack

```
├── Backend / APIs        — Supabase Auth/DB, Edge Functions (OpenAI/Stripe), Gemini
├── macOS (Swift/SwiftUI) — Native macOS UI & system integration
├── Windows (C#/.NET 8)   — Native Windows WPF UI (MVVM)
├── Audio Capture         — Core Audio (macOS) / NAudio WASAPI (Windows)
└── AI Flow               — OpenAI STT Proxy -> Gemini Context / Prompts -> UI
```

---

## Quick Start (Development)

This project features native UI implementations for both macOS and Windows communicating with a common Supabase backend.

### 1. Prerequisites (All Platforms)
- A Supabase project set up.
- You need the corresponding URL and Anon Key set up in your local configuration.

### 2. macOS App (Native Swift)
```bash
# Prerequisites: Xcode Command Line Tools, Swift 5.9+
make help    # See all available commands
make run     # Build and launch .app bundle (Recommended)
```

### 3. Windows App (.NET 8 WPF)
```powershell
# Prerequisites: .NET 8 SDK, Visual Studio Build Tools
./run.bat    # Build and launch the Windows app
```

---

## Development Phases Summary

| Phase | Focus | Status |
|---|---|---|
| 1 | Core macOS app + Local STT | ✅ Completed |
| 2 | Cloud Infra (Supabase, OpenAI Transcription, Subscriptions) | ✅ Completed |
| 3 | Windows Platform Expansion (.NET 8 WPF) | ✅ Completed |
| 4 | Video platform integrations + Stealth UI adjustments | In Progress |
| 5 | Security hardening + Anti-detection | Planned |

---

## License

Proprietary. All rights reserved.
