import Foundation
import MeetingFlowCore   // Shared Rust core — alternative parsing + dedup

/// Thin façade over the shared core's alternative parser
/// (response_alternatives.rs) — identical on Windows.
struct ResponseAlternativeParser {
    /// Mirrors `DEFAULT_MINIMUM_LENGTH` in the core. Exposed because callers
    /// that seed the parse with an existing answer need to know whether that
    /// answer will survive validation before relying on its position.
    static let defaultMinimumLength = 20

    let response: String
    var minimumLength = ResponseAlternativeParser.defaultMinimumLength

    func validated() -> [String] {
        MeetingFlowCore.parseResponseAlternatives(
            response: response,
            minimumLength: UInt32(max(minimumLength, 0))
        )
    }

    func parse() -> [String] {
        MeetingFlowCore.splitResponseAlternatives(response: response)
    }
}
