import Foundation
import MeetingFlowCore   // Shared Rust core — alternative parsing + dedup

/// Thin façade over the shared core's alternative parser
/// (response_alternatives.rs) — identical on Windows.
struct ResponseAlternativeParser {
    let response: String
    var minimumLength = 20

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
