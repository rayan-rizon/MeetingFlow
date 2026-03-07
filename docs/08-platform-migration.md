# Platform Migration Guide — Meeting Flow

## Migration Philosophy

The core business logic (STT, Context Management, AI Client, Response Scoring) is written in **platform-agnostic Swift** with clear protocol boundaries. Platform-specific code is isolated in implementation files that implement those protocols.

This enables future ports with minimal duplication.

---

## Platform Roadmap

| Platform | Status | Estimated Effort | Target Quarter |
|---|---|---|---|
| macOS App (SwiftUI) | **Phase 1** (current) | 0 weeks | Q1 2026 |
| Chrome Extension (JS/WASM) | Phase 2+ | 6–8 weeks | Q3 2026 |
| Web App (React) | Phase 3 | 8–10 weeks | Q4 2026 |
| Windows App (C#/.NET) | Phase 4 | 12–16 weeks | Q1 2027 |
| iOS / iPad (SwiftUI) | Phase 5 | 4–6 weeks | Q2 2027 |

---

## 1. Chrome Extension Migration

### Architecture Overview

```
Chrome Extension
└── Manifest V3
    ├── service_worker.js        ← Background logic (API calls, STT fallback)
    ├── content_script.js        ← Injected into Google Meet / Zoom Web
    ├── popup/                   ← Extension popup UI
    │   ├── popup.html
    │   └── popup.js
    └── overlay/                 ← Injected overlay panel
        ├── overlay.html
        └── overlay.css
```

### Manifest V3 Configuration

```json
{
  "manifest_version": 3,
  "name": "Meeting Flow Assistant",
  "version": "1.0.0",
  "permissions": [
    "activeTab",
    "storage",
    "alarms",
    "offscreen"
  ],
  "host_permissions": [
    "https://generativelanguage.googleapis.com/*",
    "https://meet.google.com/*",
    "https://app.zoom.us/*"
  ],
  "background": {
    "service_worker": "service_worker.js",
    "type": "module"
  },
  "content_scripts": [{
    "matches": ["https://meet.google.com/*", "https://app.zoom.us/*"],
    "js": ["content_script.js"],
    "run_at": "document_idle"
  }],
  "content_security_policy": {
    "extension_pages": "script-src 'self' 'wasm-unsafe-eval'; object-src 'self'"
  }
}
```

### STT in Chrome Extension

Browser Web Speech API (free, no API key required) as primary STT:

```javascript
// content_script.js
class ChromeSTTService {
    constructor() {
        this.recognition = new webkitSpeechRecognition();
        this.recognition.continuous = true;
        this.recognition.interimResults = true;
        this.recognition.lang = 'en-US';
    }
    
    startListening(onResult) {
        this.recognition.onresult = (event) => {
            const transcript = Array.from(event.results)
                .map(r => r[0].transcript)
                .join('');
            const isFinal = event.results[event.results.length - 1].isFinal;
            onResult(transcript, isFinal);
        };
        this.recognition.start();
    }
}
```

### Gemini API from Service Worker

```javascript
// service_worker.js
async function generateResponse(question, history) {
    const apiKey = await getFromStorage('gemini_api_key');
    
    const response = await fetch(
        `https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent?key=${apiKey}`,
        {
            method: 'POST',
            headers: { 'Content-Type': 'application/json' },
            body: JSON.stringify({
                contents: buildContents(question, history),
                generationConfig: { maxOutputTokens: 512, temperature: 0.4 }
            })
        }
    );
    
    const data = await response.json();
    return data.candidates[0].content.parts[0].text;
}
```

### API Key Storage (Chrome)

```javascript
// Use chrome.storage.session (clears on browser close) + encryption
async function storeAPIKey(key) {
    const encrypted = await encrypt(key);
    await chrome.storage.session.set({ 'gemini_key_enc': encrypted });
}

// Alternative: chrome.storage.local with manual encryption
// DO NOT use chrome.storage.sync (syncs to cloud - key exposure risk)
```

### Overlay Injection

```javascript
// content_script.js — inject overlay into meeting page
function injectOverlay() {
    const overlay = document.createElement('div');
    overlay.id = 'meeting-flow-overlay';
    overlay.style.cssText = `
        position: fixed;
        bottom: 20px;
        right: 20px;
        z-index: 99999;
        background: rgba(0,0,0,0.85);
        color: white;
        border-radius: 12px;
        padding: 16px;
        max-width: 420px;
        font-family: -apple-system, sans-serif;
        display: none;
    `;
    document.body.appendChild(overlay);
}
```

### Limitations vs macOS App

| Feature | macOS App | Chrome Extension |
|---|---|---|
| Audio quality | ✅ Core Audio (raw PCM) | ⚠️ Web Speech API (browser-processed) |
| STT accuracy | ✅ Whisper (97%+) | ⚠️ Browser STT (~85–92%) |
| Stealth level | ✅ OS-level window | ⚠️ CSS injection (detectable via DOM) |
| API key security | ✅ macOS Keychain | ⚠️ chrome.storage (less secure) |
| Offline mode | ✅ Local Whisper | ❌ No local STT available |
| Platform support | macOS only | Any OS with Chrome |

---

## 2. Web Application Migration (React)

### Tech Stack

```
Frontend: React 18 + TypeScript + Vite
UI: Shadcn/UI + Tailwind CSS
State: Zustand
Audio: WebAudio API + WebRTC
STT: Web Speech API + AssemblyAI (cloud fallback)
AI: Gemini API (direct browser calls)
Auth: Firebase Auth (for SaaS version)
Storage: IndexedDB (encrypted via crypto-ld) + localStorage
```

### Audio Capture (Web)

```typescript
// services/AudioCaptureService.ts
class WebAudioCaptureService {
    private mediaStream?: MediaStream;
    private audioContext?: AudioContext;
    private processor?: ScriptProcessorNode;
    
    async startCapture(onChunk: (pcmData: Float32Array) => void) {
        this.mediaStream = await navigator.mediaDevices.getUserMedia({
            audio: {
                channelCount: 1,
                sampleRate: 16000,
                echoCancellation: true,
                noiseSuppression: true,
                autoGainControl: true
            }
        });
        
        this.audioContext = new AudioContext({ sampleRate: 16000 });
        const source = this.audioContext.createMediaStreamSource(this.mediaStream);
        this.processor = this.audioContext.createScriptProcessor(4096, 1, 1);
        
        this.processor.onaudioprocess = (e) => {
            onChunk(e.inputBuffer.getChannelData(0));
        };
        
        source.connect(this.processor);
        this.processor.connect(this.audioContext.destination);
    }
}
```

### Shared Business Logic (WASM)

The `ConversationContextManager` and response scoring logic can be compiled to **WebAssembly** from Swift:

```bash
# Compile Swift core to WASM (experimental)
swift build --triple wasm32-unknown-wasi

# Or extract to TypeScript manually for web
# The types/interfaces are identical; only platform bindings differ
```

---

## 3. Windows Application Migration (C# / .NET 8)

### Architecture

```
Windows App (.NET 8 + WinUI 3)
├── Services/
│   ├── AudioCaptureService.cs    ← WASAPI audio capture
│   ├── WhisperService.cs         ← whisper.net (C# bindings)
│   ├── GeminiAPIClient.cs        ← Identical HTTP logic to Swift version
│   └── KeyVaultService.cs        ← Windows Credential Store (DPAPI)
├── ViewModels/                   ← MVVM pattern (same as macOS MVVM)
└── Views/
    └── OverlayWindow.xaml        ← WPF/WinUI transparent window
```

### Audio Capture (Windows)

```csharp
// Using NAudio library
using NAudio.CoreAudioApi;
using NAudio.Wave;

public class WindowsAudioCaptureService
{
    private WasapiCapture _capture;
    
    public void StartCapture(Action<byte[]> onChunk)
    {
        _capture = new WasapiCapture();
        _capture.WaveFormat = new WaveFormat(16000, 16, 1);
        _capture.DataAvailable += (sender, e) => onChunk(e.Buffer);
        _capture.StartRecording();
    }
}
```

### Overlay Window (WPF — Always-On-Top, Transparent)

```csharp
// MainWindow.xaml.cs
public partial class OverlayWindow : Window
{
    public OverlayWindow()
    {
        InitializeComponent();
        this.Topmost = true;
        this.WindowStyle = WindowStyle.None;
        this.AllowsTransparency = true;
        this.Background = Brushes.Transparent;
        this.ShowInTaskbar = false;
        this.ResizeMode = ResizeMode.NoResize;
    }
}
```

### Credential Storage (Windows)

```csharp
// Windows Credential Manager (equivalent of macOS Keychain)
using CredentialManagement;

public class WindowsCredentialService
{
    public static void Store(string key, string value)
    {
        using var cred = new Credential
        {
            Target = $"MeetingFlow/{key}",
            Username = "MeetingFlow",
            Password = value,
            Type = CredentialType.Generic,
            PersistanceType = PersistanceType.LocalComputer
        };
        cred.Save();
    }
}
```

---

## 4. Shared Core — Protocol Definitions

These protocols define the cross-platform interface contract:

```swift
// Shared/Protocols/STTServiceProtocol.swift
protocol STTServiceProtocol {
    func transcribe(_ audio: AudioBuffer) async throws -> TranscriptionResult
    func startStreaming(onPartial: @escaping (String) -> Void,
                        onFinal: @escaping (TranscriptionResult) -> Void)
    func stopStreaming()
}

// Shared/Protocols/AIClientProtocol.swift  
protocol AIClientProtocol {
    func generate(prompt: String, config: GenerationConfig) async throws -> AIResponse
    func stream(prompt: String, config: GenerationConfig) -> AsyncThrowingStream<String, Error>
}

// Shared/Protocols/SecureStorageProtocol.swift
protocol SecureStorageProtocol {
    func store(key: String, value: Data) throws
    func retrieve(key: String) throws -> Data
    func delete(key: String) throws
}
```

Any platform implementation (macOS/Windows/Web) implements these protocols, and all higher-level logic works unchanged.

---

## 5. Feature Parity Matrix

| Feature | macOS | Chrome Ext | Web App | Windows |
|---|---|---|---|---|
| Local STT (Whisper) | ✅ | ❌ | ❌ | ✅ |
| Cloud STT (Google) | ✅ | ✅ | ✅ | ✅ |
| Gemini AI responses | ✅ | ✅ | ✅ | ✅ |
| Stealth overlay | ✅✅ | ⚠️ | ⚠️ | ✅ |
| Global hotkeys | ✅ | ⚠️ | ❌ | ✅ |
| Offline mode | ✅ | ❌ | ❌ | ✅ |
| Response caching | ✅ | ✅ | ✅ | ✅ |
| Multi-language | ✅ | ✅ | ✅ | ✅ |
| Encrypted storage | ✅ | ⚠️ | ⚠️ | ✅ |
| Auto-update | ✅ (Sparkle) | ✅ (Chrome Store) | N/A | ✅ (MSIX) |
