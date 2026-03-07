# API Integration Specifications — Meeting Flow

## APIs Used

| API | Purpose | Mode | Auth |
|---|---|---|---|
| Gemini 1.5 Pro | Response generation | Streaming SSE | API Key (Keychain) |
| Gemini 1.5 Flash | Fast mode / fallback | REST | API Key (Keychain) |
| Whisper.cpp | On-device STT | Local binary | N/A |
| Google Speech-to-Text | Cloud STT fallback | gRPC streaming | Service Account |
| Google Cloud IAM | Token refresh | HTTPS | OAuth 2.0 |

---

## Gemini API Integration

### Endpoint

```
Primary:  https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-pro:streamGenerateContent
Fallback: https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:streamGenerateContent
```

### Request Structure

```swift
struct GeminiRequest: Codable {
    let contents: [GeminiContent]
    let systemInstruction: GeminiContent?
    let generationConfig: GenerationConfig
    let safetySettings: [SafetySetting]
}

struct GenerationConfig: Codable {
    let temperature: Double       // 0.4 default, 0.1 for factual, 0.9 for creative
    let topP: Double              // 0.95
    let topK: Int                 // 40
    let maxOutputTokens: Int      // 512 default (interview answers are concise)
    let stopSequences: [String]   // ["---END---"]
    let candidateCount: Int       // 1 primary, 2–3 for alternatives
}
```

### Streaming Response Handling

```swift
func streamResponse(prompt: String) -> AsyncThrowingStream<String, Error> {
    AsyncThrowingStream { continuation in
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        
        let task = URLSession.shared.dataTask(with: request) { data, response, error in
            // Parse Server-Sent Events
            // Emit tokens via continuation.yield(token)
            // On [DONE] signal: continuation.finish()
        }
        task.resume()
    }
}
```

### System Prompt — Engineering

The system prompt is dynamically built per session:

```swift
func buildSystemPrompt(for session: InterviewSession) -> String {
    """
    You are an expert interview coach specializing in \(session.targetRole ?? "software engineering") interviews.
    
    RULES:
    1. Answer concisely: 2–5 sentences for behavioral; detailed for technical
    2. Use the STAR method (Situation, Task, Action, Result) for behavioral questions
    3. Use real-world analogies for technical explanations
    4. Never mention AI assistance or say you are an AI
    5. Match the language: \(session.detectedLanguage)
    6. If context is unclear, provide the most common interpretation
    
    CONVERSATION HISTORY:
    \(session.formattedHistory)
    """
}
```

---

## Rate Limiting Strategy

### Gemini API Limits (as of 2025)

| Tier | Requests/min | Tokens/min | Tokens/day |
|---|---|---|---|
| Free | 15 RPM | 1M TPM | 50M TPD |
| Pay-as-you-go | 2,000 RPM | 4M TPM | Unlimited |
| Enterprise | Custom | Custom | Custom |

### Rate Limit Manager

```swift
class RateLimitManager {
    private var requestLog: [Date] = []        // Rolling 60s window
    private let maxRPM: Int = 15               // Free tier
    private var backoffDelay: TimeInterval = 1.0
    
    func canMakeRequest() -> Bool {
        let windowStart = Date().addingTimeInterval(-60)
        requestLog = requestLog.filter { $0 > windowStart }
        return requestLog.count < maxRPM
    }
    
    func recordRequest() {
        requestLog.append(Date())
    }
    
    func waitIfNeeded() async {
        while !canMakeRequest() {
            try? await Task.sleep(nanoseconds: UInt64(backoffDelay * 1_000_000_000))
            backoffDelay = min(backoffDelay * 2, 30.0)  // Exponential backoff, cap 30s
        }
        backoffDelay = 1.0  // Reset on success
    }
}
```

---

## Error Handling Strategy

### Error Taxonomy

```swift
enum APIError: Error, LocalizedError {
    // Gemini errors
    case rateLimitExceeded(retryAfter: TimeInterval)
    case invalidAPIKey
    case modelOverloaded
    case contextWindowExceeded
    case safetyFiltered(reason: String)
    
    // Network errors
    case networkUnavailable
    case timeout(after: TimeInterval)
    case sslError(underlying: Error)
    
    // STT errors
    case audioInputUnavailable
    case transcriptionFailed(reason: String)
    case languageNotSupported(lang: String)
    
    // App errors
    case cacheCorrupted
    case keychainAccessFailed
}
```

### Error Recovery Decision Tree

```
API Request Fails
       │
       ├─ Rate Limit (429) → Wait + Retry (exponential backoff)
       │                   → Show cached response if available
       │
       ├─ Auth Error (401) → Prompt user to re-enter API key
       │
       ├─ Model Overload (503) → Switch to gemini-1.5-flash
       │                       → Retry after 2s
       │
       ├─ Context Too Long → Summarize history, retry
       │
       ├─ Safety Filtered → Try rephrased prompt
       │                  → Show cached alt response
       │
       ├─ Network Error → Switch to offline template mode
       │                → Use pre-loaded question templates
       │
       └─ Timeout (>5s) → Cancel + use template
                        → Display loading indicator up to 3s
```

---

## Google Speech-to-Text Integration (Fallback)

### Streaming Recognition Setup

```swift
// Uses gRPC streaming for ultra-low latency
struct GoogleSTTConfig {
    let languageCode: String = "en-US"
    let enableAutomaticPunctuation: Bool = true
    let enableSpeakerDiarization: Bool = true
    let diarizationSpeakerCount: Int = 2
    let model: String = "latest_long"        // Best for interview speech
    let useEnhanced: Bool = true
    let sampleRateHertz: Int = 16000
    let audioChannelCount: Int = 1
    let enableWordTimeOffsets: Bool = true   // For timing analysis
}
```

### gRPC Authentication

```swift
// Service account credentials stored in Keychain (NOT bundled in app binary)
func loadGoogleCredentials() throws -> ServiceAccountCredential {
    let jsonData = try KeychainService.retrieve(key: "google_stt_credentials")
    return try JSONDecoder().decode(ServiceAccountCredential.self, from: jsonData)
}
```

---

## API Key Management — Keychain Integration

```swift
class KeychainService {
    static let serviceName = "com.meetingflow.app.keys"
    
    static func store(key: String, value: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key,
            kSecValueData as String: value.data(using: .utf8)!,
            kSecAttrAccessControl as String: try! SecAccessControlCreateWithFlags(
                nil,
                kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                .biometryAny,     // Optional: require Touch ID / Face ID
                nil
            )!
        ]
        SecItemAdd(query as CFDictionary, nil)
    }
    
    static func retrieve(key: String) throws -> Data {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess else { throw KeychainError.notFound }
        return result as! Data
    }
}
```

---

## WebSocket / SSE Communication Layer

### Connection Manager

```swift
class StreamingConnectionManager: NSObject, URLSessionDataDelegate {
    private var currentTask: URLSessionDataTask?
    private var buffer = Data()
    
    func connect(to url: URL, onToken: @escaping (String) -> Void) {
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        
        currentTask = URLSession.shared.dataTask(with: request)
        currentTask?.resume()
    }
    
    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask,
                    didReceive data: Data) {
        buffer.append(data)
        processBuffer(&buffer, onToken: onTokenHandler)
    }
    
    private func processBuffer(_ buffer: inout Data, onToken: (String) -> Void) {
        // Parse SSE stream: split on "\n\n", extract "data:" fields
        // Decode JSON chunk → extract text tokens → emit via callback
    }
}
```

---

## Offline Mode / Fallback Templates

When all APIs are unavailable, the app falls back to a **pre-loaded template library**:

```json
{
  "behavioral": {
    "tell_me_about_yourself": {
      "answer": "I'm a {role} with {years} years of experience in {domain}. Most recently, I {achievement}. I'm passionate about {interest} and looking to {goal}.",
      "tags": ["opener", "universal"],
      "confidence": 0.6
    }
  },
  "technical": {
    "explain_rest_api": {
      "answer": "REST (Representational State Transfer) is an architectural style for distributed systems...",
      "tags": ["web", "api", "backend"],
      "confidence": 0.9
    }
  }
}
```

Templates are loaded into memory on app launch and are instantly available with **0ms latency**.

---

## API Usage Monitoring (In-App)

```swift
class APIUsageTracker {
    struct UsageSnapshot {
        var requestsToday: Int
        var tokensUsed: Int
        var estimatedCost: Double
        var cacheHitRate: Double
    }
    
    func currentSnapshot() -> UsageSnapshot
    func projectedMonthlyUsage() -> UsageSnapshot
    func alertThreshold(at percentage: Double)  // Warn at 80% of daily quota
}
```
