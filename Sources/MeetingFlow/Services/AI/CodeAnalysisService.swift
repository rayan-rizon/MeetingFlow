import Foundation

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
/// Uses Gemini Vision API through the existing proxy infrastructure.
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
    /// Uses Gemini Vision (non-streaming) for fast structured analysis.
    public func analyzeScreenshot(imageBase64: String) async -> CodeAnalysisResult? {
        isAnalyzing = true
        errorMessage = nil
        analysisResult = nil
        solution = nil
        solutionStreamText = ""

        defer { isAnalyzing = false }

        let prompt = """
        Analyze this screenshot carefully. Respond in EXACTLY this format with no extra text:

        CONTAINS_CODE: true/false
        SCREEN_CONTEXT: (1-2 sentence description of what's visible on screen)
        PROBLEM_STATEMENT: (if code/problem visible, describe the problem being asked. If none, write "none")
        EXTRACTED_CODE: (if code visible, extract it exactly. If none, write "none")
        LANGUAGE: (programming language detected, or "none")
        PROBLEM_TYPE: (one of: algorithm, data_structure, system_design, sql, debugging, general)
        CONSTRAINTS: (any constraints mentioned like time/space limits, input size, etc. If none, write "none")
        """

        do {
            let response = try await apiClient.generateVisionResponse(
                prompt: prompt,
                imageBase64: imageBase64,
                mimeType: "image/jpeg",
                model: .gemini25Flash,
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

        let prompt = """
        You are an expert programmer helping in a coding interview. Solve the following problem.

        **Problem:** \(analysis.problemStatement)

        \(analysis.extractedCode != "none" ? "**Existing Code:**\n```\(analysis.language)\n\(analysis.extractedCode)\n```" : "")

        \(analysis.constraints != "none" ? "**Constraints:** \(analysis.constraints)" : "")

        **Language:** \(analysis.language.isEmpty || analysis.language == "none" ? "Python" : analysis.language)

        Respond in EXACTLY this format:

        APPROACH: (1-2 sentence explanation. If no problem/code is found to solve, write exactly "none")
        TIME_COMPLEXITY: O(...) (or "none")
        SPACE_COMPLEXITY: O(...) (or "none")
        EXPLANATION: (brief step-by-step explanation, 3-5 lines max. If no problem found, write exactly "none")
        CODE:
        ```
        (complete, clean, optimized solution code. If no problem found, leave empty.)
        ```
        """

        let systemInstruction = """
        You are an expert competitive programmer and coding interview coach. \
        Write clean, optimized, production-ready code. \
        Use the candidate's preferred language. Keep explanations concise but clear. \
        \(profile.role.isEmpty ? "" : "The candidate is a \(profile.role).")
        """

        solveTask = Task {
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

    // MARK: - Response Parsing

    private func parseAnalysisResponse(_ response: String) -> CodeAnalysisResult {
        let lines = response.components(separatedBy: "\n")

        func extractValue(for key: String) -> String {
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.uppercased().hasPrefix(key.uppercased() + ":") {
                    let value = String(trimmed.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
                    return value
                }
            }
            return ""
        }

        // Extract multi-line EXTRACTED_CODE (between EXTRACTED_CODE: and LANGUAGE:)
        let extractedCode = extractMultilineValue(from: response, startKey: "EXTRACTED_CODE", endKey: "LANGUAGE")

        let containsCode = extractValue(for: "CONTAINS_CODE").lowercased().contains("true")
        let screenContext = extractValue(for: "SCREEN_CONTEXT")
        let problemStatement = extractValue(for: "PROBLEM_STATEMENT")
        let language = extractValue(for: "LANGUAGE")
        let problemTypeRaw = extractValue(for: "PROBLEM_TYPE").lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let constraints = extractValue(for: "CONSTRAINTS")

        let problemType = CodeProblemType(rawValue: problemTypeRaw) ?? .general

        return CodeAnalysisResult(
            containsCode: containsCode,
            screenContext: screenContext.isEmpty ? "Screen content captured" : screenContext,
            problemStatement: problemStatement == "none" ? "" : problemStatement,
            extractedCode: extractedCode.isEmpty ? (extractValue(for: "EXTRACTED_CODE")) : extractedCode,
            language: language == "none" ? "" : language,
            problemType: problemType,
            constraints: constraints == "none" ? "" : constraints
        )
    }

    private func parseSolutionResponse(_ response: String, language: String) -> CodeSolution {
        func extractValue(for key: String) -> String {
            let lines = response.components(separatedBy: "\n")
            for line in lines {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.uppercased().hasPrefix(key.uppercased() + ":") {
                    let val = String(trimmed.dropFirst(key.count + 1)).trimmingCharacters(in: .whitespaces)
                    return val.lowercased() == "none" || val.lowercased() == "n/a" ? "" : val
                }
            }
            return ""
        }

        // Extract code from code block
        let code = extractCodeBlock(from: response)
        let codeClean = code.lowercased() == "none" ? "" : code
        let explanationRaw = extractMultilineValue(from: response, startKey: "EXPLANATION", endKey: "CODE")
        let explanation = explanationRaw.lowercased() == "none" || explanationRaw.lowercased() == "n/a" ? "" : explanationRaw

        let lang = language.isEmpty || language == "none" ? "Python" : language

        return CodeSolution(
            code: codeClean,
            language: lang,
            explanation: explanation.isEmpty ? extractValue(for: "EXPLANATION") : explanation,
            timeComplexity: extractValue(for: "TIME_COMPLEXITY"),
            spaceComplexity: extractValue(for: "SPACE_COMPLEXITY"),
            approach: extractValue(for: "APPROACH")
        )
    }

    /// Extracts content between two keys in the response.
    private func extractMultilineValue(from text: String, startKey: String, endKey: String) -> String {
        let lines = text.components(separatedBy: "\n")
        var capturing = false
        var result: [String] = []

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.uppercased().hasPrefix(endKey.uppercased() + ":") {
                capturing = false
                break
            }
            if capturing {
                result.append(line)
            }
            if trimmed.uppercased().hasPrefix(startKey.uppercased() + ":") {
                // Include the rest of this line after the key
                let afterKey = String(trimmed.dropFirst(startKey.count + 1)).trimmingCharacters(in: .whitespaces)
                if !afterKey.isEmpty && afterKey != "none" {
                    result.append(afterKey)
                }
                capturing = true
            }
        }

        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Extracts a code block (```...```) from the response.
    private func extractCodeBlock(from text: String) -> String {
        let pattern = "```[a-zA-Z]*\\n([\\s\\S]*?)```"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let range = Range(match.range(at: 1), in: text) else {
            // Fallback: try to find code between CODE: and end of response
            let codeSection = extractMultilineValue(from: text, startKey: "CODE", endKey: "---END---")
            return codeSection.replacingOccurrences(of: "```", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
