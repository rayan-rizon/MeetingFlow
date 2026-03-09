# Performance Targets & Enhancements — Meeting Flow

Meeting Flow aims to maintain an imperceptible impact on local system resources while ensuring low-latency communication with cloud APIs.

## 1. STT Engine (Transcription)

**OpenAITranscriptionService Latency Targets (gpt-4o-mini-transcribe):**

| Audio Clip Duration | Target Proxy Network RTT | Processing Cost | Target Total Latency |
|---|---|---|---|
| ~1-5 seconds | ~150-250ms | ~200ms | < 500ms |
| ~5-15 seconds | ~350ms | ~400ms | < 800ms |

### Chunking Optimizations
- Clips use trailing 240,000 samples (~15 seconds).
- Using compressed configurations where applicable.

---

## 2. Gemini Stream Pipeline

**AI Request / SSE Latency Targets:**

- First Token Received: **< 400ms**
- Total Response generated: **< 3500ms** (varies per maxTokens).

### Prompt Optimization
The token lengths for system prompts and conversational histories are constrained to avoid unnecessary network payload Bloat and latency penalties.
- Average Tokens in system prompt: < 300.

---

## 3. Memory Profile & GC (Garbage Collection)

### Windows Profile (.NET 8 WPF)
- Memory allocation: Kept beneath 60 MB footprint at Rest.
- Heavy GC load avoided by reusing `float[]` buffers where possible.

### macOS Profile (Swift)
- Memory allocation: Swift struct pass-by-value optimized, aiming for < 40 MB at Rest.
- Managed automatic reference counting (`ARC`), explicit tracking for closures preventing memory leaks during recording loops.

---

## 4. GPU / Hardware Acceleration
Meeting Flow doesn't rely entirely on heavy on-device ML compute anymore for baseline transcription, meaning laptop battery consumption is heavily reduced. The burden of Transcription (`OpenAI`) and Insights (`Gemini`) relies primarily on cloud servers.

- Local models (if fallback is implemented) dynamically switch to optimized compute vectors like Apple Neural Engine (`CoreML`) or `DirectML` paths on Windows.
