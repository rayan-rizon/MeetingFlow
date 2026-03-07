import Foundation

// MARK: - RustCoreCoordinator
//
// Phase 2: Central facade for all Rust shared-core integrations.
//
// This is the single point where the macOS app activates Rust core usage.
// On initialization it:
//   1. Reads the Gemini API key from macOS Keychain
//   2. Configures the GeminiClientBridge with that key
//   3. Provides a `ready` flag so the rest of the app can gate on initialization
//
// MIGRATION GUIDE:
// Replace usage of:
//   ConversationContextManager.shared  →  RustCoreCoordinator.shared.context
//   GeminiAPIClient.shared             →  RustCoreCoordinator.shared.gemini

#if canImport(MeetingFlowCore)
import MeetingFlowCore

@MainActor
public final class RustCoreCoordinator: ObservableObject {

    // MARK: - Singleton
    public static let shared = RustCoreCoordinator()
    private init() {}

    // MARK: - Core Components

    /// Drop-in replacement for ConversationContextManager.shared
    public let context = ConversationContextManagerBridge.shared

    /// Drop-in replacement for GeminiAPIClient.shared
    public let gemini = GeminiClientBridge.shared

    // MARK: - State
    @Published public private(set) var isReady: Bool = false
    @Published public private(set) var initError: String?

    // MARK: - Initialization

    /// Call this once at app launch (e.g., in AppDelegate.applicationDidFinishLaunching).
    /// Reads the API key from Keychain and configures the Rust Gemini client.
    public func initialize() async {
        do {
            // API keys are now managed server-side via ai-proxy Edge Function.
            // RustCoreCoordinator's GeminiClient is no longer used for API calls.
            // If a local key exists (legacy), still configure the bridge for compatibility.
            if let apiKey = try? KeychainService.retrieve(key: KeychainService.Keys.supabaseAccessToken) {
                await gemini.configure(apiKey: apiKey)
            }
            isReady = true
            AppLogger.ai.info("RustCoreCoordinator: initialized ✓ (API calls now route through proxy)")
        } catch {
            initError = error.localizedDescription
            AppLogger.ai.error("RustCoreCoordinator: init failed — \(error, privacy: .public)")
            // Fall back gracefully: the app still works with pure-Swift implementations
        }
    }
}
#else
// When MeetingFlowCore isn't available yet (pre-build), provide a no-op coordinator
@MainActor
public final class RustCoreCoordinator: ObservableObject {
    public static let shared = RustCoreCoordinator()
    private init() {}
    public let context = ConversationContextManager.shared
    public let gemini = GeminiAPIClient.shared
    public var isReady: Bool = false
    public var initError: String? = nil
    public func initialize() async {}
}
#endif
