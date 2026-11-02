import Foundation

actor LiveTurnDecisionClient {
    static let shared = LiveTurnDecisionClient()

    private struct RequestBody: Encodable {
        let text: String
        let phase: LiveTurnDecisionPhase
        let localIntent: String
        let localCategory: String
        let recentTurns: [LiveTurnDecisionContext.Turn]
        let meetingType: String
        /// Omitted when empty: the server validates what is sent.
        let userName: String?
        let lastAnswered: String?
        let supportingContext: String?

        enum CodingKeys: String, CodingKey {
            case text, phase
            case localIntent = "local_intent"
            case localCategory = "local_category"
            case recentTurns = "recent_turns"
            case meetingType = "meeting_type"
            case userName = "user_name"
            case lastAnswered = "last_answered"
            case supportingContext = "supporting_context"
        }
    }

    private struct ResponseBody: Decodable {
        let route: LiveTurnRoute
        let confidence: Double
        let category: String?
        let categoryConfidence: Double?
        let model: String

        enum CodingKeys: String, CodingKey {
            case route, confidence, category, model
            case categoryConfidence = "category_confidence"
        }
    }

    private let session: URLSession
    /// When the proxy last returned a verdict; a function that just answered is warm.
    private var lastVerdictAt: Date?

    /// How long a verdict may take.
    ///
    /// A finished turn waits for the verdict rather than going silent: the
    /// server's own Jev deadline is 5s, and a cold function start measured 2.6s
    /// before it; 4s dropped real replies on the first turn. Once the function
    /// has answered within `warmWindow`, there is no cold start left to wait
    /// for, and a timeout falls back to the local router, which ignores the
    /// pushback statements only Jev answers. So the warm budget still covers
    /// the worst admission stall measured on the proxy (3.3s) plus Jev itself.
    nonisolated static func requestTimeout(
        phase: LiveTurnDecisionPhase,
        lastVerdictAt: Date?,
        now: Date = Date()
    ) -> TimeInterval {
        if phase == .partial { return 2.5 }
        guard let lastVerdictAt, now.timeIntervalSince(lastVerdictAt) < warmWindow else { return 6.5 }
        return 4.5
    }

    nonisolated static let warmWindow: TimeInterval = 120

    init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 6.5
            configuration.timeoutIntervalForResource = 7
            configuration.waitsForConnectivity = false
            self.session = URLSession(configuration: configuration)
        }
    }

    func decide(
        text: String,
        phase: LiveTurnDecisionPhase,
        analysis: TurnIntentAnalysis,
        context: LiveTurnDecisionContext = .empty
    ) async throws -> LiveTurnDecision {
        let token = try await SupabaseService.shared.getAccessToken()
        var request = URLRequest(url: SupabaseService.proxyURL)
        request.httpMethod = "POST"
        request.timeoutInterval = Self.requestTimeout(phase: phase, lastVerdictAt: lastVerdictAt)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setDeviceIdentity()
        request.setValue(SupabaseService.getAnonKey(), forHTTPHeaderField: "apikey")
        request.setValue("openrouter_decision", forHTTPHeaderField: "x-request-type")
        request.setValue(LiveTurnDecision.jevModel, forHTTPHeaderField: "x-model")
        request.setValue(phase == .partial ? "background" : "interactive", forHTTPHeaderField: "x-request-priority")
        let profileID = await MainActor.run {
            ProfileManager.shared.activeProfile.id.uuidString.lowercased()
        }
        if Self.isCompatibleProfileIdentifier(profileID) {
            request.setValue(profileID, forHTTPHeaderField: "x-profile-id")
        }
        request.httpBody = try JSONEncoder().encode(RequestBody(
            text: text,
            phase: phase,
            localIntent: analysis.intent.rawValue,
            localCategory: analysis.category.rawValue,
            recentTurns: context.recentTurns,
            meetingType: context.meetingType,
            userName: context.userName.isEmpty ? nil : context.userName,
            lastAnswered: context.lastAnswered.isEmpty ? nil : context.lastAnswered,
            supportingContext: context.supportingContext.isEmpty ? nil : context.supportingContext
        ))

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw AppError.apiResponseMalformed
        }
        guard (200...299).contains(http.statusCode) else {
            throw AIProxyClient.proxyError(
                status: http.statusCode,
                body: data,
                retryAfterHeader: http.value(forHTTPHeaderField: "Retry-After")
            )
        }
        let decision = try Self.decode(data)
        lastVerdictAt = Date()
        return decision
    }

    static func decode(_ data: Data) throws -> LiveTurnDecision {
        let body = try JSONDecoder().decode(ResponseBody.self, from: data)
        let category = body.category.flatMap(QuestionCategory.init(rawValue:))
        guard body.confidence.isFinite, (0...1).contains(body.confidence) else {
            throw AppError.apiResponseMalformed
        }
        return LiveTurnDecision(
            route: body.route,
            confidence: body.confidence,
            category: category,
            categoryConfidence: body.categoryConfidence,
            model: body.model
        )
    }

    /// The edge proxy accepts RFC 9562 UUID versions 1–8. Older local test
    /// fixtures and a few pre-profile installs used deterministic IDs with a
    /// zero version nibble; omitting the optional header lets the proxy use its
    /// legacy profile slot instead of rejecting an otherwise valid turn.
    static func isCompatibleProfileIdentifier(_ value: String) -> Bool {
        let characters = Array(value.lowercased())
        guard characters.count == 36,
              characters[8] == "-", characters[13] == "-",
              characters[18] == "-", characters[23] == "-",
              "12345678".contains(characters[14]),
              "89ab".contains(characters[19]) else { return false }
        return characters.enumerated().allSatisfy { index, character in
            [8, 13, 18, 23].contains(index) || character.isHexDigit
        }
    }
}
