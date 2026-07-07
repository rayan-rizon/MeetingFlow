import Foundation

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
    
    public func parseText(_ text: String) async throws -> ParsedProfileData {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ParsingError.emptyInput
        }
        
        let prompt = """
        You are an expert HR assistant. Your task is to extract professional profile information from the following text (which may be a resume, a LinkedIn profile copy-paste, or a job description).

        IMPORTANT: The text might be messy, poorly formatted, or contain irrelevant UI elements if it was copy-pasted from a website like LinkedIn. Please do your best to read through the noise and extract the following:

        Extract the following fields and return ONLY a raw JSON object:
        {
            "industry": "The general industry (e.g., Technology, Healthcare).",
            "role": "The specific job title or role.",
            "experienceLevel": "The level of experience (e.g., Junior, Mid-Level, Senior, Executive).",
            "companyName": "The name of the current or most recent company if mentioned.",
            "extraContext": "A brief, concise summary of 2-3 sentences highlighting the most important skills, tools, or achievements."
        }
        
        If a field is unknown or not present in the text, return null for that field. Do not include failure or refusal messages in the text fields.

        Text to parse:
        \"\"\"
        \(text)
        \"\"\"
        """
        
        let responseString = try await GeminiAPIClient.shared.generateResponse(prompt: prompt, model: .gemini25Flash, temperature: 0.2)
        
        // Clean up response string if it includes markdown formatting
        var cleanString = responseString
            .replacingOccurrences(of: "```json\n", with: "")
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```\n", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            
        // Look for the first '{' and last '}' to extract just the JSON object
        if let firstBrace = cleanString.firstIndex(of: "{"),
           let lastBrace = cleanString.lastIndex(of: "}") {
            cleanString = String(cleanString[firstBrace...lastBrace])
        }
            
        guard let data = cleanString.data(using: .utf8) else {
            throw ParsingError.invalidResponseFormat
        }
        
        do {
            let decoder = JSONDecoder()
            let parsedData = try decoder.decode(ParsedProfileData.self, from: data)
            
            // Check if all fields are empty/nil
            let allEmpty = [parsedData.industry, parsedData.role, parsedData.experienceLevel, parsedData.companyName, parsedData.extraContext]
                .allSatisfy { $0 == nil || $0?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true }
            
            if allEmpty {
                throw ParsingError.noDataExtracted
            }
            
            return parsedData
        } catch let error as ParsingError {
            throw error
        } catch {
            AppLogger.ai.error("Failed to decode parsed JSON: \(error.localizedDescription)")
            AppLogger.ai.debug("Raw parse output omitted. Character count: \(cleanString.count)")
            throw ParsingError.invalidResponseFormat
        }
    }
}
