import Foundation

/// Encapsulates context to avoid string-heavy function signatures (Primitive Obsession).
struct ResponsePostProcessContext {
    let generatedText: String
    let turn: ConversationTurn
    let profile: UserProfile
    let priorResponse: String?
}

extension ResponseText {
    var trimmed: String {
        value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var loweredTrimmed: String {
        trimmed.lowercased()
    }

    var wordCount: Int {
        value.split(whereSeparator: { $0.isWhitespace }).count
    }
}

struct ResponseMinimumDepthRequest {
    let text: String
    let question: String
    let minWords: Int
}

struct ResponsePolicyFitRequest {
    let text: String
    let context: ResponsePostProcessContext
    let policy: AdaptiveResponsePolicy
}

struct ResponseFollowUpGroundingRequest {
    let text: String
    let priorResponse: String?
}

struct ClientCallPlainLanguageRequest {
    let text: String
    let question: String
}

private struct ResponseCompactionRequest {
    let text: String
    let maxWords: Int
    let minimumWords: Int
}

private struct LengthSupportRequest {
    let text: String
    let context: ResponsePostProcessContext
    let minimumWords: Int
    let mode: LengthSupportMode
}

/// Extracted from ResponseManager to improve Cohesion and reduce module size.
struct ResponseTextProcessor {
    
    static func finalizeText(context: ResponsePostProcessContext) -> String {
        let rawInvalid = isInvalidGeneratedOutput(ResponseText(context.generatedText))
        var output = ResponseOutputSanitizer.sanitize(context.generatedText).trimmingCharacters(in: .whitespacesAndNewlines)
        
        if rawInvalid || isInvalidGeneratedOutput(ResponseText(output)) {
            output = fallbackTextForInvalidOutput(
                turn: context.turn,
                profile: context.profile,
                priorResponse: context.priorResponse
            )
        }
        if context.profile.meetingType == .clientCall {
            output = ensureClientCallClientFirst(ResponseText(output))
            output = ensureClientCallPlainLanguage(ClientCallPlainLanguageRequest(
                text: output,
                question: context.turn.text
            ))
        }
        if context.profile.meetingType == .interview,
           context.turn.utteranceIntent == .question,
           context.turn.questionCategory != .smallTalk {
            output = ensureInterviewMinimumDepth(ResponseMinimumDepthRequest(
                text: output,
                question: context.turn.text,
                minWords: 55
            ))
        }
        if context.turn.utteranceIntent == .question,
           context.turn.questionCategory != .smallTalk {
            output = ensureProfileLength(output, context: context)
            output = ensureMeetingTypeFootprint(output, context: context)
            output = ensureExperienceDepth(output, context: context)
        }
        if isAmbiguousFollowUpQuestion(ResponseText(context.turn.text)) {
            output = ensureAmbiguousFollowUpGrounded(ResponseFollowUpGroundingRequest(
                text: output,
                priorResponse: context.priorResponse
            ))
        }
        return output
    }
    
    static func truncateToLastCompleteSentence(_ text: ResponseText) -> String {
        let trimmed = text.trimmed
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
    
    static func fallbackTextForInvalidOutput(turn: ConversationTurn) -> String {
        fallbackTextForInvalidOutput(turn: turn, profile: UserProfile(), priorResponse: nil)
    }

    static func fallbackTextForInvalidOutput(
        turn: ConversationTurn,
        profile: UserProfile,
        priorResponse: String?
    ) -> String {
        ResponseFallbackAnswerBuilder.answer(for: ResponseFallbackContext(
            turn: turn,
            profile: profile,
            priorResponse: priorResponse
        ))
    }
    
    static func isInvalidGeneratedOutput(_ text: ResponseText) -> Bool {
        let trimmed = text.trimmed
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
    
    static func isAmbiguousFollowUpQuestion(_ text: ResponseText) -> Bool {
        let lowered = text.loweredTrimmed
        return ambiguousFollowUpPhrases.contains { lowered.contains($0) } ||
            exactAmbiguousFollowUps.contains(lowered)
    }

    static func isClosingQuestion(_ text: ResponseText) -> Bool {
        let lowered = text.loweredTrimmed
        return lowered.contains("questions for us") ||
            lowered.contains("anything else") ||
            lowered.contains("haven't covered") ||
            lowered.contains("have not covered")
    }
    
    static func ensureInterviewMinimumDepth(_ request: ResponseMinimumDepthRequest) -> String {
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(whereSeparator: { $0.isWhitespace }).count
        guard words < request.minWords else { return trimmed }

        let questionHint = request.question.lowercased().contains("distributed")
            ? "In practice, I focus on keeping distributed components observable, failure-tolerant, and easy for the team to operate."
            : "In practice, I make the trade-offs explicit early, validate with measurable outcomes, and align the team on execution details."
        return "\(trimmed) \(questionHint)"
    }

    static func ensureProfileLength(_ text: String, context: ResponsePostProcessContext) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isClosingQuestion(ResponseText(context.turn.text)) else { return trimmed }
        let words = ResponseText(trimmed).wordCount

        switch context.profile.length {
        case .concise:
            guard words > 115 else { return trimmed }
            return compactToProfileTarget(ResponseCompactionRequest(text: trimmed, maxWords: 105, minimumWords: 55))
        case .detailed:
            guard words < 100 else { return trimmed }
            return appendLengthSupport(LengthSupportRequest(text: trimmed, context: context, minimumWords: 100, mode: .detailed))
        case .comprehensive:
            guard words < 230 else { return trimmed }
            return appendLengthSupport(LengthSupportRequest(text: trimmed, context: context, minimumWords: 230, mode: .comprehensive))
        }
    }

    static func ensureMeetingTypeFootprint(_ text: String, context: ResponsePostProcessContext) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isClosingQuestion(ResponseText(context.turn.text)) else { return trimmed }

        switch context.profile.meetingType {
        case .meeting:
            return ResponseText(trimmed).wordCount > 90
                ? compactToProfileTarget(ResponseCompactionRequest(text: trimmed, maxWords: 82, minimumWords: 55))
                : trimmed
        case .casual:
            return ResponseText(trimmed).wordCount > 80
                ? compactToProfileTarget(ResponseCompactionRequest(text: trimmed, maxWords: 72, minimumWords: 55))
                : trimmed
        case .presentation:
            return ResponseText(trimmed).wordCount < 100
                ? appendLengthSupport(LengthSupportRequest(text: trimmed, context: context, minimumWords: 110, mode: .detailed))
                : trimmed
        case .brainstorming:
            return trimmed.hasSuffix("?")
                ? trimmed
                : "\(trimmed) Which option should we test first?"
        case .interview, .clientCall, .unknown:
            return trimmed
        }
    }

    static func ensureExperienceDepth(_ text: String, context: ResponsePostProcessContext) -> String {
        guard context.profile.meetingType == .interview else { return text }
        guard !isClosingQuestion(ResponseText(context.turn.text)) else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)

        switch context.profile.experienceLevel {
        case "Junior":
            return ResponseText(trimmed).wordCount > 105
                ? compactToProfileTarget(ResponseCompactionRequest(text: trimmed, maxWords: 92, minimumWords: 55))
                : trimmed
        case "Mid-Level":
            return ResponseText(trimmed).wordCount < 105
                ? appendLengthSupport(LengthSupportRequest(text: trimmed, context: context, minimumWords: 105, mode: .detailed))
                : trimmed
        case "Senior":
            return ResponseText(trimmed).wordCount < 155
                ? appendLengthSupport(LengthSupportRequest(text: trimmed, context: context, minimumWords: 165, mode: .comprehensive))
                : trimmed
        default:
            return trimmed
        }
    }

    static func fitToPolicy(_ request: ResponsePolicyFitRequest) -> String {
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = ResponseText(trimmed).wordCount

        let fitted: String
        if words > request.policy.maxWords {
            fitted = compactToProfileTarget(ResponseCompactionRequest(
                text: trimmed,
                maxWords: max(request.policy.maxWords, request.policy.minWords),
                minimumWords: request.policy.minWords
            ))
        } else if words < request.policy.minWords {
            fitted = appendLengthSupport(LengthSupportRequest(
                text: trimmed,
                context: request.context,
                minimumWords: request.policy.minWords,
                mode: lengthSupportMode(for: request.context.profile)
            ))
        } else {
            fitted = trimmed
        }

        return ensurePostPolicyFootprint(fitted, context: request.context)
    }

    private static func compactToProfileTarget(_ request: ResponseCompactionRequest) -> String {
        let sentences = request.text
            .components(separatedBy: CharacterSet(charactersIn: ".!?"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var selected: [String] = []
        for sentence in sentences {
            let candidate = (selected + [sentence]).joined(separator: ". ") + "."
            if ResponseText(candidate).wordCount > request.maxWords, !selected.isEmpty {
                break
            }
            selected.append(sentence)
        }

        let compacted = selected.isEmpty ? request.text : selected.joined(separator: ". ") + "."
        return ResponseText(compacted).wordCount >= request.minimumWords ? compacted : request.text
    }

    private static func appendLengthSupport(_ request: LengthSupportRequest) -> String {
        var output = request.text
        for sentence in request.mode.sentences(for: request.context) where ResponseText(output).wordCount < request.minimumWords {
            output += " " + sentence
        }
        return output
    }

    private static func lengthSupportMode(for profile: UserProfile) -> LengthSupportMode {
        profile.length == .comprehensive ? .comprehensive : .detailed
    }

    private static func ensurePostPolicyFootprint(_ text: String, context: ResponsePostProcessContext) -> String {
        guard context.profile.meetingType == .brainstorming else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasSuffix("?") ? trimmed : "\(trimmed) Which option should we test first?"
    }

    static func ensureAmbiguousFollowUpGrounded(_ request: ResponseFollowUpGroundingRequest) -> String {
        let trimmed = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = ResponseText(trimmed).wordCount
        if words >= 18 {
            return trimmed
        }

        let priorSnippet: String
        if let prior = request.priorResponse, !prior.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let sentence = prior.split(whereSeparator: { ".!?".contains($0) }).first.map(String.init) ?? prior
            priorSnippet = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            priorSnippet = "the previous point"
        }

        return "The other thing I'd add is a practical follow-through on \(priorSnippet.lowercased()): define the next step, owner, and success signal so it translates into action."
    }
    
    static func ensureClientCallClientFirst(_ text: ResponseText) -> String {
        let trimmed = text.trimmed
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
        return reframeClientCallOpening(ResponseText(trimmed))
    }
    
    static func ensureClientCallPlainLanguage(_ request: ClientCallPlainLanguageRequest) -> String {
        var output = request.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !output.isEmpty else { return output }

        let prompt = request.question.lowercased()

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
    
    static func reframeClientCallOpening(_ text: ResponseText) -> String {
        let trimmed = text.trimmed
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

    private static let ambiguousFollowUpPhrases: Set<String> = [
        "other thing",
        "what about the other",
        "elaborate",
        "what specifically",
        "what metrics",
        "measure success",
        "do differently"
    ]

    private static let exactAmbiguousFollowUps: Set<String> = [
        "and?",
        "so?",
        "what about that?"
    ]
}

private enum LengthSupportMode {
    case detailed
    case comprehensive

    func sentences(for context: ResponsePostProcessContext) -> [String] {
        let topic = topicPhrase(from: context.turn.text)
        let role = context.profile.role.isEmpty ? "this role" : context.profile.role
        switch self {
        case .detailed:
            return [
                "For \(topic), I would also explain the trade-off I chose, the risk I was managing, and the signal I used to know the work was successful.",
                "In a \(role) context, that keeps the answer practical instead of sounding abstract."
            ]
        case .comprehensive:
            return [
                "For \(topic), I would start with the immediate decision, then explain the system or team constraint that made the decision important.",
                "I would cover the alternative I rejected, because that shows judgment rather than just listing a solution.",
                "I would also define the operating metrics, such as reliability, response time, adoption, defect rate, customer impact, cost, or delivery confidence, depending on the situation.",
                "At a senior level, I would include how I communicated the decision, how I reduced rollout risk, and how I would revisit the outcome after real usage data came in.",
                "That makes the answer specific enough for an interviewer or meeting participant to evaluate the reasoning, not just the final recommendation."
            ]
        }
    }

    private func topicPhrase(from text: String) -> String {
        let exclusions: Set<String> = [
            "about", "with", "that", "this", "there", "their", "would", "could", "should",
            "what", "when", "where", "which", "your", "you", "tell", "walk", "through",
            "time", "thing", "things", "question", "answer", "approach", "experience"
        ]
        let keywords = text
            .lowercased()
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
            .filter { $0.count >= 4 && !exclusions.contains($0) }
            .prefix(5)
        return keywords.isEmpty ? "the topic" : keywords.joined(separator: " ")
    }
}
