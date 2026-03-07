# System Architecture — Meeting Flow macOS Application

## Overview

Meeting Flow is built on a **modular microservices-style architecture** running locally on macOS. Each component operates as an independent module communicating via internal message buses or WebSockets, ensuring loose coupling and testability.

---

## High-Level Architecture Diagram

```
┌──────────────────────────────────────────────────────────────────────────┐
│                          macOS Application Process                        │
│                                                                            │
│  ┌──────────────┐    ┌───────────────┐    ┌──────────────────────────┐   │
│  │ Audio Capture │───▶│  STT Engine   │───▶│  Context Tracker          │   │
│  │  (Core Audio) │    │ (Whisper.cpp) │    │  (Conversation History)   │   │
│  └──────────────┘    └───────────────┘    └──────────┬───────────────┘   │
│                                                        │                   │
│  ┌──────────────┐    ┌───────────────┐    ┌──────────▼───────────────┐   │
│  │  UI Overlay   │◀───│ Response Mgr  │◀───│  AI Processing Module     │   │
│  │  (SwiftUI)    │    │(Ranker+Cache) │    │  (Gemini API Client)      │   │
│  └──────────────┘    └───────────────┘    └──────────────────────────┘   │
│                                                                            │
│  ┌──────────────────────────────────────────────────────────────────┐    │
│  │                    Infrastructure Layer                             │    │
│  │  Keychain Services │ SQLite Cache │ WebSocket Manager │ EventBus  │    │
│  └──────────────────────────────────────────────────────────────────┘    │
└──────────────────────────────────────────────────────────────────────────┘
                                    │
                              External APIs
                    ┌───────────────┼───────────────┐
                    ▼               ▼               ▼
             Gemini 1.5 Pro   Google STT API   Whisper (local)
```

---

## Core Modules

### 1. Audio Capture Module (`AudioCaptureService`)

**Technology:** Core Audio (AVAudioEngine), AudioUnit  
**Responsibilities:**
- Tap system audio AND microphone simultaneously
- Apply real-time noise cancellation (AVAudioUnitEQ + custom DSP)
- Perform speaker diarization (distinguish interviewer vs. candidate voice)
- Export raw PCM frames at 16kHz/16-bit for STT engine
- Isolate audio stream to prevent feedback loops

**Key Components:**
```swift
class AudioCaptureService: ObservableObject {
    private var audioEngine: AVAudioEngine
    private var inputNode: AVAudioInputNode
    private var diarizationBuffer: CircularBuffer<Float>
    
    func startCapture(tapOutput: @escaping (AVAudioPCMBuffer) -> Void)
    func applyNoiseCancellation(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer
    func diarize(_ buffer: AVAudioPCMBuffer) -> SpeakerLabel
}
```

**Audio Pipeline Flow:**
```
Microphone Input
       │
  CoreAudio HAL
       │
  AVAudioEngine InputNode
       │
  Noise Gate → Noise Cancellation → High-Pass Filter (80Hz)
       │
  Speaker Diarization (LibresVoice / pyannote-style)
       │
  Chunked PCM Buffer (100ms chunks → rolling 3s window)
       │
  STT Engine
```

---

### 2. Speech-to-Text Engine (`STTService`)

**Primary:** Whisper.cpp (whisper-base.en or whisper-small) — runs locally, zero latency to external server  
**Fallback:** Google Cloud Speech-to-Text (streaming API)  
**Language Detection:** Whisper's built-in `detect_language()` + langdetect fallback

**Latency Targets:**
| Model | Accuracy | Latency (M1 Pro) | Use Case |
|---|---|---|---|
| whisper-tiny.en | 85% | ~60ms | Low-end devices |
| whisper-base.en | 92% | ~110ms | Default |
| whisper-small | 95% | ~200ms | High accuracy mode |
| Google STT Streaming | 97% | ~150ms (network) | Fallback/multilingual |

**Configuration:**
```swift
struct STTConfig {
    var model: WhisperModel = .base_en
    var language: String? = nil         // nil = auto-detect
    var chunkDuration: Double = 0.3     // seconds
    var vadThreshold: Float = 0.4       // voice activity detection
    var maxContextWindow: Int = 30      // seconds
}
```

---

### 3. Context Tracker (`ConversationContextManager`)

Maintains a rolling **conversation history** window passed to Gemini to ensure context-aware responses.

**Data Model:**
```swift
struct ConversationTurn {
    let speaker: SpeakerLabel      // .interviewer | .candidate
    let text: String
    let timestamp: Date
    let confidence: Float
    let detectedLanguage: String
}

class ConversationContextManager {
    private var history: [ConversationTurn] = []
    private let maxHistoryTokens = 8192
    
    func addTurn(_ turn: ConversationTurn)
    func buildPrompt(for newQuestion: String) -> String
    func detectQuestionType(_ text: String) -> QuestionCategory
    func summarizeHistory() -> String   // Compression when near token limit
}
```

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
  Inject Conversation History (last N turns, token-limited)
       │
  Add Question Type Hints
       │
  Gemini API Request (streaming)
       │
  Token-by-Token Stream → Progressive UI Update
       │
  Response Scoring (relevance, confidence, length)
       │
  Alternative Generation (2 variants via temperature variation)
       │
  Cache Response (if confidence > 0.85)
```

**System Prompt Template:**
```
You are an expert {role} interview coach. 
Provide concise, confident, and professional interview answers.
Format: [Direct answer] → [Supporting evidence/STAR story] → [Conclusion]
Language: {detected_language}
Tone: Professional, articulate, natural
Length: 2–4 sentences unless technical depth is required
```

---

### 5. Response Manager (`ResponseManager`)

Handles **ranking**, **caching**, and **delivery** of AI responses.

**Responsibilities:**
- LRU cache (256MB cap) for frequently asked questions
- Confidence scoring (0.0–1.0) based on question match + response coherence
- Alternative answer generation via temperature variation (0.3 / 0.7 / 1.0)
- Pre-loading common interview templates on app launch
- Randomized delivery timing to simulate natural reading speed

**Pre-loaded Templates (Phase 1):**
```json
{
  "tell_me_about_yourself": { ... },
  "greatest_strength": { ... },
  "greatest_weakness": { ... },
  "why_this_company": { ... },
  "where_5_years": { ... },
  "salary_expectations": { ... }
}
```

---

### 6. UI Overlay (`OverlayWindowController`)

**Framework:** SwiftUI + AppKit (NSWindow, NSPanel)  
**Window Type:** `NSPanel` with `.nonactivatingPanel` behavior — does not steal focus  
**Window Level:** `CGWindowLevelKey.floatingWindow` (above all apps including video call apps)

**UI States:**
```
Hidden (default)       → Hotkey pressed → Active Overlay
Active Overlay         → Response generating → Streaming text display
Streaming display      → Complete → Final response with confidence badge
Final Response         → Auto-dismiss (10s) or hotkey → Hidden
```

**Hotkey System:** Using `CGEventTap` — global hotkey registered at OS level, works even when app is not focused.

```swift
// Default hotkey: ⌥ + Space
let hotkey = HotkeyBinding(
    modifiers: [.maskAlternate],
    keyCode: kVK_Space
)
```

---

## Component Interaction Flow — Sequence Diagram

```
User speaks question
      │
AudioCaptureService captures audio (30ms chunks)
      │
STTService transcribes → partial text emitted (100ms intervals)
      │
ConversationContextManager.addTurn() → question detected
      │
GeminiAPIClient.streamResponse() → token stream begins
      │
ResponseManager.scoreAndCache() → confidence assigned
      │
OverlayWindowController.showResponse() → animated streaming text
      │
Auto-dimiss after read timeout OR ⌥Space to hide
```

---

## Data Storage Architecture

```
~/Library/Application Support/MeetingFlow/
├── cache/
│   ├── responses.db          ← SQLite (AES-256 encrypted)
│   └── whisper-models/       ← Downloaded STT models
├── logs/
│   └── sessions/             ← Per-session conversation logs (encrypted)
├── prefs/
│   └── config.plist          ← User preferences (non-sensitive)
└── templates/
    └── questions.json        ← Pre-loaded question templates
```

**Encryption:**  
All `.db` and session log files use SQLite with SQLCipher (AES-256-CBC).  
Encryption key stored in macOS Keychain, never written to disk.

---

## EventBus — Internal Communication

All modules communicate through a typed, thread-safe `EventBus` to maintain loose coupling:

```swift
enum AppEvent {
    case audioChunkReady(AVAudioPCMBuffer)
    case transcriptionPartial(String, confidence: Float)
    case transcriptionFinal(ConversationTurn)
    case responseReady(AIResponse)
    case responseStreaming(token: String, responseId: UUID)
    case overlayToggle
    case apiError(APIError)
}

class EventBus {
    static let shared = EventBus()
    func publish<T>(_ event: T) where T: AppEvent
    func subscribe<T>(to: T.Type, handler: @escaping (T) -> Void) -> Cancellable
}
```

---

## Cross-Platform Architecture Strategy

The core business logic is isolated from platform-specific code using a **Clean Architecture** layered approach:

```
┌─────────────────────────────────┐
│     Platform Layer (macOS/Win)  │ ← Audio capture, UI, OS APIs
├─────────────────────────────────┤
│     Infrastructure Layer        │ ← Networking, Storage, Keychain
├─────────────────────────────────┤
│     Domain / Use Case Layer     │ ← STT, Context, Scoring (PURE LOGIC)
├─────────────────────────────────┤
│     Shared Core (Swift/WASM)    │ ← Models, Protocols, Constants
└─────────────────────────────────┘
```

The Domain layer is written in **platform-agnostic Swift** (or can be compiled to WASM for Chrome extension use), enabling future ports with minimal rework.
