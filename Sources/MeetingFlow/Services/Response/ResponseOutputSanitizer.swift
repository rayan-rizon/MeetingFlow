import Foundation
import MeetingFlowCore

/// Strips internal model reasoning and unresolved template placeholders
/// from response text before it reaches the UI layer.
enum ResponseOutputSanitizer {

    /// Sanitize model output before it reaches the UI. Delegates to the shared
    /// Rust core (byte-exact, golden-gated).
    static func sanitize(_ text: String) -> String {
        MeetingFlowCore.sanitizeResponseOutput(text: text)
    }
}
