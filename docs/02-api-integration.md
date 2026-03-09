# API Integration Specifications — Meeting Flow

## APIs Used

| API / Service | Purpose | Mode | Auth |
|---|---|---|---|
| Supabase Auth | User Authentication & JWT creation | REST | Anon Key + Email/Pwd |
| Supabase DB | Profiles, Subscriptions, limits | GraphQL/REST | JWT (Row Level Security) |
| OpenAI STT (Proxy) | Transcription via Edge Functions | POST (Audio) | JWT + Anon Key |
| Gemini 1.5 Series | AI Response generation | Streaming SSE | External API Key (Keychain) / App settings |
| Stripe (Backend) | Subscription state & checkouts | Webhooks | Supabase managed |

---

## Supabase Service Integration

The application relies heavily on Supabase for data synchronization. Both macOS and Windows clients interact with a common schema.

### User Authentication

The `SupabaseService` handles sign-ins, returning an access token (JWT) which proves identity for Edge Functions.

### Edge Function Proxy (`ai-proxy`)

Instead of baking the OpenAI/Stripe/Gemini API keys directly into the client, they are held securely within Supabase's Edge Functions.

**Endpoint Example:**
`https://[project_id].supabase.co/functions/v1/ai-proxy`

**Request Headers (Client to Proxy):**
```
Authorization: Bearer <Users-JWT>
apikey: <Supabase-Anon-Key>
x-request-type: "openai_stt"
x-model: "gpt-4o-mini-transcribe"
x-audio-duration: "2.35"
x-language: "en"
```

**Payload:** 
Raw WAV audio bytes up to ~15-30 seconds per chunk.

**Response Structure (Proxy to Client):**
```json
{
  "text": "The transcribed text here.",
  "language": "en",
  "segments": [ ... ]
}
```

---

## Gemini API Integration (Direct or Proxied)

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
```

### Streaming Response Handling
Using Server-Sent Events (SSE). Both platforms open a streaming connection yielding partial text responses token-by-token.

---

## API Key Management & Client Storage

**macOS (Keychain Services):**
- Access Tokens and User Metadata are stored via Keychain.
- Secure environment enforcing `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.

**Windows (DPAPI - Data Protection API):**
- Tokens are encrypted via `System.Security.Cryptography.ProtectedData` using the User scope.
- They are additionally stored securely using generic local data configurations depending on Windows version specifications.

---

## Subscription & Billing Integrations

- Clients request checkout or portal URLs from the `subscription` management logic.
- Stripe completes the checkout.
- Stripe fires a webhook to Supabase.
- Supabase updates the user's `users_metadata` or a dedicated `subscriptions` table.
- Client refreshes profile state (Subscription Plan = Pro, limits updated).

---

## Error Handling Strategy

### Error Taxonomy

```swift
enum APIError: Error, LocalizedError {
    // Cloud API Errors
    case authenticationFailed
    case subscriptionLimitExceeded // Proxy returns 402 or 429
    
    // Generative AI Errors
    case rateLimitExceeded(retryAfter: TimeInterval)
    case contextWindowExceeded
    case safetyFiltered(reason: String)
    
    // Network errors
    case networkUnavailable
    case timeout(after: TimeInterval)
}
```

### Edge Function Failures
If the Supabase edge function encounters an issue (e.g. OpenAI is unreachable), it returns a JSON response:
```json
{
  "error": {
    "message": "OpenAI backend unreachable or rate limited."
  }
}
```
The client consumes this cleanly and falls back or notifies the user gracefully.
