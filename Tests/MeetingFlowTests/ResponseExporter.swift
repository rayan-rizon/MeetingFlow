import Foundation
@testable import MeetingFlow

// MARK: - Response Exporter

/// Exports test responses for external LLM evaluation.
public final class ResponseExporter {
    public static func exportForEvaluation(
        results: [ResponseTestResult],
        batchName: String,
        outputDirectory: URL
    ) -> URL? {
        let exportable = results.filter(isExportable)
        let filtered = results.filter { !isExportable($0) }

        var markdown = """
        # Response Quality Evaluation Batch

        **Batch Name:** \(batchName)
        **Generated:** \(ISO8601DateFormatter().string(from: Date()))
        **Total Responses:** \(results.count)
        **Valid (Primary Section):** \(exportable.count)
        **Filtered Out:** \(filtered.count)

        ---

        ## External LLM Evaluation Instructions

        Evaluate each response for:
        1. Relevance to the specific input
        2. Role knowledge and meeting-type fit
        3. Naturalness and conversational appropriateness
        4. Core defects: raw errors, truncation, repetition, low relevance, text integrity
        5. Settings compliance where applicable

        ---

        """

        if exportable.isEmpty {
            markdown += "\nNo valid responses were available for the primary section.\n\n"
        } else {
            for (index, result) in exportable.enumerated() {
                markdown += exportSingleResponse(result, number: index + 1, roleTitle: result.metadata.profileRole)
                markdown += "\n---\n\n"
            }
        }

        if !filtered.isEmpty {
            markdown += "\n## Filtered Failures Appendix\n\n"
            for (index, result) in filtered.enumerated() {
                markdown += exportSingleResponse(result, number: index + 1, roleTitle: result.metadata.profileRole)
                markdown += "\nFiltered because: \(filterReasons(for: result).joined(separator: "; "))\n\n---\n\n"
            }
        }

        let filename = "batch_\(sanitizedTimestampedName(batchName, ext: "md"))"
        let fileURL = outputDirectory.appendingPathComponent(filename)
        do {
            try markdown.write(to: fileURL, atomically: true, encoding: .utf8)
            print("📁 Exported responses to: \(fileURL.path)")
            return fileURL
        } catch {
            print("❌ Failed to export responses: \(error)")
            return nil
        }
    }

    public static func exportSummary(
        allResults: [ResponseTestResult],
        evaluationNotes: [String: String],
        outputDirectory: URL
    ) -> URL? {
        let grouped = Dictionary(grouping: allResults) { $0.metadata.profileRole }
        var markdown = """
        # Response Quality Evaluation Summary

        **Generated:** \(ISO8601DateFormatter().string(from: Date()))
        **Total Responses Evaluated:** \(allResults.count)

        ---

        """

        for (role, results) in grouped.sorted(by: { $0.key < $1.key }) {
            let scores = results.compactMap(\.qualityScore)
            let avgConfidence = scores.isEmpty ? 0 : scores.map(\.adjustedConfidence).reduce(0, +) / Float(scores.count)
            let relevanceScores = results.compactMap { $0.relevance?.score }
            let avgRelevance = relevanceScores.isEmpty
                ? 0
                : relevanceScores.reduce(0, +) / Float(relevanceScores.count)

            markdown += "## \(role)\n\n"
            markdown += "- Responses: \(results.count)\n"
            markdown += "- Average confidence: \(String(format: "%.2f", avgConfidence))\n"
            markdown += "- Average relevance: \(String(format: "%.2f", avgRelevance))\n"

            if let notes = evaluationNotes[role] {
                markdown += "- Notes: \(notes)\n"
            }
            markdown += "\n"
        }

        let fileURL = outputDirectory.appendingPathComponent("evaluation_summary.md")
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
    public static func exportComprehensiveReport(
        resultsByDimension: [String: [ResponseTestResult]],
        conversationThreads: [(name: String, results: [ResponseTestResult])],
        outputDirectory: URL
    ) -> URL? {
        let allResults = resultsByDimension.values.flatMap { $0 }
        let exportable = allResults.filter(isExportable)
        let filtered = allResults.filter { !isExportable($0) }
        let promptURL = URL(fileURLWithPath: "/Users/rayanrizon/Desktop/New Project/Meeting Flow/Tests/ClaudeEvaluationPrompt.md")

        var markdown = """
        # Comprehensive AI Response Quality Evaluation Report

        **Generated:** \(ISO8601DateFormatter().string(from: Date()))
        **Total Responses:** \(allResults.count)
        **Valid (primary section):** \(exportable.count)
        **Filtered failures appendix:** \(filtered.count)
        **Dimensions Tested:** \(resultsByDimension.keys.count)
        **Report Confidence:** \(reportConfidenceLabel(for: resultsByDimension.keys.count))

        ---

        ## External LLM Instructions

        This report is designed to be uploaded directly to Claude or another external LLM.

        Evaluate every response using these criteria:
        1. Relevance to the actual question or follow-up
        2. Role knowledge and meeting-type fit
        3. Naturalness and conversational appropriateness
        4. Settings compliance: tone, length, experience level, meeting type
        5. Hard defects: raw errors, truncation, repetition, low relevance, formal contractions, client-call jargon, text integrity

        Use the companion prompt at:
        `\(promptURL.path)`

        ---

        """

        markdown += executiveSummary(results: allResults)
        markdown += criticalDefectsSection(results: allResults)
        markdown += findingsBreakdownSection(results: allResults)
        markdown += bestWorstSection(results: exportable)

        let dimensionOrder = [
            "FlashTierGate",
            "RoleMatrix", "ConversationHandling", "Settings_Tone", "Settings_Length",
            "Settings_Format", "Settings_MeetingType", "Settings_ExperienceLevel",
            "Context_MultiTurn", "Context_ProfileSwitch", "Context_CrossProfile",
            "EdgeCases_ShortAmbiguous", "EdgeCases_NonQuestion",
            "ResumeContext", "MixedConversationFlow"
        ]

        var sectionNumber = 1
        for key in dimensionOrder {
            guard let results = resultsByDimension[key], !results.isEmpty else { continue }
            markdown += dimensionSection(number: sectionNumber, key: key, results: results)
            sectionNumber += 1
        }

        if !conversationThreads.isEmpty {
            markdown += conversationThreadsSection(number: sectionNumber, threads: conversationThreads)
            sectionNumber += 1
        }

        markdown += aggregateSummarySection(number: sectionNumber, resultsByDimension: resultsByDimension, conversationThreads: conversationThreads)
        markdown += filteredFailuresSection(results: filtered)

        let baseName = "comprehensive_evaluation_\(sanitizedTimestamp())"
        let markdownURL = outputDirectory.appendingPathComponent("\(baseName).md")
        do {
            try markdown.write(to: markdownURL, atomically: true, encoding: .utf8)
        } catch {
            print("❌ Failed to write comprehensive markdown: \(error)")
            return nil
        }

        guard let docxURL = convertTextFileToDocx(inputURL: markdownURL, outputDirectory: outputDirectory, baseName: baseName) else {
            return markdownURL
        }

        print("📊 Comprehensive report exported to: \(docxURL.path)")
        return docxURL
    }

    private static func exportSingleResponse(
        _ result: ResponseTestResult,
        number: Int,
        roleTitle: String
    ) -> String {
        var block = ""
        block += "#### Response #\(number)\n\n"
        block += "**Role / Scenario:** \(roleTitle) — \(result.metadata.questionCategory) (\(result.metadata.profileMeetingType))\n"
        block += "**Model:** \(result.metadata.model)\n"
        block += "**Intent:** \(result.metadata.utteranceIntent)\n\n"

        block += "**Settings:**\n"
        block += "- Tone: \(result.metadata.profileTone)\n"
        block += "- Length: \(result.metadata.profileLength)\n"
        block += "- Experience level: \(result.metadata.profileExperienceLevel)\n"
        block += "- Bullet points: \(result.metadata.useBulletPoints ? "On" : "Off")\n"
        block += "- Simple language: \(result.metadata.simpleLanguage ? "On" : "Off")\n\n"

        block += "**Input:**\n"
        block += "> \(result.metadata.question)\n\n"

        block += "**Response** (\(wordCount(result.response)) words, band: \(result.metadata.policy.band)):\n"
        block += "```\n\(result.response)\n```\n\n"

        if let quality = result.qualityScore {
            block += "**Automated Quality:**\n"
            block += "- Confidence: \(String(format: "%.2f", quality.adjustedConfidence))\n"
            block += "- Requires replacement: \(quality.requiresReplacement ? "YES" : "no")\n"
            block += "- Length penalty: \(String(format: "%.2f", quality.lengthAdherencePenalty))\n"
            block += "- Truncation penalty: \(String(format: "%.2f", quality.truncationPenalty))\n\n"
        }

        if let relevance = result.relevance {
            block += "**Relevance:**\n"
            block += "- Verdict: \(relevance.verdict)\n"
            block += "- Score: \(String(format: "%.2f", relevance.score))\n"
            for note in relevance.notes {
                block += "- Note: \(note)\n"
            }
            block += "\n"
        }

        let defects = hardDefectNotes(for: result)
        if !defects.isEmpty {
            block += "**Hard Defects:**\n"
            for defect in defects {
                block += "- \(defect)\n"
            }
            block += "\n"
        }

        return block
    }

    private static func dimensionSection(number: Int, key: String, results: [ResponseTestResult]) -> String {
        var markdown = "\n## \(number). \(comprehensiveDimensionTitle(key))\n\n"

        markdown += "| # | Model | Role / Scenario | Relevance | Quality | Hard Defects | Notes |\n"
        markdown += "|---|-------|-----------------|-----------|---------|--------------|-------|\n"
        for (index, result) in results.enumerated() {
            let roleScenario = "\(result.metadata.profileRole) — \(result.metadata.questionCategory)"
            let relevance = result.relevance?.verdict ?? "unknown"
            let quality = result.qualityScore.map { String(format: "%.2f", $0.adjustedConfidence) } ?? "n/a"
            let defects = hardDefectNotes(for: result).joined(separator: ", ")
            let note = (result.relevance?.notes.first ?? "No notes").replacingOccurrences(of: "|", with: "/")
            markdown += "| \(index + 1) | \(result.metadata.model) | \(roleScenario) | \(relevance) | \(quality) | \(defects.isEmpty ? "—" : defects) | \(note) |\n"
        }

        markdown += "\n**Full Responses:**\n\n"
        for (index, result) in results.enumerated() {
            markdown += exportCompactResponse(result, number: index + 1)
        }

        return markdown
    }

    private static func conversationThreadsSection(
        number: Int,
        threads: [(name: String, results: [ResponseTestResult])]
    ) -> String {
        var markdown = "\n## \(number). Conversation Threads\n\n"
        markdown += "Evaluate whether later responses build on earlier answers and remain relevant to the immediate prior turn.\n\n"

        for thread in threads {
            markdown += "### \(thread.name)\n\n"
            for (index, result) in thread.results.enumerated() {
                markdown += "**Turn \(index + 1) — Interviewer:**\n"
                markdown += "> \(result.metadata.question)\n\n"
                markdown += exportCompactResponse(result, number: index + 1)
            }
            markdown += "\n---\n\n"
        }

        return markdown
    }

    private static func aggregateSummarySection(
        number: Int,
        resultsByDimension: [String: [ResponseTestResult]],
        conversationThreads: [(name: String, results: [ResponseTestResult])]
    ) -> String {
        let dimensionOrder = [
            "FlashTierGate",
            "RoleMatrix", "ConversationHandling", "Settings_Tone", "Settings_Length",
            "Settings_Format", "Settings_MeetingType", "Settings_ExperienceLevel",
            "Context_MultiTurn", "Context_ProfileSwitch", "Context_CrossProfile",
            "EdgeCases_ShortAmbiguous", "EdgeCases_NonQuestion",
            "ResumeContext", "MixedConversationFlow"
        ]

        var markdown = "\n## \(number). Aggregate Scoring Summary\n\n"
        markdown += "| Dimension | Total | Pass Rate | Avg Relevance | Avg Confidence | Key Issues |\n"
        markdown += "|-----------|-------|-----------|---------------|----------------|------------|\n"

        for key in dimensionOrder {
            guard let results = resultsByDimension[key], !results.isEmpty else { continue }
            let passCount = results.filter { TestQualityRules.hardDefects(for: $0).isEmpty }.count
            let passRate = Double(passCount) / Double(results.count) * 100
            let avgRelevance = average(results.compactMap { $0.relevance?.score })
            let avgConfidence = average(results.compactMap { $0.qualityScore?.adjustedConfidence })
            let keyIssues = dimensionIssues(key: key, results: results).joined(separator: "; ")
            markdown += "| \(comprehensiveDimensionTitle(key)) | \(results.count) | \(String(format: "%.0f%%", passRate)) | \(String(format: "%.2f", avgRelevance)) | \(String(format: "%.2f", avgConfidence)) | \(keyIssues.isEmpty ? "—" : keyIssues) |\n"
        }

        if !conversationThreads.isEmpty {
            markdown += "\n### Conversation Threads\n\n"
            for thread in conversationThreads {
                let avgRelevance = average(thread.results.compactMap { $0.relevance?.score })
                let avgConfidence = average(thread.results.compactMap { $0.qualityScore?.adjustedConfidence })
                markdown += "- \(thread.name): relevance \(String(format: "%.2f", avgRelevance)), confidence \(String(format: "%.2f", avgConfidence))\n"
            }
        }

        markdown += """

        ### Target vs Actual

        - Role knowledge target: >= 80%
        - Tone differentiation target: >= 85%
        - Meeting type adaptation target: >= 85%
        - Length scaling target: 100%
        - Experience scaling target: 100%
        - Context usage target: >= 80%
        - Edge case handling target: >= 75%
        - Answer relevance target: >= 85%
        - Overall quality target: >= 88%

        """

        return markdown
    }

    private static func filteredFailuresSection(results: [ResponseTestResult]) -> String {
        guard !results.isEmpty else { return "\n## Filtered Failures Appendix\n\nNo filtered failures.\n" }

        var markdown = "\n## Filtered Failures Appendix\n\n"
        markdown += "These responses were excluded from the primary passing sections but are intentionally retained as evidence for external review.\n\n"

        for (index, result) in results.enumerated() {
            markdown += exportCompactResponse(result, number: index + 1)
            markdown += "**Filter Reasons:** \(filterReasons(for: result).joined(separator: "; "))\n\n"
        }
        return markdown
    }

    private static func exportCompactResponse(_ result: ResponseTestResult, number: Int) -> String {
        var block = "#### #\(number) — \(result.metadata.questionCategory) (\(result.metadata.profileMeetingType))\n\n"
        block += "**Model:** \(result.metadata.model)\n"
        block += "**Settings:** Tone: \(result.metadata.profileTone) | Length: \(result.metadata.profileLength) | Experience: \(result.metadata.profileExperienceLevel) | Intent: \(result.metadata.utteranceIntent)\n\n"
        block += "**Input:**\n> \(result.metadata.question)\n\n"
        block += "**Response** (\(wordCount(result.response)) words, band: \(result.metadata.policy.band)):\n"
        block += "```\n\(result.response)\n```\n\n"

        if let quality = result.qualityScore {
            block += "Confidence: \(String(format: "%.2f", quality.adjustedConfidence)) | "
            block += "Replacement: \(quality.requiresReplacement ? "YES" : "no")"
            if let relevance = result.relevance {
                block += " | Relevance: \(relevance.verdict) (\(String(format: "%.2f", relevance.score)))"
            }
            block += "\n\n"
        }

        let defects = hardDefectNotes(for: result)
        if !defects.isEmpty {
            block += "Hard defects: \(defects.joined(separator: ", "))\n\n"
        }

        return block
    }

    private static func executiveSummary(results: [ResponseTestResult]) -> String {
        let hardFailureCount = results.filter { !TestQualityRules.hardDefects(for: $0).isEmpty }.count
        let avgConfidence = average(results.compactMap { $0.qualityScore?.adjustedConfidence })
        let avgRelevance = average(results.compactMap { $0.relevance?.score })
        let passRate = results.isEmpty ? 0 : Double(results.count - hardFailureCount) / Double(results.count) * 100

        return """
        ## Executive Summary

        This batch contains \(results.count) responses.
        Estimated hard-rule pass rate: \(String(format: "%.0f%%", passRate)).
        Average confidence: \(String(format: "%.2f", avgConfidence)).
        Average relevance: \(String(format: "%.2f", avgRelevance)).
        Hard-rule failures: \(hardFailureCount).

        ---

        """
    }

    private static func criticalDefectsSection(results: [ResponseTestResult]) -> String {
        let defectRows = results.enumerated().compactMap { index, result -> String? in
            let defects = hardDefectNotes(for: result)
            guard !defects.isEmpty else { return nil }
            let summary = defects.joined(separator: ", ")
            let preview = previewText(result.response, limit: 140)
            return "- #\(index + 1) \(result.metadata.profileRole) / \(result.metadata.questionCategory) / \(result.metadata.model): \(summary). Preview: \(preview)"
        }

        guard !defectRows.isEmpty else {
            return "## Critical Defects\n\nNo critical defects were detected by the hard rules.\n\n---\n\n"
        }

        return """
        ## Critical Defects

        \(defectRows.joined(separator: "\n"))

        ---

        """
    }

    private static func bestWorstSection(results: [ResponseTestResult]) -> String {
        guard !results.isEmpty else { return "" }

        let sorted = results.sorted { compositeScore($0) < compositeScore($1) }
        let worst = Array(sorted.prefix(min(3, sorted.count)))
        let best = Array(sorted.suffix(min(3, sorted.count)).reversed())

        var markdown = "## Worst 3 Responses\n\n"
        for result in worst {
            markdown += "- \(result.metadata.profileRole) / \(result.metadata.questionCategory) / \(result.metadata.model): \(previewText(result.response, limit: 140))\n"
        }

        markdown += "\n## Best 3 Responses\n\n"
        for result in best {
            markdown += "- \(result.metadata.profileRole) / \(result.metadata.questionCategory) / \(result.metadata.model): \(previewText(result.response, limit: 140))\n"
        }

        markdown += "\n---\n\n"
        return markdown
    }

    private static func dimensionIssues(key: String, results: [ResponseTestResult]) -> [String] {
        switch key {
        case "FlashTierGate":
            return defectCategorySummary(for: results)
        case "Settings_Length":
            return TestQualityRules.lengthScalingIssues(in: results)
        case "Settings_ExperienceLevel":
            return TestQualityRules.experienceScalingIssues(in: results)
        case "Settings_MeetingType":
            return TestQualityRules.meetingTypeFootprintIssues(in: results)
        case "ConversationHandling", "EdgeCases_NonQuestion":
            return TestQualityRules.duplicateNormalizedReplyIssues(in: results)
        default:
            return []
        }
    }

    private static func filterReasons(for result: ResponseTestResult) -> [String] {
        var reasons = hardDefectNotes(for: result)
        if result.relevance?.verdict == "partial" && reasons.isEmpty {
            reasons.append("Partially relevant")
        }
        if reasons.isEmpty {
            reasons.append("Did not meet exportable quality threshold")
        }
        return reasons
    }

    private static func hardDefectNotes(for result: ResponseTestResult) -> [String] {
        TestQualityRules.hardDefectNotes(for: result)
    }

    private static func findingsBreakdownSection(results: [ResponseTestResult]) -> String {
        let productionDefects = results.filter {
            let defects = TestQualityRules.hardDefects(for: $0)
            return defects.contains(.clientCallJargon) ||
                defects.contains(.textIntegrity) ||
                defects.contains(.rawErrorLeak) ||
                defects.contains(.truncation) ||
                defects.contains(.replacementRequired)
        }

        let evaluationRuleDefects = results.filter {
            let defects = TestQualityRules.hardDefects(for: $0)
            return defects.contains(.lowRelevance) || $0.relevance?.verdict == "partial"
        }

        let reliabilityOutliers = results.filter { $0.metadata.latencyMs > 10_000 }

        var markdown = "## Findings Breakdown\n\n"

        markdown += "### Production Defects\n\n"
        if productionDefects.isEmpty {
            markdown += "- None detected.\n\n"
        } else {
            for result in productionDefects.prefix(5) {
                markdown += "- \(result.metadata.model) / \(result.metadata.questionCategory): \(hardDefectNotes(for: result).joined(separator: ", "))\n"
            }
            markdown += "\n"
        }

        markdown += "### Evaluation-Rule Defects\n\n"
        if evaluationRuleDefects.isEmpty {
            markdown += "- None detected.\n\n"
        } else {
            for result in evaluationRuleDefects.prefix(5) {
                let note = result.relevance?.notes.first ?? "Relevance scorer flagged this response."
                markdown += "- \(result.metadata.model) / \(result.metadata.questionCategory): \(note)\n"
            }
            markdown += "\n"
        }

        markdown += "### Reliability Outliers\n\n"
        if reliabilityOutliers.isEmpty {
            markdown += "- None detected.\n\n"
        } else {
            for result in reliabilityOutliers {
                markdown += "- \(result.metadata.model) / \(result.metadata.questionCategory) / \(result.metadata.utteranceIntent): \(result.metadata.latencyMs)ms\n"
            }
            markdown += "\n"
        }

        markdown += "---\n\n"
        return markdown
    }

    private static func defectCategorySummary(for results: [ResponseTestResult]) -> [String] {
        var categories: [String] = []

        let defectCounts = Dictionary(grouping: results.flatMap { TestQualityRules.hardDefects(for: $0) }) { $0 }
            .mapValues(\.count)

        if let count = defectCounts[.clientCallJargon], count > 0 {
            categories.append("client-call jargon \(count)x")
        }
        if let count = defectCounts[.textIntegrity], count > 0 {
            categories.append("text integrity \(count)x")
        }
        if let count = defectCounts[.lowRelevance], count > 0 {
            categories.append("low relevance \(count)x")
        }

        let outliers = results.filter { $0.metadata.latencyMs > 10_000 }
        if !outliers.isEmpty {
            categories.append("latency outliers \(outliers.count)x")
        }

        return categories
    }

    private static func reportConfidenceLabel(for dimensionCount: Int) -> String {
        switch dimensionCount {
        case ..<2:
            return "Low — this artifact covers a narrow slice of the full E2E matrix."
        case 2...6:
            return "Medium — useful directional evidence, but not a full-suite verdict."
        default:
            return "High — broad multi-dimension coverage."
        }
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
        case "FlashTierGate": return "Flash-Tier Release Gate"
        default: return key
        }
    }
}

// MARK: - JSON Export

extension ResponseExporter {
    public static func exportAsJSON(
        results: [ResponseTestResult],
        outputDirectory: URL
    ) -> URL? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        guard let data = try? encoder.encode(results) else {
            print("❌ Failed to encode results as JSON")
            return nil
        }

        let fileURL = outputDirectory.appendingPathComponent("responses_\(sanitizedTimestamp()).json")
        do {
            try data.write(to: fileURL)
            print("📋 Exported JSON to: \(fileURL.path)")
            return fileURL
        } catch {
            print("❌ Failed to write JSON: \(error)")
            return nil
        }
    }

    fileprivate static func isExportable(_ result: ResponseTestResult) -> Bool {
        let text = result.response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return false }
        guard !text.hasPrefix("ERROR:") else { return false }
        guard !ResponseQualityValidator.isLikelyCutOff(text, minimumWordsForSignal: 4) else { return false }
        guard result.qualityScore?.requiresReplacement != true else { return false }
        guard result.relevance?.verdict != "fail" else { return false }
        guard TestQualityRules.hardDefects(for: result).isEmpty else { return false }
        return true
    }
}

// MARK: - Helpers

private extension ResponseExporter {
    static func convertTextFileToDocx(inputURL: URL, outputDirectory: URL, baseName: String) -> URL? {
        let outputURL = outputDirectory.appendingPathComponent("\(baseName).docx")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/textutil")
        process.arguments = [
            "-convert", "docx",
            "-output", outputURL.path,
            inputURL.path
        ]

        do {
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: outputURL.path) else {
                print("❌ textutil failed to create DOCX")
                return nil
            }
            return outputURL
        } catch {
            print("❌ Failed to convert report to DOCX: \(error)")
            return nil
        }
    }

    static func sanitizedTimestampedName(_ base: String, ext: String) -> String {
        "\(base)_\(sanitizedTimestamp()).\(ext)"
    }

    static func sanitizedTimestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: ".", with: "")
    }

    static func wordCount(_ text: String) -> Int {
        TestQualityRules.wordCount(text)
    }

    static func average(_ values: [Float]) -> Float {
        guard !values.isEmpty else { return 0 }
        return values.reduce(0, +) / Float(values.count)
    }

    static func compositeScore(_ result: ResponseTestResult) -> Float {
        let quality = result.qualityScore?.adjustedConfidence ?? 0
        let relevance = result.relevance?.score ?? 0
        let defectsPenalty = Float(TestQualityRules.hardDefects(for: result).count) * 0.35
        return quality * 0.6 + relevance * 0.4 - defectsPenalty
    }

    static func previewText(_ text: String, limit: Int) -> String {
        String(text.prefix(limit)).replacingOccurrences(of: "\n", with: " ")
    }
}
