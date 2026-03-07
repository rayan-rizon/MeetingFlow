# Performance Optimization — Meeting Flow

## End-to-End Latency Target

```
Total: < 500ms (perceived response time after question ends)

Breakdown:
  Audio VAD (silence detection):    ~30ms
  STT Transcription (Whisper-base): ~110ms
  Context Building:                 ~10ms
  Gemini API (first token):         ~200ms (streaming starts)
  UI Rendering (first token):       ~16ms (60fps)
  Total to first visible token:     ~366ms ✅
```

---

## 1. Audio Processing Optimization

### Voice Activity Detection (VAD)

Use **Silero VAD** (bundled ONNX model, ~1.5MB) for efficient silence detection:

```swift
class VADProcessor {
    // Processes 30ms chunks of audio
    // Triggers STT when speech detected, stops when silence > 0.8s
    // Prevents unnecessary API calls during silence
    
    func isSpeech(buffer: [Float]) -> Bool {
        let result = sileroVAD.infer(buffer)
        return result > vadThreshold  // 0.4 default
    }
}
```

**Benefit:** Eliminates ~70% of unnecessary STT calls during pauses.

### Core Audio Optimization

```swift
// Use hardware-accelerated audio processing via AudioUnit
// Prefer low-latency IO mode
var ioBufferDuration = 0.005  // 5ms buffer (vs default 23ms)
AudioSessionManager.setPreferredIOBufferDuration(ioBufferDuration)

// Enable hardware noise reduction on Apple Silicon
let noiseReductionUnit = AudioUnit(type: .effect, subType: kAudioUnitSubType_NoiseReduction)
```

---

## 2. STT Performance

### Whisper.cpp Optimization

```bash
# Build with Apple Silicon optimizations
cmake .. -DWHISPER_COREML=1 -DWHISPER_METAL=1

# CoreML model conversion (run once at install)
python3 convert-coreml-whisper.py --model base.en
```

**Metal GPU Acceleration:**  
On Apple Silicon (M1+), Whisper inference runs on the Neural Engine via CoreML, reducing CPU usage by ~60% and latency by ~30%.

### Model Selection Logic

```swift
func selectOptimalSTTModel() -> WhisperModel {
    let device = HardwareInfo.current()
    
    switch device.chipFamily {
    case .appleM1, .appleM2, .appleM3:
        return .small  // Fast enough on Apple Silicon
    case .intelCore_i7, .intelCore_i9:
        return .base_en  // Balance speed/accuracy
    default:
        return .tiny_en  // Low power / fallback
    }
}
```

---

## 3. Caching Architecture

### Response Cache (LRU)

```swift
class ResponseCache {
    private var cache: LRUCache<String, CachedResponse>
    private let maxSize = 256 * 1024 * 1024  // 256MB
    private let maxAge: TimeInterval = 7 * 24 * 3600  // 7 days
    
    struct CachedResponse {
        let question: String
        let answer: String
        let confidence: Float
        let timestamp: Date
        let tokenCount: Int
        let hitCount: Int           // Popularity tracking for eviction
    }
    
    // Cache key: normalized question (lowercase, stripped punctuation, stemmed)
    func cacheKey(for question: String) -> String {
        question
            .lowercased()
            .replacingOccurrences(of: #"[^\w\s]"#, with: "", options: .regularExpression)
            .components(separatedBy: .whitespaces)
            .filter { !$0.isEmpty }
            .sorted()               // Order-invariant hash for near-duplicate detection
            .joined(separator: " ")
    }
}
```

### Cache Hit Rate Targets

| Question Type | Expected Cache Hit Rate | Reasoning |
|---|---|---|
| Common behavioral | 80%+ | "Tell me about yourself" variations are predictable |
| Technical definitions | 70%+ | Core concepts repeated across sessions |
| Situational | 30% | Highly context-dependent |
| Novel/specific | 5% | First-time unique questions |

**Overall target: ~50% cache hit rate**, saving approximately $0.02–0.04 per session in API costs.

---

## 4. Pre-loading & Prefetching

### Startup Pre-loading

```swift
// On app launch (async, doesn't block UI)
Task.detached(priority: .background) {
    await ResponseManager.shared.preloadTemplates()
    await ResponseManager.shared.warmCache()   // Load 50 MRU responses
    await WhisperEngine.shared.warmup()        // Load model into memory
}
```

App is **ready in <2 seconds** because:
- Whisper model stays loaded in memory (don't unload between sessions)
- Template responses are in-memory dictionary (instant lookup)
- Cache warmed from SQLite on launch

### Prefetching Based on Context

```swift
// When question starts, prefetch related follow-ups
func prefetchLikelyFollowUps(for question: String) {
    let category = QuestionClassifier.classify(question)
    let likelyFollowUps = FollowUpPredictor.predict(category: category, history: context)
    
    Task.detached(priority: .utility) {
        for followUp in likelyFollowUps.prefix(3) {
            await ResponseManager.shared.prefetchIfNotCached(followUp)
        }
    }
}
```

---

## 5. GPU Acceleration

| Operation | CPU (Intel i7) | Apple M2 (CoreML) | Speedup |
|---|---|---|---|
| Whisper-base inference (30s audio) | 420ms | 95ms | 4.4× |
| Whisper-small inference | 980ms | 210ms | 4.7× |
| VAD processing | 12ms | 4ms | 3× |
| Response confidence scoring | 8ms | 3ms | 2.7× |

Enable CoreML and Metal backends:
```swift
struct WhisperConfig {
    var useMetal: Bool = true          // GPU acceleration
    var useCoreML: Bool = true         // Neural Engine (Apple Silicon)
    var enableFlashAttention: Bool = true  // Memory-efficient attention
    var numThreads: Int = 4            // CPU thread count for non-GPU ops
}
```

---

## 6. Memory Management

### Memory Budget

```
Whisper-base model:     ~150MB (stays loaded)
Response cache:         256MB  (LRU-evicted)
Conversation history:   ~10MB  (rolling window)
UI layer:               ~40MB
Audio buffers:          <5MB   (circular, recycled)
Total target:           <512MB active working set
```

### Memory Pressure Handling

```swift
// Respond to macOS memory pressure events
DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical]) { event in
    switch event {
    case .warning:
        ResponseCache.shared.trimToSize(128 * 1024 * 1024)  // 128MB
    case .critical:
        ResponseCache.shared.clear()
        WhisperEngine.shared.dropContext()
    }
}
```

---

## 7. Network Performance

### Connection Pooling

```swift
let sessionConfig = URLSessionConfiguration.default
sessionConfig.httpMaximumConnectionsPerHost = 3
sessionConfig.timeoutIntervalForRequest = 8.0
sessionConfig.timeoutIntervalForResource = 30.0
sessionConfig.waitsForConnectivity = true      // Wait for network, don't error immediately
sessionConfig.allowsCellularAccess = true
```

### Network Resilience

| Scenario | Strategy |
|---|---|
| Unstable WiFi (<50% packet delivery) | Increase timeout, retry with backoff |
| High latency (>300ms RTT) | Switch to gemini-flash for reduced payload |
| Complete disconnect | Immediate template fallback |
| API rate limit hit | Use cache + template + show latency warning |

---

## 8. Performance Benchmarks

### Acceptance Criteria

| Metric | Target | Measurement Method |
|---|---|---|
| Time to first AI token (cached) | <50ms | Instrumented timer |
| Time to first AI token (live API) | <400ms | Instrumented timer |
| STT latency (Whisper-base, M1) | <120ms | Avg over 1000 samples |
| Full response display | <1.5s | User study (P90) |
| Memory usage (idle) | <200MB | Activity Monitor |
| Memory usage (active) | <512MB | Activity Monitor |
| CPU usage (active recording) | <15% | Activity Monitor |
| CPU usage (generating response) | <25% | Activity Monitor |
| App launch to ready | <2s | Xcode Time Profiler |
| Battery impact per hour | <5% | Energy Impact metric |
