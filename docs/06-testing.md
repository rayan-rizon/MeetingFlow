# Testing Framework — Meeting Flow

Meeting Flow tests are structured to cover client implementations cleanly on macOS and Windows, while guaranteeing the integrity of cloud-backed systems.

---

## 1. Cloud Infrastructure Integration Tests

### Supabase Authenticated Scenarios
Ensure that anonymous users cannot ping edge functions or hit quotas without having registered profiles.

```swift
func testSupabaseAuthenticationRequiresEmail() async throws {
    let response = try await SupabaseService.shared.auth.signIn(email: "fake", password: "fake")
    XCTAssertError(response)
}
```

### Edge Function Tests (`ai-proxy`)
```typescript
import { assertEquals } from "https://deno.land/std/testing/asserts.ts";

Deno.test("proxy blocks unauthenticated execution", async () => {
    const res = await fetch("http://localhost:54321/functions/v1/ai-proxy", { method: 'POST' });
    assertEquals(res.status, 401);
});
```

---

## 2. Unit Testing UI Core Paths

### C# MVVM Model Tests
Testing view-model representations to isolate behaviors decoupled from physical presentation limits.

```csharp
[Fact]
public async Task TranscriptionService_Throws_WithoutAuth()
{
    var service = OpenAITranscriptionService.Shared;
    await Assert.ThrowsAsync<InvalidOperationException>(
        () => service.TranscribeAsync(new float[100])
    );
}
```

### Swift ViewModel Tests
Test local caching systems, context pruning algorithms, and prompt formulation correctness.

```swift
func testTokenLimitEnforcement() {
    var manager = ConversationContextManager(maxTokens: 1000)
    for i in 0..<20 {
        manager.addTurn(.init(speaker: .interviewer, text: String(repeating: "word ", count: 75)))
    }
    let prompt = manager.buildPrompt(for: "New question")
    let tokenCount = TokenCounter.count(prompt)
    XCTAssertLessThanOrEqual(tokenCount, 1000)
}
```

---

## 3. Real-World Stealth UI Tests

Validating application capabilities related to stealth interaction.

1. macOS Overlay (NSPanel): Asserting the `.nonactivatingPanel` correctly does not focus on launch or click.
2. WPF (AllowsTransparency): Asserting the Background correctly draws correctly over remote screen bounds while clicking through where intended on modern OS versions.
3. System Resiliency: Assert the application suppresses hotkey overlap exceptions securely.
