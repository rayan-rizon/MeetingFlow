import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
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
public struct CodeAnalysisResult: Sendable {
    public let containsCode: Bool
    public let screenContext: String        // General description of what's on screen
    public let problemStatement: String     // Extracted problem (empty if no code)
    public let extractedCode: String        // Any code found in the screenshot
    public let language: String             // Detected programming language
    public let problemType: CodeProblemType
    public let constraints: String          // Any mentioned constraints
}

// MARK: - Code Solution

/// AI-generated solution for a detected coding problem.
public struct CodeSolution: Sendable {
    public let code: String
    public let language: String
    public let explanation: String
    public let timeComplexity: String
    public let spaceComplexity: String
    public let approach: String
}

// MARK: - CodeAnalysisService

/// Analyzes screenshot content for code/problems and generates solutions.
/// Uses GPT-5.6 Luna vision through the existing authenticated proxy.
@MainActor
public final class CodeAnalysisService: ObservableObject {

    // MARK: - Singleton

    public static let shared = CodeAnalysisService()
    private init() {}

    // MARK: - Published State

    @Published public private(set) var isAnalyzing: Bool = false
    @Published public private(set) var isSolvingCode: Bool = false
    @Published public private(set) var screenAnalysis: ScreenAnalysis?
    @Published public private(set) var solution: CodeSolution?
    @Published public private(set) var solutionStreamText: String = ""
    @Published public private(set) var errorMessage: String?

    /// The code detail of the current analysis, or nil when the screen was not code.
    public var analysisResult: CodeAnalysisResult? {
        guard let screenAnalysis, screenAnalysis.kind == .code else { return nil }
        return screenAnalysis.code
    }

    // MARK: - Private

    private let apiClient = GeminiAPIClient.shared
    private var solveTask: Task<Void, Never>?

    /// Analyses of images already seen this session, keyed by image digest.
    ///
    /// Capturing the same unchanged window twice — a second press of ⌥⌘S while
    /// the slide has not moved — used to bill a second vision request for a
    /// byte-identical image. The cache is session-scoped and cleared with the
    /// rest of the capture state, because it holds what was on the user's screen.
    private var analysisCache: [String: ScreenAnalysis] = [:]

    /// Ceiling on cached analyses.
    ///
    /// Captures are bounded by the plan cooldown, so this is a memory backstop
    /// rather than a policy: each entry retains the text read off a screen.
    private static let analysisCacheLimit = 24

    /// Insertion order, so the cache evicts the oldest entry rather than an
    /// arbitrary one when it reaches its limit.
    private var analysisCacheOrder: [String] = []

    // MARK: - Screenshot Analysis

    /// Reads a shared window and returns what a prepared participant would take
    /// from it: the kind of surface, what it claims, the facts on it, the
    /// question worth asking, and what does not add up.
    ///
    /// One vision call produces all of it. Describing the screen and then
    /// sending that description to a text model for insight would cost two
    /// requests and reason over prose about a chart instead of the chart.
    public func analyzeScreenshot(imageBase64: String) async -> ScreenAnalysis? {
        errorMessage = nil
        solution = nil
        solutionStreamText = ""

        // A screen that has not visibly changed has the same reading. Serve it
        // from the session cache rather than paying for the same pixels twice.
        let digest = Self.imageDigest(imageBase64)
        if let digest, let cached = analysisCache[digest] {
            screenAnalysis = cached
            AppLogger.ai.info("Screen analysis served from session cache — no request made")
            return cached
        }

        isAnalyzing = true
        screenAnalysis = nil
        defer { isAnalyzing = false }

        let prompt = MeetingFlowCore.buildScreenInsightPrompt()

        do {
            let response = try await apiClient.generateVisionResponse(
                prompt: prompt,
                imageBase64: imageBase64,
                mimeType: "image/jpeg",
                temperature: 0.1,
                maxOutputTokens: 1024
            )

            let result = MeetingFlowCore.parseScreenInsightResponse(response: response).toSwift()
            screenAnalysis = result
            if let digest { cache(result, for: digest) }

            AppLogger.ai.info("Screen analysis: kind=\(result.kind.rawValue) points=\(result.keyPoints.count) solvable=\(result.warrantsSolutionCall)")

            return result
        } catch {
            let appError = error as? AppError ?? AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
            errorMessage = appError.localizedDescription
            AppLogger.logError(appError, context: "CodeAnalysisService.analyze", logger: AppLogger.ai)
            return nil
        }
    }

    /// Cache key for a capture: a hash of the image reduced to a coarse
    /// grayscale signature.
    ///
    /// Hashing the JPEG bytes directly does not work, and live testing is what
    /// showed it: capturing the same untouched TextEdit window twice produced
    /// two different digests and two billed requests, because the text caret
    /// blinks, the tab bar redraws, and JPEG quantisation shifts under any of
    /// that. An exact hash of the pixels is an exact hash of the noise.
    ///
    /// So the image is first reduced to `signatureSide`² pixels at 4 bits of
    /// grey each. A caret or an antialiasing shift disappears at that scale; a
    /// changed number, a new slide, or a different window does not. The
    /// comparison is still exact equality — this is a normalised key, not a
    /// fuzzy match, so two different screens cannot be treated as one.
    private static func imageDigest(_ base64: String) -> String? {
        guard let signature = grayscaleSignature(base64) else { return nil }
        return SHA256.hash(data: signature)
            .map { String(format: "%02x", $0) }
            .joined()
    }

    /// Side length of the square signature. Small enough that sub-pixel
    /// redraw noise vanishes, large enough that real content changes survive.
    private static let signatureSide = 16

    /// The capture reduced to a coarse grayscale signature, or nil if the image
    /// could not be decoded (in which case the caller skips the cache rather
    /// than risking a wrong hit).
    private static func grayscaleSignature(_ base64: String) -> Data? {
        guard let data = Data(base64Encoded: base64),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }

        let side = signatureSide
        var pixels = [UInt8](repeating: 0, count: side * side)
        guard let context = CGContext(
            data: &pixels,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: side,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Quantise to 4 bits. Averaging a window down to 16x16 already removes
        // most redraw noise; dropping the low nibble removes what survives.
        return Data(pixels.map { $0 & 0xF0 })
    }

    private func cache(_ analysis: ScreenAnalysis, for digest: String) {
        if analysisCache[digest] == nil {
            analysisCacheOrder.append(digest)
        }
        analysisCache[digest] = analysis
        while analysisCacheOrder.count > Self.analysisCacheLimit {
            let oldest = analysisCacheOrder.removeFirst()
            analysisCache[oldest] = nil
        }
    }

    // MARK: - Solution Generation

    /// Generates a solution for the detected coding problem.
    /// Uses text-only Gemini call (cheaper than vision).
    public func generateSolution(for analysis: CodeAnalysisResult) async {
        guard analysis.containsCode else {
            errorMessage = "No code detected to solve."
            return
        }
        // Code on screen is not the same as a problem to solve. Somebody walking
        // through a source file has both `containsCode` and nothing to answer;
        // solving it billed a full request to get "none" back in every field.
        guard !analysis.problemStatement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            AppLogger.ai.info("Solution call skipped — code on screen poses no problem")
            return
        }

        solveTask?.cancel()
        isSolvingCode = true
        solutionStreamText = ""
        solution = nil
        errorMessage = nil

        let profile = ProfileManager.shared.activeProfile

        let prompt = MeetingFlowCore.buildCodeSolutionPrompt(analysis: analysis.toRust())
        let systemInstruction = MeetingFlowCore.buildCodeSolutionSystemInstruction(role: profile.role)

        let task = Task { @MainActor in
            do {
                let model = SubscriptionService.shared.effectiveModel(from: "gemini-2.5-flash")
                let response = try await apiClient.generateResponse(
                    prompt: prompt,
                    systemInstruction: systemInstruction,
                    model: model,
                    temperature: 0.2,
                    maxOutputTokens: 2048
                )

                guard !Task.isCancelled else { return }

                let parsed = parseSolutionResponse(response, language: analysis.language)
                solution = parsed
                solutionStreamText = response
                isSolvingCode = false

                AppLogger.ai.info("Solution generated: \(parsed.approach.prefix(50))...")
            } catch is CancellationError {
                isSolvingCode = false
            } catch {
                isSolvingCode = false
                let appError = error as? AppError ?? AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
                errorMessage = appError.localizedDescription
                AppLogger.logError(appError, context: "CodeAnalysisService.solve", logger: AppLogger.ai)
            }
        }
        solveTask = task

        // Await the work before returning. This method is `async`, so callers
        // reasonably assume `await generateSolution(...)` means the solution has
        // landed — but the task used to be fire-and-forget, so
        // `ScreenCaptureViewModel` read `solution` while it was still nil. The
        // Solution tab therefore never auto-selected, and the status flipped to
        // "Done" while generation was still running.
        //
        // `solveTask` is still stored so a newer capture can cancel this one; a
        // cancelled task resolves here rather than throwing to the caller.
        await task.value
    }

    // MARK: - Reset

    public func reset() {
        solveTask?.cancel()
        solveTask = nil
        isAnalyzing = false
        isSolvingCode = false
        screenAnalysis = nil
        solution = nil
        solutionStreamText = ""
        errorMessage = nil
    }

    /// Drops every cached reading of the user's screen.
    ///
    /// Separate from `reset()`: dismissing the panel should not force the next
    /// capture of the same window to be paid for again, but ending a meeting
    /// must leave nothing behind.
    public func clearAnalysisCache() {
        analysisCache.removeAll()
        analysisCacheOrder.removeAll()
    }

    // MARK: - Response Parsing (delegated to the shared Rust core)

    private func parseSolutionResponse(_ response: String, language: String) -> CodeSolution {
        MeetingFlowCore.parseCodeSolutionResponse(response: response, language: language).toSwift()
    }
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
            constraints: constraints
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
            constraints: constraints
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
            approach: approach
        )
    }
}
