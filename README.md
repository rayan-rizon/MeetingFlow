# Meeting Flow — macOS Interview Assistance Application

> **⚠️ Ethical Notice:** This tool is intended strictly for legal practice sessions, mock interviews, and study purposes. Users are responsible for ensuring their use complies with the policies of any platform, employer, or institution involved.

---

## Overview

Meeting Flow is a powerful, real-time AI assistant designed specifically for interviews. It transcribes conversations from multiple sources (microphone, system audio from Zoom/Meet/Teams) and provides contextual AI-generated hints and suggestions to help you perform your best.

## Key Capabilities

| Feature | Details |
|---|---|
| Speech-to-Text | Whisper (local) or Google Speech-to-Text, <200ms latency |
| AI Response Engine | Gemini 1.5 Pro with conversation context |
| Overlay UI | Invisible, hotkey-activated floating panel |
| Audio Pipeline | Core Audio APIs with noise cancellation |
| Latency Target | <500ms end-to-end response |
| Platforms Targeted | macOS 13+ (Ventura), x86_64 + Apple Silicon (Universal Binary) |

---

## Documentation Index

| Document | Description |
|---|---|
| [Architecture](docs/01-architecture.md) | System design, component interaction, data flow |
| [API Integration](docs/02-api-integration.md) | Gemini API, Speech-to-Text, rate limiting, error handling |
| [Security](docs/03-security.md) | Encryption, Keychain, anti-detection, privacy |
| [Performance](docs/04-performance.md) | Benchmarks, caching, GPU acceleration, optimization |
| [Cost Analysis](docs/05-cost-analysis.md) | API usage projections, pricing tiers, scaling scenarios |
| [Testing](docs/06-testing.md) | Unit, integration, stealth validation frameworks |
| [Deployment](docs/07-deployment.md) | Code signing, notarization, distribution, auto-update |
| [Platform Migration](docs/08-platform-migration.md) | Chrome extension, web app, Windows port guides |
| [Development Phases](docs/09-development-phases.md) | Phased roadmap with milestones and deliverables |

---

## Tech Stack

```
├── Swift / SwiftUI          — Native macOS UI & system integration
├── Core Audio               — Real-time audio capture pipeline
├── Whisper.cpp (C++ FFI)   — On-device speech recognition
├── Gemini API (REST/WS)    — AI response generation
├── SQLite (encrypted)       — Local caching & conversation logs
├── macOS Keychain Services  — Secure API key storage
└── WebSocket (URLSession)   — Low-latency API communication
```

---

## Quick Start (Development)

```bash
# Prerequisites
xcode-select --install
brew install cmake ffmpeg

# Clone & setup
git clone <repo-url> MeetingFlow
cd MeetingFlow

# Install Swift Package dependencies
swift package resolve

# Build (Debug)
swift build

# Run
./.build/debug/MeetingFlow
```

---

## Development Phases Summary

| Phase | Focus | Timeline |
|---|---|---|
| 1 | Core macOS app + Gemini + Speech | 6–8 weeks |
| 2 | Video platform integrations + Stealth UI | 4–6 weeks |
| 3 | Advanced features (ranking, multilingual) | 4 weeks |
| 4 | Performance optimization | 3 weeks |
| 5 | Security hardening + anti-detection | 3–4 weeks |

---

## License

Proprietary. All rights reserved.
# Interview-Ai-Glob
# Interview-Ai-Glob
