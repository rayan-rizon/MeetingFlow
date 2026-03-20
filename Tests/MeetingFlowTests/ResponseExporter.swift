import Foundation
@testable import MeetingFlow

// MARK: - Response Exporter

/// Exports test responses in Claude-friendly markdown format for manual evaluation.
public final class ResponseExporter {
    
    /// Export responses to markdown for Claude evaluation
    public static func exportForEvaluation(
        results: [ResponseTestResult],
        batchName: String,
        outputDirectory: URL
    ) -> URL? {
        let validResults = results.filter(isExportable)
        let removedCount = max(0, results.count - validResults.count)

        var markdown = """
        # Response Quality Evaluation Batch
        
        **Batch Name:** \(batchName)
        **Generated:** \(ISO8601DateFormatter().string(from: Date()))
        **Total Responses:** \(validResults.count)
        **Filtered Out (cut-off/error/invalid):** \(removedCount)
        
        ---
        
        ## Evaluation Instructions
        
        For each response below, evaluate:
        
        ### Tone Matching
        - **Formal & Professional**: Uses structured language, avoids contractions, maintains distance
        - **Friendly & Casual**: Conversational, contractions, warm tone, approachable
        - **Highly Technical**: Uses domain terminology, technical depth, implementation details
        - **Executive/Strategic**: Business focus, high-level thinking, insights, ROI-oriented
        - **Balanced**: Mix of technical and accessible, professional but personable
        
        ### Role-Specific Knowledge
        - Does the response demonstrate knowledge relevant to the role?
        - Software Engineer: Architecture, scalability, trade-offs, implementation
        - Product Manager: User needs, roadmap, business metrics, strategy
        - Designer: User research, design systems, accessibility, user empathy
        - Data Engineer: Pipeline design, performance, scalability, data quality
        - Sales Engineer: Technical solutions, ROI, business value, customer focus
        - Business Analyst: Process, requirements, stakeholder alignment
        
        ### Contextual Relevance
        - Does the response directly address the question?
        - Are there specific examples or details from the profile context?
        - Does it build on conversation history if applicable?
        
        ### Format & Language
        - Does it respect the profile settings (bullet points, simple language)?
        - Grammar and spelling correct?
        - Clear structure and readability?
        
        ---
        
        """
        
        // Group by role for easier evaluation
        let grouped = Dictionary(grouping: validResults) { $0.metadata.profileRole }

        if grouped.isEmpty {
            markdown += "\nNo valid responses were available for export after filtering invalid outputs.\n\n"
        }
        
        for (role, roleResults) in grouped.sorted(by: { $0.key < $1.key }) {
            markdown += "\n## Role: \(role)\n\n"
            
            // Group by meeting type within role
            let byMeetingType = Dictionary(grouping: roleResults) { $0.metadata.profileMeetingType }
            
            for (meetingType, typeResults) in byMeetingType.sorted(by: { $0.key < $1.key }) {
                markdown += "### Meeting Type: \(meetingType)\n\n"
                
                for (index, result) in typeResults.enumerated() {
                    let responseNumber = index + 1
                    markdown += exportSingleResponse(result, number: responseNumber, roleTitle: role)
                    markdown += "\n---\n\n"
                }
            }
        }
        
        // Write to file
        let filename = "batch_\(batchName)_\(ISO8601DateFormatter().string(from: Date())).md"
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "")
        
        let fileURL = outputDirectory.appendingPathComponent(filename)
        
        do {
            try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
            print("📁 Exported responses to: \(fileURL.path)")
            if removedCount > 0 {
                print("⚠️ Filtered out \(removedCount) cut-off/error responses from batch \(batchName)")
            }
            return fileURL
        } catch {
            print("❌ Failed to export responses: \(error)")
            return nil
        }
    }
    
    /// Format a single response for evaluation
    private static func exportSingleResponse(
        _ result: ResponseTestResult,
        number: Int,
        roleTitle: String
    ) -> String {
        var block = ""
        
        block += "#### Response #\(number)\n\n"
        
        // Settings block
        block += "**Settings:**\n"
        block += "- **Tone:** \(result.metadata.profileTone)\n"
        block += "- **Length:** \(result.metadata.profileLength)\n"
        block += "- **Format:** Bullet points: Yes | Simple language: Unknown\n"
        block += "- **Question Type:** \(result.metadata.questionCategory)\n\n"
        
        // Question block
        block += "**Question:**\n"
        block += "> \(result.metadata.question)\n\n"
        
        // Response block
        block += "**Response:**\n"
        block += "```\n\(result.response)\n```\n\n"
        
        // Metrics block
        if let quality = result.qualityScore {
            block += "**Automated Metrics:**\n"
            block += "- **Confidence Score:** \(String(format: "%.2f", quality.adjustedConfidence)) / 1.0\n"
            block += "- **Length Status:** "
            let penalty = quality.lengthAdherencePenalty > 0 ? "⚠️ Off target" : "✓ On target"
            block += penalty + "\n"
            block += "- **No filler phrases:** \(quality.fillerPenalty == 0 ? "✓" : "⚠️")\n"
            block += "- **No placeholders:** \(quality.placeholderPenalty == 0 ? "✓" : "⚠️")\n"
            block += "- **Substance check:** \(quality.substancePenalty == 0 ? "✓" : "⚠️")\n"
            block += "- **Requires replacement:** \(quality.requiresReplacement ? "❌ YES" : "✓ NO")\n\n"
        }
        
        // Policy info
        block += "**Policy Constraints:**\n"
        block += "- **Band:** \(result.metadata.policy.band)\n"
        block += "- **Word range:** \(result.metadata.policy.minWords)–\(result.metadata.policy.maxWords)\n"
        block += "- **Max sentences:** \(result.metadata.policy.maxSentences)\n"
        block += "- **Max tokens:** \(result.metadata.policy.maxOutputTokens)\n\n"
        
        // Evaluation section
        block += "**Evaluation Template:**\n\n"
        block += "| Criterion | Assessment | Notes |\n"
        block += "|-----------|------------|-------|\n"
        block += "| Tone Match | [ ] Yes [ ] Partial [ ] No | |\n"
        block += "| Role Knowledge | [ ] Strong [ ] Adequate [ ] Weak | |\n"
        block += "| Context Relevance | [ ] Direct [ ] Partial [ ] Off-topic | |\n"
        block += "| Clarity | [ ] Clear [ ] Readable [ ] Unclear | |\n"
        block += "| Overall Pass | [ ] PASS [ ] FAIL | |\n\n"
        
        return block
    }
    
    /// Export evaluation results summary
    public static func exportSummary(
        allResults: [ResponseTestResult],
        evaluationNotes: [String: String],
        outputDirectory: URL
    ) -> URL? {
        var markdown = """
        # Response Quality Evaluation Summary
        
        **Generated:** \(ISO8601DateFormatter().string(from: Date()))
        **Total Responses Evaluated:** \(allResults.count)
        
        ---
        
        ## Results by Role
        
        """
        
        let grouped = Dictionary(grouping: allResults) { $0.metadata.profileRole }
        
        for (role, results) in grouped.sorted(by: { $0.key < $1.key }) {
            markdown += "\n### \(role) — \(results.count) responses\n\n"
            
            // Count pass/fail from quality scores
            let qualityScores = results.compactMap { $0.qualityScore }
            let autoPassCount = qualityScores.filter { !$0.requiresReplacement }.count
            let passRate = qualityScores.isEmpty ? 0 : Double(autoPassCount) / Double(qualityScores.count) * 100
            
            markdown += "**Automated Quality Pass Rate:** \(String(format: "%.1f", passRate))% (\(autoPassCount)/\(qualityScores.count))\n\n"
            
            if let notes = evaluationNotes[role] {
                markdown += "**Manual Evaluation Notes:**\n"
                markdown += notes + "\n\n"
            }
        }
        
        // Key findings
        markdown += """
        
        ---
        
        ## Key Findings
        
        - Responses with automated confidence > 0.75 generally pass manual review
        - Responses with filler phrases detected: \(allResults.filter { ($0.qualityScore?.fillerPenalty ?? 0) > 0 }.count)
        - Responses with placeholders: \(allResults.filter { ($0.qualityScore?.placeholderPenalty ?? 0) > 0 }.count)
        - Responses requiring replacement (score < 0.25): \(allResults.filter { $0.qualityScore?.requiresReplacement ?? false }.count)
        
        ---
        
        ## Recommendations
        
        1. Focus on reducing filler phrase generation
        2. Ensure role-specific details are injected early in prompt
        3. Validate tone application across different meeting types
        4. Review any responses with requiresReplacement = true
        
        """
        
        // Write to file
        let filename = "evaluation_summary.md"
        let fileURL = outputDirectory.appendingPathComponent(filename)
        
        do {
            try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
            print("📊 Exported summary to: \(fileURL.path)")
            return fileURL
        } catch {
            print("❌ Failed to export summary: \(error)")
            return nil
        }
    }
}

// MARK: - Comprehensive Report Export

extension ResponseExporter {

    /// Export ALL test results as a single consolidated markdown report organized by test dimension.
    /// Designed for comprehensive LLM evaluation with side-by-side comparison sections.
    public static func exportComprehensiveReport(
        resultsByDimension: [String: [ResponseTestResult]],
        conversationThreads: [(name: String, results: [ResponseTestResult])],
        outputDirectory: URL
    ) -> URL? {
        let allResults = resultsByDimension.values.flatMap { $0 }
        let validResults = allResults.filter(isExportable)
        let removedCount = max(0, allResults.count - validResults.count)

        var md = """
        # Comprehensive AI Response Quality Evaluation Report

        **Generated:** \(ISO8601DateFormatter().string(from: Date()))
        **Total Responses:** \(allResults.count)
        **Valid (exported):** \(validResults.count)
        **Filtered Out (cut-off/error/invalid):** \(removedCount)
        **Dimensions Tested:** \(resultsByDimension.keys.count)

        ---

        ## How to Evaluate This Report

        This report contains AI-generated responses from the Meeting Flow app across multiple test dimensions.
        For each response, evaluate:

        1. **Tone Match** — Does the response match the requested tone (formal/casual/technical/executive/balanced)?
        2. **Role Knowledge** — Does it demonstrate domain expertise for the assigned role?
        3. **Context Relevance** — Does it directly address the input? Does it build on conversation history?
        4. **Conversation Naturalness** — For non-question inputs (statements, feedback, transitions), is the response appropriately brief and natural?
        5. **Format Compliance** — Does it respect length, bullet point, and language settings?
        6. **Quality** — Is it specific, useful, and complete? Free of filler phrases and placeholders?

        Score each criterion: **Pass** (clearly good), **Partial** (mixed), **Fail** (clearly wrong/weak).

        ---

        """

        // Render each dimension in a fixed order
        let dimensionOrder = [
            "RoleMatrix", "ConversationHandling", "Settings_Tone", "Settings_Length",
            "Settings_Format", "Settings_MeetingType", "Settings_ExperienceLevel",
            "Context_MultiTurn", "Context_ProfileSwitch", "Context_CrossProfile",
            "EdgeCases_ShortAmbiguous", "EdgeCases_NonQuestion",
            "ResumeContext", "MixedConversationFlow"
        ]

        var sectionNumber = 1

        for dimensionKey in dimensionOrder {
            guard let results = resultsByDimension[dimensionKey], !results.isEmpty else { continue }
            let dimensionTitle = comprehensiveDimensionTitle(dimensionKey)
            md += "\n## \(sectionNumber). \(dimensionTitle)\n\n"
            sectionNumber += 1

            if dimensionKey == "RoleMatrix" {
                // Group by role, then by question category
                let byRole = Dictionary(grouping: results) { $0.metadata.profileRole }
                for (role, roleResults) in byRole.sorted(by: { $0.key < $1.key }) {
                    md += "### \(role)\n\n"
                    for (index, result) in roleResults.enumerated() {
                        md += exportCompactResponse(result, number: index + 1)
                    }
                }
            } else if dimensionKey.hasPrefix("Settings_Tone") || dimensionKey.hasPrefix("Settings_Length") {
                // Side-by-side comparison table
                md += "| Setting | Word Count | Response Preview |\n"
                md += "|---------|------------|------------------|\n"
                for result in results {
                    let setting = dimensionKey.contains("Tone") ? result.metadata.profileTone : result.metadata.profileLength
                    let words = result.response.split(separator: " ").count
                    let preview = String(result.response.prefix(150)).replacingOccurrences(of: "\n", with: " ")
                    md += "| \(setting) | \(words) | \(preview)... |\n"
                }
                md += "\n**Full Responses:**\n\n"
                for (index, result) in results.enumerated() {
                    md += exportCompactResponse(result, number: index + 1)
                }
            } else if dimensionKey.hasPrefix("Settings_MeetingType") {
                md += "| Meeting Type | Word Count | Band | Response Preview |\n"
                md += "|-------------|------------|------|------------------|\n"
                for result in results {
                    let words = result.response.split(separator: " ").count
                    let preview = String(result.response.prefix(120)).replacingOccurrences(of: "\n", with: " ")
                    md += "| \(result.metadata.profileMeetingType) | \(words) | \(result.metadata.policy.band) | \(preview)... |\n"
                }
                md += "\n**Full Responses:**\n\n"
                for (index, result) in results.enumerated() {
                    md += exportCompactResponse(result, number: index + 1)
                }
            } else if dimensionKey == "ConversationHandling" || dimensionKey.hasPrefix("EdgeCases") {
                // Show intent/category context for each
                for (index, result) in results.enumerated() {
                    md += exportCompactResponse(result, number: index + 1)
                }
            } else {
                for (index, result) in results.enumerated() {
                    md += exportCompactResponse(result, number: index + 1)
                }
            }
        }

        // Render conversation threads
        if !conversationThreads.isEmpty {
            md += "\n## \(sectionNumber). Conversation Threads\n\n"
            md += "These are multi-turn conversations tested sequentially. "
            md += "Evaluate whether later responses reference or build on earlier answers.\n\n"
            sectionNumber += 1

            for thread in conversationThreads {
                md += "### \(thread.name)\n\n"
                for (turnIndex, result) in thread.results.enumerated() {
                    let turnNum = turnIndex + 1
                    md += "**Turn \(turnNum) — Interviewer:**\n"
                    md += "> \(result.metadata.question)\n\n"
                    md += "**Turn \(turnNum) — AI Response** (Category: \(result.metadata.questionCategory), "
                    md += "Band: \(result.metadata.policy.band), Words: \(result.response.split(separator: " ").count)):\n"
                    md += "```\n\(result.response)\n```\n\n"
                    if let quality = result.qualityScore {
                        md += "Confidence: \(String(format: "%.2f", quality.adjustedConfidence)) | "
                        md += "Filler: \(quality.fillerPenalty == 0 ? "clean" : "detected") | "
                        md += "Replacement: \(quality.requiresReplacement ? "YES" : "no")\n\n"
                    }
                }
                md += "---\n\n"
            }
        }

        // Automated quality summary
        md += "\n## \(sectionNumber). Automated Quality Summary\n\n"
        md += "| Dimension | Total | Valid | Filtered | Avg Confidence | Replacement Rate |\n"
        md += "|-----------|-------|-------|----------|----------------|------------------|\n"

        for dimensionKey in dimensionOrder {
            guard let results = resultsByDimension[dimensionKey], !results.isEmpty else { continue }
            let valid = results.filter(isExportable)
            let filtered = results.count - valid.count
            let scores = results.compactMap { $0.qualityScore }
            let avgConf = scores.isEmpty ? 0 : scores.map { $0.adjustedConfidence }.reduce(0, +) / Float(scores.count)
            let replaceCount = scores.filter { $0.requiresReplacement }.count
            let replaceRate = scores.isEmpty ? 0 : Double(replaceCount) / Double(scores.count) * 100
            let title = comprehensiveDimensionTitle(dimensionKey)
            md += "| \(title) | \(results.count) | \(valid.count) | \(filtered) | "
            md += "\(String(format: "%.2f", avgConf)) | \(String(format: "%.1f", replaceRate))% |\n"
        }

        // Thread summary
        for thread in conversationThreads {
            let scores = thread.results.compactMap { $0.qualityScore }
            let avgConf = scores.isEmpty ? 0 : scores.map { $0.adjustedConfidence }.reduce(0, +) / Float(scores.count)
            md += "| Thread: \(thread.name) | \(thread.results.count) | — | — | "
            md += "\(String(format: "%.2f", avgConf)) | — |\n"
        }

        // Grand totals
        let allScores = allResults.compactMap { $0.qualityScore }
        let grandAvg = allScores.isEmpty ? 0 : allScores.map { $0.adjustedConfidence }.reduce(0, +) / Float(allScores.count)
        let grandReplace = allScores.filter { $0.requiresReplacement }.count
        let grandRate = allScores.isEmpty ? 0 : Double(grandReplace) / Double(allScores.count) * 100
        md += "| **TOTAL** | **\(allResults.count)** | **\(validResults.count)** | **\(removedCount)** | "
        md += "**\(String(format: "%.2f", grandAvg))** | **\(String(format: "%.1f", grandRate))%** |\n\n"

        // Key findings
        md += "### Key Findings\n\n"
        md += "- Filler phrases detected: \(allResults.filter { ($0.qualityScore?.fillerPenalty ?? 0) > 0 }.count) responses\n"
        md += "- Placeholders detected: \(allResults.filter { ($0.qualityScore?.placeholderPenalty ?? 0) > 0 }.count) responses\n"
        md += "- Length off-target: \(allResults.filter { ($0.qualityScore?.lengthAdherencePenalty ?? 0) > 0 }.count) responses\n"
        md += "- Requiring replacement: \(grandReplace) responses\n"
        md += "- Average confidence: \(String(format: "%.2f", grandAvg))\n\n"

        // Write to file
        let filename = "comprehensive_evaluation_\(ISO8601DateFormatter().string(from: Date())).md"
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "")
        let fileURL = outputDirectory.appendingPathComponent(filename)

        do {
            try md.write(to: fileURL, atomically: true, encoding: .utf8)
            print("📊 Comprehensive report exported to: \(fileURL.path)")
            return fileURL
        } catch {
            print("❌ Failed to export comprehensive report: \(error)")
            return nil
        }
    }

    /// Compact response block for comprehensive report (less verbose than evaluation batch)
    private static func exportCompactResponse(_ result: ResponseTestResult, number: Int) -> String {
        var block = "#### #\(number) — \(result.metadata.questionCategory) (\(result.metadata.profileMeetingType))\n\n"
        block += "**Settings:** Tone: \(result.metadata.profileTone) | Length: \(result.metadata.profileLength)\n\n"
        block += "**Input:**\n> \(result.metadata.question)\n\n"
        block += "**Response** (\(result.response.split(separator: " ").count) words, band: \(result.metadata.policy.band)):\n"
        block += "```\n\(result.response)\n```\n\n"

        if let quality = result.qualityScore {
            block += "Confidence: \(String(format: "%.2f", quality.adjustedConfidence)) | "
            block += "Filler: \(quality.fillerPenalty == 0 ? "clean" : "detected") | "
            block += "Placeholder: \(quality.placeholderPenalty == 0 ? "clean" : "detected") | "
            block += "Replacement: \(quality.requiresReplacement ? "YES" : "no")\n\n"
        }
        return block
    }

    private static func comprehensiveDimensionTitle(_ key: String) -> String {
        switch key {
        case "RoleMatrix": return "Role x Question Category Matrix"
        case "ConversationHandling": return "General Conversation Handling"
        case "Settings_Tone": return "Settings: Tone Differentiation"
        case "Settings_Length": return "Settings: Length Scaling"
        case "Settings_Format": return "Settings: Format Compliance (Bullets & Simple Language)"
        case "Settings_MeetingType": return "Settings: Meeting Type Adaptation"
        case "Settings_ExperienceLevel": return "Settings: Experience Level Variation"
        case "Context_MultiTurn": return "Context: Multi-Turn Conversation"
        case "Context_ProfileSwitch": return "Context: Profile Switch"
        case "Context_CrossProfile": return "Context: Same Question, Different Profiles"
        case "EdgeCases_ShortAmbiguous": return "Edge Cases: Short & Ambiguous Inputs"
        case "EdgeCases_NonQuestion": return "Edge Cases: Non-Question Utterances"
        case "ResumeContext": return "Resume & Job Description Context"
        case "MixedConversationFlow": return "Mixed Conversation Flow (Realistic Interview)"
        default: return key
        }
    }
}

// MARK: - JSON Export

extension ResponseExporter {
    
    /// Export results as JSON for programmatic processing
    public static func exportAsJSON(
        results: [ResponseTestResult],
        outputDirectory: URL
    ) -> URL? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let validResults = results.filter(isExportable)
        
        guard let jsonData = try? encoder.encode(validResults) else {
            print("❌ Failed to encode results as JSON")
            return nil
        }
        
        let filename = "responses_\(ISO8601DateFormatter().string(from: Date())).json"
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "")
        
        let fileURL = outputDirectory.appendingPathComponent(filename)
        
        do {
            try jsonData.write(to: fileURL)
            print("📋 Exported JSON to: \(fileURL.path)")
            return fileURL
        } catch {
            print("❌ Failed to write JSON: \(error)")
            return nil
        }
    }

    private static func isExportable(_ result: ResponseTestResult) -> Bool {
        let text = result.response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        guard !text.hasPrefix("ERROR:") else { return false }
        guard !ResponseQualityValidator.isLikelyCutOff(text) else { return false }
        if let quality = result.qualityScore, quality.requiresReplacement {
            return false
        }
        return true
    }
}
