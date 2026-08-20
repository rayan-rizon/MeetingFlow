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
    @Published public private(set) var analysisResult: CodeAnalysisResult?
    @Published public private(set) var solution: CodeSolution?
    @Published public private(set) var solutionStreamText: String = ""
    @Published public private(set) var errorMessage: String?

    // MARK: - Private

    private let apiClient = GeminiAPIClient.shared
    private var solveTask: Task<Void, Never>?

    // MARK: - Screenshot Analysis

    /// Analyzes a screenshot for code content and screen context.
    /// Uses GPT-5.6 Luna vision (non-streaming) for structured analysis.
    public func analyzeScreenshot(imageBase64: String) async -> CodeAnalysisResult? {
        isAnalyzing = true
        errorMessage = nil
        analysisResult = nil
        solution = nil
        solutionStreamText = ""

        defer { isAnalyzing = false }

        let prompt = MeetingFlowCore.buildCodeAnalysisPrompt()

        do {
            let response = try await apiClient.generateVisionResponse(
                prompt: prompt,
                imageBase64: imageBase64,
                mimeType: "image/jpeg",
                temperature: 0.1,
                maxOutputTokens: 1024
            )

            let result = parseAnalysisResponse(response)
            analysisResult = result

            AppLogger.ai.info("Screen analysis: containsCode=\(result.containsCode) lang=\(result.language) type=\(result.problemType.rawValue)")

            return result
        } catch {
            let appError = error as? AppError ?? AppError.requestFailed(statusCode: 0, body: error.localizedDescription)
            errorMessage = appError.localizedDescription
            AppLogger.logError(appError, context: "CodeAnalysisService.analyze", logger: AppLogger.ai)
            return nil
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
        analysisResult = nil
        solution = nil
        solutionStreamText = ""
        errorMessage = nil
    }

    // MARK: - Response Parsing (delegated to the shared Rust core)

    private func parseAnalysisResponse(_ response: String) -> CodeAnalysisResult {
        MeetingFlowCore.parseCodeAnalysisResponse(response: response).toSwift()
    }

    private func parseSolutionResponse(_ response: String, language: String) -> CodeSolution {
        MeetingFlowCore.parseCodeSolutionResponse(response: response, language: language).toSwift()
    }
}

// MARK: - Core type conversions

private extension CodeProblemType {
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

private extension MeetingFlowCore.CodeProblemType {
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

private extension CodeAnalysisResult {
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

private extension MeetingFlowCore.CodeAnalysisResult {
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

private extension MeetingFlowCore.CodeSolution {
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
