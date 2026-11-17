import Foundation
import MeetingFlowCore

/// Provider-reported identity and completion status for the response received.
/// Missing fields remain unknown; a requested model is never an attestation.
public struct AIResponseProvenance: Codable, Sendable {
    public let model: String?
    public let provider: String?
    public let finishReason: String?
    public let usedClientFallback: Bool

    static func parse(_ data: Data, usedClientFallback: Bool) -> Self {
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        return Self(model: json?["model"] as? String ?? json?["modelVersion"] as? String, provider: json?["provider"] as? String,
            finishReason: finishReason(in: json),
            usedClientFallback: usedClientFallback)
    }

    static func finishReason(in json: [String: Any]?) -> String? {
        let choice = (json?["choices"] as? [[String: Any]])?.first
        let candidate = (json?["candidates"] as? [[String: Any]])?.first
        return json?["finishReason"] as? String ?? choice?["finish_reason"] as? String ?? candidate?["finishReason"] as? String
    }

    static func hitOutputLimit(_ reason: String?) -> Bool {
        MeetingFlowCore.hitOutputLimit(reason: reason)
    }
}
