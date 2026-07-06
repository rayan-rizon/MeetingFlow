import Foundation

/// Encapsulates context to avoid string-heavy function signatures (Primitive Obsession).
public struct ResponsePostProcessContext {
    public let generatedText: String
    public let turn: ConversationTurn
    public let profile: UserProfile
    public let priorResponse: String?
    
    public init(generatedText: String, turn: ConversationTurn, profile: UserProfile, priorResponse: String?) {
        self.generatedText = generatedText
        self.turn = turn
        self.profile = profile
        self.priorResponse = priorResponse
    }
}

/// Extracted from ResponseManager to improve Cohesion and reduce module size.
public struct ResponseTextProcessor {
    
    public static func finalizeText(context: ResponsePostProcessContext) -> String {
        let rawInvalid = isInvalidGeneratedOutput(context.generatedText)
        var output = ResponseOutputSanitizer.sanitize(context.generatedText).trimmingCharacters(in: .whitespacesAndNewlines)
        
        if rawInvalid || isInvalidGeneratedOutput(output) {
            output = fallbackTextForInvalidOutput(turn: context.turn)
        }
        if context.profile.meetingType == .clientCall {
            output = ensureClientCallClientFirst(output)
            output = ensureClientCallPlainLanguage(output, question: context.turn.text)
        }
        if context.profile.meetingType == .interview,
           context.turn.utteranceIntent == .question,
           context.turn.questionCategory != .smallTalk {
            output = ensureInterviewMinimumDepth(output, question: context.turn.text, minWords: 55)
        }
        if isAmbiguousFollowUpQuestion(context.turn.text) {
            output = ensureAmbiguousFollowUpGrounded(output, priorResponse: context.priorResponse)
        }
        return output
    }
    
    public static func truncateToLastCompleteSentence(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return trimmed }

        var stopIndex = trimmed.endIndex
        let terminatorSet = CharacterSet(charactersIn: ".!?")
        
        for index in trimmed.indices.reversed() {
            let char = trimmed[index]
            if char.unicodeScalars.contains(where: { terminatorSet.contains($0) }) {
                stopIndex = trimmed.index(after: index)
                break
            }
        }
        
        if stopIndex == trimmed.endIndex { return trimmed }
        let subset = trimmed[..<stopIndex].trimmingCharacters(in: .whitespacesAndNewlines)
        return subset.isEmpty ? trimmed : subset
    }
    
    public static func fallbackTextForInvalidOutput(turn: ConversationTurn) -> String {
        if AdaptiveResponsePolicy.isReflectiveFollowUp(turn.text) {
            return "I'm happy to dive deeper into any of these areas. What would be most helpful to explore next?"
        }

        if isRoleplayTurn(turn) {
            return """
            I would start by acknowledging the concern clearly and calmly, then ask one or two questions to understand what went wrong from the customer's point of view. I would avoid defending the product too early. Once I understood the impact, I would restate the issue, offer the next concrete step, and set a clear follow-up expectation so the customer feels heard and sees progress.
            """
        }

        if turn.questionCategory == .technical {
            return "I would first clarify the constraints and the expected outcome, then isolate the biggest risk before proposing a solution. From there I would explain the trade-offs, validate the approach with a small test or measurement, and communicate the next step clearly so the team can move forward without guessing."
        }

        return "I'd be happy to dig into that — give me just a moment."
    }
    
    private static func isRoleplayTurn(_ turn: ConversationTurn) -> Bool {
        if turn.questionCategory == .roleplay { return true }
        let lowered = turn.text.lowercased()
        return lowered.contains("pretend") ||
            lowered.contains("role-play") ||
            lowered.contains("unhappy customer") ||
            lowered.contains("customer who's unhappy")
    }
    
    public static func isInvalidGeneratedOutput(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }

        let patterns = [
            #"^\s*error:"#,
            #"^\s*\[[A-Z0-9_ -]*(ERROR|FAILED|FAILURE|TIMEOUT|RATE_LIMIT)[A-Z0-9_ -]*\]\s*:"#,
            #"^\s*:?\s*No response from .*API"#,
            #"^\s*:?\s*Request failed:"#,
            #"^\s*:?\s*API Error:"#,
            #"^\s*:?\s*Gemini API Error:"#
        ]

        return patterns.contains { pattern in
            trimmed.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
        }
    }
    
    public static func isAmbiguousFollowUpQuestion(_ text: String) -> Bool {
        let lowered = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lowered.contains("other thing") ||
            lowered.contains("what about the other") ||
            lowered == "and?" ||
            lowered == "so?" ||
            lowered == "what about that?"
    }
    
    public static func ensureInterviewMinimumDepth(_ text: String, question: String, minWords: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        guard words < minWords else { return trimmed }

        let questionHint = question.lowercased().contains("distributed")
            ? "In practice, I focus on keeping distributed components observable, failure-tolerant, and easy for the team to operate."
            : "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details."
        return "\(trimmed) \(questionHint)"
    }
    
    public static func ensureAmbiguousFollowUpGrounded(_ text: String, priorResponse: String?) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        if words >= 14 && trimmed.lowercased().contains("other") {
            return trimmed
        }

        let priorSnippet: String
        if let prior = priorResponse, !prior.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let sentence = prior.split(whereSeparator: { ".!?".contains($0) }).first.map(String.init) ?? prior
            priorSnippet = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            priorSnippet = "the previous point"
        }

        return "The other thing I'd add is a practical follow-through on \(priorSnippet.lowercased()): define the next step, owner, and success signal so it translates into action."
    }
    
    public static func ensureClientCallClientFirst(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let firstSentence = trimmed
            .split(whereSeparator: { ".!?".contains($0) })
            .first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let normalizedFirst = firstSentence
            .lowercased()
            .replacingOccurrences(of: "’", with: "'")

        let startsSelfFocused = normalizedFirst.hasPrefix("i ") ||
            normalizedFirst.hasPrefix("i'") ||
            normalizedFirst.hasPrefix("my ") ||
            normalizedFirst.hasPrefix("in my experience")

        guard startsSelfFocused else { return trimmed }
        return reframeClientCallOpening(trimmed)
    }
    
    public static func ensureClientCallPlainLanguage(_ text: String, question: String) -> String {
        var output = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return output }

        let prompt = question.lowercased()

        func replace(_ pattern: String, with replacement: String, allowedBy allowedTerms: [String]) {
            guard !allowedTerms.contains(where: { prompt.contains($0.lowercased()) }) else { return }
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return }
            let range = NSRange(output.startIndex..., in: output)
            output = regex.stringByReplacingMatches(in: output, range: range, withTemplate: replacement)
        }

        replace(#"\blow[- ]latency\b"#, with: "fast", allowedBy: ["latency"])
        replace(#"\bhigh[- ]throughput\b"#, with: "high-capacity", allowedBy: ["throughput"])
        replace(#"\bmicroservices architecture\b"#, with: "a set of smaller services", allowedBy: ["microservices"])
        replace(#"\bdistributed tracing\b"#, with: "request tracking", allowedBy: ["distributed tracing"])
        replace(#"\bevent[- ]driven\b"#, with: "event-based", allowedBy: ["event-driven"])
        replace(#"\bmicroservices\b"#, with: "smaller services", allowedBy: ["microservices"])
        replace(#"\bkafka\b"#, with: "the message system", allowedBy: ["kafka"])
        replace(#"\bkubernetes\b"#, with: "the hosting setup", allowedBy: ["kubernetes"])
        replace(#"\bredis\b"#, with: "the fast cache", allowedBy: ["redis"])
        replace(#"\bcassandra\b"#, with: "the data store", allowedBy: ["cassandra"])
        replace(#"\bgraphql\b"#, with: "the query layer", allowedBy: ["graphql"])
        replace(#"\blatency\b"#, with: "response time", allowedBy: ["latency"])
        replace(#"\bthroughput\b"#, with: "traffic capacity", allowedBy: ["throughput"])
        replace(#"\bsharding\b"#, with: "data splitting", allowedBy: ["sharding"])
        replace(#"\bcqrs\b"#, with: "separate read and write paths", allowedBy: ["cqrs"])
        replace(#"\bsaga\b"#, with: "multi-step recovery plan", allowedBy: ["saga"])
        replace(#"\bgrpc\b"#, with: "service-to-service calls", allowedBy: ["grpc"])
        replace(#"\bterraform\b"#, with: "the infrastructure setup", allowedBy: ["terraform"])
        replace(#"\bhelm\b"#, with: "deployment packaging", allowedBy: ["helm"])
        replace(#"\bistio\b"#, with: "service traffic controls", allowedBy: ["istio"])

        return output
    }
    
    public static func reframeClientCallOpening(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return trimmed }

        let opener = "Absolutely — the key thing for your situation is keeping the outcome practical and reliable."
        if let firstStop = trimmed.firstIndex(where: { ".!?".contains($0) }) {
            let remainderStart = trimmed.index(after: firstStop)
            let remainder = trimmed[remainderStart...].trimmingCharacters(in: .whitespacesAndNewlines)
            if remainder.isEmpty {
                return opener
            }
            return "\(opener) \(remainder)"
        }
        return opener
    }
}
