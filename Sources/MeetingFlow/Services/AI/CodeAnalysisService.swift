import Foundation
import MeetingFlowCore   // Shared Rust core — prompts + response parsing

// MARK: - Code Problem Types

/// Categorization of detected coding problems.
public enum CodeProblemType: String, Codable, Sendable {
    case algorithm = "algorithm"
    case dataStructure = "data_structure"
    case systemDesign = "system_design"
    case sql = "sql"
    case debugging = "debugging"
    case general = "general"

    public var displayName: String {
        switch self {
        case .algorithm:     return "Algorithm"
        case .dataStructure: return "Data Structure"
        case .systemDesign:  return "System Design"
        case .sql:           return "SQL"
        case .debugging:     return "Debugging"
        case .general:       return "General"
        }
    }

    public var icon: String {
        switch self {
        case .algorithm:     return "function"
        case .dataStructure: return "list.bullet.indent"
        case .systemDesign:  return "server.rack"
        case .sql:           return "tablecells"
        case .debugging:     return "ladybug"
        case .general:       return "chevron.left.forwardslash.chevron.right"
        }
    }
}

// MARK: - Analysis Result

/// Result from analyzing a screenshot for code content.
public struct CodeAnalysisResult: Sendable, Equatable {
    public let containsCode: Bool
    public let screenContext: String        // General description of what's on screen
    public let problemStatement: String     // Extracted problem (empty if no code)
    public let extractedCode: String        // Any code found in the screenshot
    public let language: String             // Detected programming language
    public let problemType: CodeProblemType
    public let constraints: String          // Any mentioned constraints
    /// Input/output examples shown on screen, verbatim, joined with " | ".
    public var examples: String = ""
}

// MARK: - Code Solution

/// AI-generated solution for a detected coding problem.
public struct CodeSolution: Sendable, Equatable {
    public let code: String
    public let language: String
    public let explanation: String
    public let timeComplexity: String
    public let spaceComplexity: String
    public let approach: String
    /// Edge cases and how the code handles each.
    public var edgeCases: [String] = []
    /// One line per on-screen example: the traced result and whether it matched.
    public var checks: [String] = []
    /// For a bug fix: what changed in the user's code and why.
    public var changes: String = ""
    /// Runnable `CALL ==> EXPECTED` checks the model wrote for the examples.
    public var tests: [String] = []
    /// What actually ran the examples ("Ran with Python 3.12.4"). Empty means
    /// `checks` are only what the model says it traced by hand.
    public var verifiedBy: String = ""

    /// Checks the model reported as matching. Counted in the shared core so
    /// the badge means the same thing on macOS and Windows.
    public var passingCheckCount: Int {
        Int(MeetingFlowCore.codeSolutionPassingCheckCount(solution: toRust()))
    }
}

// MARK: - Coding language preference

/// The language solutions are written in. "auto" follows the screen.
///
/// Stored as a plain string so the shared core's resolution rule
/// (`resolveSolutionLanguage`) is the only place that interprets it.
/// The master switch for solving. Off: a capture is still read and explained,
/// but no solution is written, so no second request is made.
public enum CodingSupport {
    public static let defaultsKey = "codingSupportEnabled"

    public static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: defaultsKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }
}

public enum CodingLanguagePreference {
    public static let defaultsKey = "codingLanguagePreference"
    public static let auto = "auto"

    /// What the panel's language menu offers, most common interview languages first.
    public static let choices = [
        "Python", "Java", "C++", "JavaScript", "TypeScript", "Go", "C#", "Kotlin", "Swift", "Rust", "C", "Ruby", "SQL",
    ]

    public static var current: String {
        get { UserDefaults.standard.string(forKey: defaultsKey) ?? auto }
        set { UserDefaults.standard.set(newValue, forKey: defaultsKey) }
    }

    public static func resolved(for analysis: CodeAnalysisResult) -> String {
        MeetingFlowCore.resolveSolutionLanguage(
            screenLanguage: analysis.language,
            preferredLanguage: current,
            problemType: analysis.problemType.toRust()
        )
    }
}

// MARK: - Capture billing

/// The one place that decides whether a capture request may be sent.
///
/// The server is the boundary for credits; these checks exist so the app never
/// fires a request it already knows will be refused, and so the refusal text
/// is the same whichever button started it. Grabbing pixels is free — only a
/// request that reaches the AI proxy is gated and counted.
@MainActor
enum CaptureBilling {
    enum Kind {
        /// A vision request: the screenshot itself is uploaded.
        case vision
        /// A text request built from an earlier reading (solution, follow-up).
        case text
    }

    static func blockReason(for kind: Kind) -> String? {
        let subscription = SubscriptionService.shared
        if !subscription.canUseVision { return subscription.visionUnavailableReason }
        if !subscription.canStartBillableRequest { return subscription.outOfCreditsMessage }
        switch kind {
        case .vision:
            if !subscription.canCapture { return "Screen capture is cooling down. Try again in a moment." }
            if !subscription.canPerformAction("capture") { return "You've captured a lot this hour. Take a short break or upgrade." }
        case .text:
            if !subscription.canPerformAction("regeneration") { return "You've asked a lot this hour. Take a short break or upgrade." }
        }
        return nil
    }

    /// Count a request that is about to be sent. Cache hits never get here.
    static func record(_ kind: Kind) {
        let subscription = SubscriptionService.shared
        switch kind {
        case .vision:
            subscription.recordCapture()
            subscription.recordAction("capture")
        case .text:
            subscription.recordAction("regeneration")
        }
    }
}

// MARK: - CodeAnalysisService

/// Runs the capture requests: one vision call to read the screen, then text
/// calls for a solution and follow-ups. Holds no presentation state — the view
/// model owns what is shown, so a request can finish for a capture the user
/// has already paged away from without overwriting the one on screen.
///
/// Every request is wrapped in `beginMeteredAIRequest` / `finishMeteredAIRequest`,
/// which is what makes the credit display reconcile with the server after each
/// one — including cancelled and failed requests, which the proxy may still
/// have settled.
@MainActor
public final class CodeAnalysisService: ObservableObject {

    public static let shared = CodeAnalysisService(transport: LiveAnswerTransport())

    init(transport: any AnswerTransport) {
        self.transport = transport
    }

    public enum CaptureRequestError: LocalizedError {
        case blocked(String)
        case nothingToSolve

        public var errorDescription: String? {
            switch self {
            case .blocked(let reason): return reason
            case .nothingToSolve: return "Nothing on that screen to solve."
            }
        }
    }

    private let transport: any AnswerTransport

    /// What the model has read off screens this session.
    ///
    /// See ``CaptureReadingCache`` for why a hit needs both visual similarity
    /// and recency.
    private var readingCache = CaptureReadingCache()

    /// Vision output ceiling. The proxy clamps every request at 2,048; reading a
    /// long problem plus its starter code ran past the old 1,024 and arrived cut
    /// off. Billing settles on what the model actually wrote, not the ceiling.
    static let visionMaxOutputTokens = 2_048
    /// Solution output ceiling — the proxy's maximum.
    static let solutionMaxOutputTokens = 2_048

    // MARK: - Reading

    /// Reads a capture (one window, an area, or several stacked screenshots) and
    /// returns what a prepared participant would take from it.
    ///
    /// A screen that has not visibly changed is served from the session cache
    /// with no request and no charge.
    func analyzeScreenshot(
        imageBase64: String,
        imageCount: Int = 1,
        precomputedSignature: CaptureSignature?,
        onRetry: @escaping @MainActor () -> Void = {}
    ) async throws -> ScreenAnalysis {
        let signature = precomputedSignature ?? CaptureSignature(base64JPEG: imageBase64)
        if let signature, let cached = readingCache.reading(for: signature) {
            AppLogger.ai.info("Screen analysis served from session cache — no request made")
            return cached
        }

        if let reason = CaptureBilling.blockReason(for: .vision) { throw CaptureRequestError.blocked(reason) }
        CaptureBilling.record(.vision)

        let metered = SubscriptionService.shared.beginMeteredAIRequest()
        defer { SubscriptionService.shared.finishMeteredAIRequest(metered) }

        let count = UInt32(max(1, imageCount))
        let response = try await transport.generateWithImage(
            prompt: MeetingFlowCore.buildScreenInsightPromptFor(imageCount: count),
            imageBase64: imageBase64,
            systemInstruction: nil,
            temperature: 0.1,
            maxOutputTokens: Self.visionMaxOutputTokens
        )
        var result = MeetingFlowCore.parseScreenInsightResponse(response: response).toSwift()
        // A refusal or a prose reply parses to nothing. Ask once more, with a
        // prompt that says what was missed, before telling the user it failed.
        if MeetingFlowCore.screenReadNeedsRetry(analysis: result.toRust()) {
            AppLogger.ai.info("Screen analysis came back empty — retrying once")
            onRetry()
            try Task.checkCancellation()
            let second = try await transport.generateWithImage(
                prompt: MeetingFlowCore.buildScreenInsightRetryPrompt(imageCount: count),
                imageBase64: imageBase64,
                systemInstruction: nil,
                temperature: 0.1,
                maxOutputTokens: Self.visionMaxOutputTokens
            )
            let retried = MeetingFlowCore.parseScreenInsightResponse(response: second).toSwift()
            if retried.hasInsight { result = retried }
        }
        if let signature, result.hasInsight { readingCache.store(result, for: signature) }
        AppLogger.ai.info("Screen analysis: kind=\(result.kind.rawValue) points=\(result.keyPoints.count) solvable=\(result.warrantsSolutionCall) images=\(imageCount)")
        return result
    }

    // MARK: - Solving

    /// Streams a solution for a code problem. `onPartial` receives the solution
    /// re-parsed as tokens arrive, so the approach shows within a second and the
    /// code grows line by line.
    func streamSolution(
        for analysis: CodeAnalysisResult,
        language: String,
        onPartial: @escaping @MainActor (CodeSolution) -> Void
    ) async throws -> CodeSolution {
        guard analysis.containsCode,
              !analysis.problemStatement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            // Code on screen is not a problem to solve; never bill for "none".
            throw CaptureRequestError.nothingToSolve
        }
        let prompt = MeetingFlowCore.buildCodeSolutionPromptWith(analysis: analysis.toRust(), preferredLanguage: language)
        let system = MeetingFlowCore.buildCodeSolutionSystemInstruction(role: ProfileManager.shared.activeProfile.role)
        return try await streamCodeResponse(
            prompt: prompt, system: system, language: language,
            maxOutputTokens: Self.solutionMaxOutputTokens, onPartial: onPartial
        )
    }

    // MARK: - Follow-ups

    enum FollowUpOutput {
        case solution(CodeSolution)
        case note(String)
    }

    /// Runs one follow-up as a text request built from the existing reading.
    /// Code-producing actions stream a new solution; the rest stream a note.
    func streamFollowUp(
        _ action: MeetingFlowCore.CaptureFollowUp,
        analysis: ScreenAnalysis,
        solution: CodeSolution?,
        language: String,
        onSolution: @escaping @MainActor (CodeSolution) -> Void,
        onNote: @escaping @MainActor (String) -> Void
    ) async throws -> FollowUpOutput {
        let producesCode = MeetingFlowCore.captureFollowUpProducesCode(action: action)
        let prompt = MeetingFlowCore.buildCaptureFollowUpPrompt(
            analysis: analysis.toRust(), solution: solution?.toRust(), action: action, language: language
        )
        let system = MeetingFlowCore.buildCaptureFollowUpSystemInstruction(
            role: ProfileManager.shared.activeProfile.role, producesCode: producesCode
        )
        let ceiling = Int(MeetingFlowCore.captureFollowUpMaxOutputTokens(action: action))
        if producesCode {
            let solution = try await streamCodeResponse(
                prompt: prompt, system: system, language: language, maxOutputTokens: ceiling, onPartial: onSolution
            )
            return .solution(solution)
        }
        let text = try await streamText(prompt: prompt, system: system, maxOutputTokens: ceiling, onPartial: onNote)
        return .note(text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    // MARK: - Streaming plumbing

    private func streamCodeResponse(
        prompt: String,
        system: String,
        language: String,
        maxOutputTokens: Int,
        onPartial: @escaping @MainActor (CodeSolution) -> Void
    ) async throws -> CodeSolution {
        let raw = try await streamText(prompt: prompt, system: system, maxOutputTokens: maxOutputTokens) { partial in
            onPartial(Self.parseSolution(partial, language: language))
        }
        let solution = Self.parseSolution(raw, language: language)
        AppLogger.ai.info("Solution streamed: \(raw.count) chars, checks \(solution.passingCheckCount)/\(solution.checks.count)")
        return solution
    }

    /// One metered, gated, streaming text request.
    ///
    /// Partial updates are throttled: re-parsing on every token is cheap, but
    /// redrawing a syntax-highlighted code view on every token is not.
    private func streamText(
        prompt: String,
        system: String,
        maxOutputTokens: Int,
        onPartial: @escaping @MainActor (String) -> Void
    ) async throws -> String {
        if let reason = CaptureBilling.blockReason(for: .text) { throw CaptureRequestError.blocked(reason) }
        CaptureBilling.record(.text)

        let metered = SubscriptionService.shared.beginMeteredAIRequest()
        defer { SubscriptionService.shared.finishMeteredAIRequest(metered) }

        // Code solutions follow the user's pick: Claude Sonnet is the model
        // Premium users choose for exactly this.
        let model = SubscriptionService.shared.selectedAnswerModel
        let stream = await transport.stream(
            prompt: prompt,
            systemInstruction: system,
            model: model,
            temperature: 0.2,
            maxOutputTokens: maxOutputTokens,
            topP: nil,
            topK: nil,
            useAdaptiveModel: false
        )
        var text = ""
        var lastFlush = Date.distantPast
        for try await event in stream {
            try Task.checkCancellation()
            guard case .token(let token) = event else { continue }
            text += token
            if Date().timeIntervalSince(lastFlush) >= 0.08 {
                lastFlush = Date()
                onPartial(text)
            }
        }
        onPartial(text)
        return text
    }

    static func parseSolution(_ response: String, language: String) -> CodeSolution {
        MeetingFlowCore.parseCodeSolutionResponse(response: response, language: language).toSwift()
    }

    // MARK: - Cache

    /// Drops every cached reading of the user's screen.
    ///
    /// Dismissing the panel should not force the next capture of the same
    /// window to be paid for again, but ending a meeting must leave nothing behind.
    public func clearAnalysisCache() {
        readingCache.removeAll()
    }
}

// MARK: - Follow-up presentation

extension MeetingFlowCore.CaptureFollowUp {
    var label: String { MeetingFlowCore.captureFollowUpLabel(action: self) }
    var iconName: String { MeetingFlowCore.captureFollowUpIconName(action: self) }
    var producesCode: Bool { MeetingFlowCore.captureFollowUpProducesCode(action: self) }
}

// MARK: - Core type conversions

extension CodeProblemType {
    func toRust() -> MeetingFlowCore.CodeProblemType {
        switch self {
        case .algorithm:     return .algorithm
        case .dataStructure: return .dataStructure
        case .systemDesign:  return .systemDesign
        case .sql:           return .sql
        case .debugging:     return .debugging
        case .general:       return .general
        }
    }
}

extension MeetingFlowCore.CodeProblemType {
    func toSwift() -> CodeProblemType {
        switch self {
        case .algorithm:     return .algorithm
        case .dataStructure: return .dataStructure
        case .systemDesign:  return .systemDesign
        case .sql:           return .sql
        case .debugging:     return .debugging
        case .general:       return .general
        }
    }
}

extension CodeAnalysisResult {
    func toRust() -> MeetingFlowCore.CodeAnalysisResult {
        MeetingFlowCore.CodeAnalysisResult(
            containsCode: containsCode,
            screenContext: screenContext,
            problemStatement: problemStatement,
            extractedCode: extractedCode,
            language: language,
            problemType: problemType.toRust(),
            constraints: constraints,
            examples: examples
        )
    }
}

extension MeetingFlowCore.CodeAnalysisResult {
    func toSwift() -> CodeAnalysisResult {
        CodeAnalysisResult(
            containsCode: containsCode,
            screenContext: screenContext,
            problemStatement: problemStatement,
            extractedCode: extractedCode,
            language: language,
            problemType: problemType.toSwift(),
            constraints: constraints,
            examples: examples
        )
    }
}

extension MeetingFlowCore.CodeSolution {
    func toSwift() -> CodeSolution {
        CodeSolution(
            code: code,
            language: language,
            explanation: explanation,
            timeComplexity: timeComplexity,
            spaceComplexity: spaceComplexity,
            approach: approach,
            edgeCases: edgeCases,
            checks: checks,
            changes: changes,
            tests: tests,
            verifiedBy: verifiedBy
        )
    }
}

extension CodeSolution {
    func toRust() -> MeetingFlowCore.CodeSolution {
        MeetingFlowCore.CodeSolution(
            code: code,
            language: language,
            explanation: explanation,
            timeComplexity: timeComplexity,
            spaceComplexity: spaceComplexity,
            approach: approach,
            edgeCases: edgeCases,
            checks: checks,
            changes: changes,
            tests: tests,
            verifiedBy: verifiedBy
        )
    }
}
