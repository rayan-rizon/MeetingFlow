import Foundation
import MeetingFlowCore   // Shared Rust core — prompt building + response parsing

public struct ParsedProfileData: Codable, Sendable {
    public let industry: String?
    public let role: String?
    public let experienceLevel: String?
    public let companyName: String?
    public let extraContext: String?
}

public actor ResumeParsingService {
    public static let shared = ResumeParsingService()
    
    private init() {}
    
    public enum ParsingError: Error, LocalizedError {
        case emptyInput
        case invalidResponseFormat
        case noDataExtracted
        
        public var errorDescription: String? {
            switch self {
            case .emptyInput:
                return "Please provide some text to parse."
            case .invalidResponseFormat:
                return "Could not parse the AI response. Please try again."
            case .noDataExtracted:
                return "Could not extract profile details. Please ensure you paste the raw text of your resume or profile, not just a URL."
            }
        }
    }
    
    // Prompt construction and response parsing live in the shared Rust core
    // (resume_parsing.rs); this actor keeps the API call and error surface.
    public func parseText(_ text: String) async throws -> ParsedProfileData {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ParsingError.emptyInput
        }

        let prompt = MeetingFlowCore.buildResumeParsingPrompt(text: text)
        let responseString = try await GeminiAPIClient.shared.generateResponse(prompt: prompt, model: AppConfig.primaryGeminiModel, temperature: 0.2)

        do {
            let parsed = try MeetingFlowCore.parseResumeProfile(raw: responseString)
            return ParsedProfileData(
                industry: parsed.industry,
                role: parsed.role,
                experienceLevel: parsed.experienceLevel,
                companyName: parsed.companyName,
                extraContext: parsed.extraContext
            )
        } catch let error as MeetingFlowCore.ResumeParsingError {
            switch error {
            case .EmptyInput:            throw ParsingError.emptyInput
            case .NoDataExtracted:       throw ParsingError.noDataExtracted
            case .InvalidResponseFormat: throw ParsingError.invalidResponseFormat
            }
        } catch {
            AppLogger.ai.error("Failed to decode parsed JSON: \(error.localizedDescription)")
            throw ParsingError.invalidResponseFormat
        }
    }
}
