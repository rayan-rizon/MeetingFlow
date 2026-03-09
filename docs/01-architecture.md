# System Architecture — Meeting Flow

## Overview

Meeting Flow is built on a **modular client-server style architecture** running native desktop clients on macOS and Windows, interfacing with a centralized **Supabase cloud backend**. Each desktop component operates as an independent module communicating via internal message buses or WebSockets, ensuring loose coupling and testability while leveraging the cloud for authentication, payments, and AI capabilities.

---

## High-Level Architecture Diagram

```
┌──────────────────────────────────────────────────────────────────────────┐
│                      Native Client (macOS / Windows)                     │
│                                                                          │
│  ┌──────────────┐    ┌───────────────┐    ┌──────────────────────────┐   │
│  │ Audio Capture│───▶│ Audio Resampler───▶│      OpenAI Proxy        │   │
│  │(Core Audio / │    │   (Format)    │    │ (via Supabase Edge Func) │   │
│  │   WASAPI)    │    └───────────────┘    └──────────┬───────────────┘   │
│  └──────────────┘                                    │                   │
│                                                      ▼                   │
│  ┌──────────────┐    ┌───────────────┐    ┌──────────────────────────┐   │
│  │  UI Overlay  │◀───│ Response Mgr  │◀───│   AI Processing Module   │   │
│  │(SwiftUI/WPF) │    │(Ranker+Cache) │    │  (Gemini API Client)     │   │
│  └──────────────┘    └───────────────┘    └──────────────────────────┘   │
│                                                                          │
│  ┌──────────────────────────────────────────────────────────────────┐    │
│  │                    Infrastructure Layer                          │    │
│  │  Keychain/DPAPI │ SQLite Cache │ Auth (Supabase) │ EventBus      │    │
│  └──────────────────────────────────────────────────────────────────┘    │
└──────────────────────────────────────────────────────────────────────────┘
                                    │
                              External APIs
                    ┌───────────────┼───────────────┐
                    ▼               ▼               ▼
             Gemini 1.5 Pro     Supabase      OpenAI (via proxy)
```

---

## Core Modules

### 1. Audio Capture Module

**Technology:** Core Audio (`AVAudioEngine`) on macOS / WASAPI (`NAudio`) on Windows.
**Responsibilities:**
- Tap system audio AND microphone simultaneously
- Export raw PCM frames at 16kHz/16-bit for STT engine
- Isolate audio stream to prevent feedback loops

**Audio Pipeline Flow:**
```
Microphone + System Audio
       │
  Hardware API (CoreAudio / WASAPI)
       │
  Noise Gate → Chunked PCM Buffer
       │
  STT Engine API Request
```

---

### 2. Speech-to-Text Engine (`OpenAITranscriptionService`)

**Cloud Transcription:** `gpt-4o-mini-transcribe` via Supabase Edge Function (`ai-proxy`)

The application transcodes audio into a fast, compressed WAV format and streams it to a secure edge function, which then handles communication with OpenAI.

**Configuration & Payload:**
- Audio format: 16-bit PCM, 16kHz, mono.
- Headers: `x-model`, `x-request-type`, `Bearer` JWT Token for authentication.
- Limits: Clips to a rolling 240,000 samples to keep API payloads optimal.

---

### 3. Context Tracker (`ConversationContextManager`)

Maintains a rolling **conversation history** window passed to Gemini to ensure context-aware responses.

**Question Categories (auto-detected via regex + classifier):**
- `behavioral` — "Tell me about a time when…"
- `technical` — "How does X work?", "Implement Y"
- `situational` — "What would you do if…"
- `competency` — "What are your strengths/weaknesses?"
- `roleplay` — Scenario-based prompts
- `unknown` — Fallback

---

### 4. AI Processing Module (`GeminiAPIClient`)

**Model:** `gemini-1.5-pro-latest` (primary), `gemini-1.5-flash` (fast mode)  
**Transport:** HTTPS REST + WebSocket streaming (via Server-Sent Events)

**Response Generation Pipeline:**
```
Question Detected
       │
  Build System Prompt (role + context + format rules)
       │
  Inject Conversation History (last N turns)
       │
  Gemini API Request (streaming, REST)
       │
  Stream → UI Update
```

---

### 5. Response Manager & UI Overlay

Handles the display of responses (macOS SwiftUI `NSPanel` floating window, Windows `Window` AllowsTransparency overlay).
Both are designed to be stealthy, floating above the screen and auto-dismissing after displaying the AI context.

---

## User Data & Subscription Architecture

```
┌─────────────────────────────────┐
│     Supabase Authentication     │ ← User emails, passwords, OAuth
├─────────────────────────────────┤
│     Postgres Database           │ ← User Profiles, Plan Definitions
├─────────────────────────────────┤
│     Edge Functions (Deno)       │ ← Stripe Webhook, proxy routes
└─────────────────────────────────┘
```

**Workflow:**
- App requests user login via email/pwd. Supabase returns JWT.
- Subscription limits are managed via `users_metadata` / server-side validations.
- Billing is handled by Stripe. A Supabase webhook Edge Function processes Stripe events to maintain user tier assignments.

---

## Data Storage Strategy

**Client-Side:**  
- **macOS:** Keychain for secure tokens (Supabase API keys/JWTs).
- **Windows:** DPAPI (Windows Credential Manager) for secure tokens.
- **Cache:** Local SQLite caches for short-term response storage.

**Server-Side (Supabase):**  
- Managed securely under Postgres RLS (Row Level Security).
- Only the authenticated user can read/write their own metadata or usage history.

---

## Cross-Platform Layer Strategy

The core business logic is isolated and implemented natively using platform-specific technologies while strictly following the same architecture, structure, and variable naming conventions.

```
┌─────────────────────────────────┐
│     Platform Layer (macOS/Win)  │ ← Audio capture (CoreAudio/NAudio), UI (SwiftUI/WPF)
├─────────────────────────────────┤
│     Infrastructure Layer        │ ← Networking (URLSession/HttpClient), Keychain/DPAPI
├─────────────────────────────────┤
│     Domain / Use Case Layer     │ ← STT Proxy Calls, Models, Context
└─────────────────────────────────┘
```
