# API Integration Specifications — Meeting Flow

## APIs Used

| API / Service | Purpose | Mode | Auth |
|---|---|---|---|
| Supabase Auth | User Authentication & JWT creation | REST | Anon Key + Email/Pwd |
| Supabase DB | Profiles, Subscriptions, limits | GraphQL/REST | JWT (Row Level Security) |
| OpenAI STT (Proxy) | Transcription via Edge Functions | POST (Audio) | JWT + Anon Key |
| Gemini via `ai-proxy` | AI response generation and follow-up prefetch | Streaming SSE / JSON | JWT + Anon Key |
| Stripe (Backend) | Subscription state & checkouts | Webhooks | Supabase managed |

---

## Supabase Service Integration

The application relies heavily on Supabase for data synchronization. Both macOS and Windows clients interact with a common schema.

### User Authentication

The `SupabaseService` handles sign-ins, returning an access token (JWT) which proves identity for Edge Functions.

- Email/password flows exchange directly with Supabase Auth.
- Google OAuth uses `meetingflow://auth/callback` as the redirect URI.
- Windows stores a pending OAuth `state` nonce before launching the browser and rejects callbacks that arrive without a matching pending state.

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

## Gemini API Integration

Both clients route Gemini traffic through the Supabase `ai-proxy` Edge Function instead of talking to Google directly from the desktop app.

### Endpoint
`https://[project_id].supabase.co/functions/v1/ai-proxy`

### Request Structure
```
Authorization: Bearer <Users-JWT>
apikey: <Supabase-Anon-Key>
x-request-type: "gemini_stream" | "gemini_generate"
x-model: "<allowed gemini model>"
x-system-instruction: "<base64-encoded system prompt>"
```

The JSON body carries the prompt, temperature, and output-token budget.

### Streaming Response Handling
Using Server-Sent Events (SSE). Both platforms open a streaming connection yielding partial text responses token-by-token.

### Client-Side Guard Rails
- The selected model is clamped locally to the active plan's `allowed_models`.
- Billable Gemini and cloud-STT requests are preflighted against current usage before the request is sent.
- These client checks are additive only; the proxy must still enforce plan and usage limits server-side.

---

## API Key Management & Client Storage

**macOS (Keychain Services):**
- Access Tokens and User Metadata are stored via Keychain.
- Secure environment enforcing `kSecAttrAccessibleWhenUnlockedThisDeviceOnly`.

**Windows (Credential Manager):**
- Access tokens, refresh tokens, and pending OAuth state are stored in Windows Credential Manager.

---

## Subscription & Billing Integrations

- Clients request checkout or portal URLs from the `subscription` management logic.
- Stripe completes the checkout.
- Stripe fires a webhook to Supabase.
- Supabase updates the user's `users_metadata` or a dedicated `subscriptions` table.
- Client refreshes subscription state and re-clamps locally stored model preferences to the current plan.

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
