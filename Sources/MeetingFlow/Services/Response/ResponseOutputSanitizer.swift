import Foundation
#if canImport(MeetingFlowCore)
import MeetingFlowCore   // Shared Rust core (UniFFI) — byte-exact output sanitizer
#endif

/// Strips internal model reasoning and unresolved template placeholders
/// from response text before it reaches the UI layer.
enum ResponseOutputSanitizer {

    /// Sanitize model output before it reaches the UI. Delegates to the shared
    /// Rust core (byte-exact, golden-gated); native impl kept under #else.
    static func sanitize(_ text: String) -> String {
        #if canImport(MeetingFlowCore)
        return MeetingFlowCore.sanitizeResponseOutput(text: text)
        #else
        return sanitizeNative(text)
        #endif
    }

    private static func sanitizeNative(_ text: String) -> String {
        var result = text

        // 0. Strip ERROR: text and API error messages
        result = stripErrorText(result)

        // 1. Strip delimiter blocks (CoT self-correction sections)
        result = stripDelimiterBlocks(result)

        // 2. Strip XML-style reasoning tags: <thinking>...</thinking>, <reasoning>...</reasoning>, etc.
        result = stripXMLReasoningTags(result)

        // 3. Strip HTML comment blocks: <!-- ... -->
        result = stripHTMLComments(result)

        // 4. Strip lines starting with meta-commentary markers
        let metaPatterns = [
            #"^\*?Self-correction:.*$"#,
            #"^\*?Revised approach:.*$"#,
            #"^\*?Internal note:.*$"#,
            #"^\*?Note to self:.*$"#,
            #"^\*?Thinking:.*$"#,
            #"^\*?Reasoning:.*$"#,
            #"^\*?Analysis:.*$"#,
            #"^\*?Let me think.*$"#,
            #"^\*?Wait,.*$"#,
            #"^\*?Actually,.*$"#,
            #"^\*?Hmm,.*$"#,
            #"^\*?On second thought.*$"#,
            #"^\*?Correction:.*$"#,
            #"^\*?Re-evaluating:.*$"#,
            // Add meta-reasoning phrases that expose AI's internal process
            #"^\*?My answer should be.*$"#,
            #"^\*?Since I don't have context.*$"#,
            #"^\*?I'll assume.*$"#,
            #"^\*?Based on what I think they're asking.*$"#,
        ]
        for pattern in metaPatterns {
            result = (try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines, .caseInsensitive]))
                .flatMap { regex in
                    let range = NSRange(result.startIndex..., in: result)
                    return regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
                } ?? result
        }

        // 5. Strip unresolved placeholder tokens — covers lowercase, capitalized, ALL CAPS, and multi-word
        //    e.g. [mention a specific...], [Insert company name], [Previous Company Name], [YOUR EXPERIENCE]
        //    Broad pattern: any [content] where content is 3+ non-bracket chars (catches all known variants)
        let placeholderPatterns = [
            #"\[[a-z][^\]]{2,}\]"#,           // lowercase start: [mention a specific...]
            #"\[[A-Z][^\]]{2,}\]"#,            // Uppercase start: [Previous Company Name], [Insert X]
            #"\[[A-Z]{2,}[^\]]*\]"#,           // ALL CAPS start: [YOUR EXPERIENCE]
        ]
        for pattern in placeholderPatterns {
            result = (try? NSRegularExpression(pattern: pattern, options: []))
                .flatMap { regex in
                    let range = NSRange(result.startIndex..., in: result)
                    return regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
                } ?? result
        }

        // 6. Collapse consecutive blank lines left by stripping
        result = result.components(separatedBy: "\n")
            .reduce(into: [String]()) { acc, line in
                if line.trimmingCharacters(in: .whitespaces).isEmpty &&
                   acc.last?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                    return
                }
                acc.append(line)
            }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 7. Repair recurring spacing artifacts seen in streamed model output.
        result = repairKnownSpacingArtifacts(result)
        result = repairSplitProperNouns(result)

        // 8. If the text was only an error payload, return a neutral conversational fallback.
        if result.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           text.range(of: #"\b(error|failed|timeout|exception|api)\b"#, options: [.regularExpression, .caseInsensitive]) != nil {
            return "I'm with you — could you repeat that?"
        }

        return result
    }

    // MARK: - Private Helpers

    /// Strips ERROR: messages and API error text that may leak into responses.
    private static func stripErrorText(_ text: String) -> String {
        var result = text
        
        // Strip lines starting with ERROR: or Error:
        let errorPatterns = [
            #"^ERROR:.*$"#,
            #"^Error:.*$"#,
            #"^API Error:.*$"#,
            #"^Gemini API Error:.*$"#,
            #"^\[[A-Z0-9_ -]*(ERROR|FAILED|FAILURE|TIMEOUT|RATE_LIMIT)[A-Z0-9_ -]*\]\s*:.*$"#,
            #"^No response from.*API.*$"#,
            #"^Request failed:.*$"#,
            #"^HTTP \d+ error:.*$"#,
        ]
        for pattern in errorPatterns {
            result = (try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines, .caseInsensitive]))
                .flatMap { regex in
                    let range = NSRange(result.startIndex..., in: result)
                    return regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
                } ?? result
        }
        
        // Strip lines containing common error indicators
        let inlineErrorPattern = #"\b(ERROR|error|failed|timeout|exception|crash|fatal)\b.*\bAPI\b.*"#
        if let regex = try? NSRegularExpression(pattern: inlineErrorPattern, options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        
        return result
    }

    /// Strips `---` and `***` delimited blocks (CoT self-correction sections).
    private static func stripDelimiterBlocks(_ text: String) -> String {
        var result = text
        let patterns = [
            #"---\n[\s\S]*?---"#,
            #"\*\*\*\n[\s\S]*?\*\*\*"#,
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        return result
    }

    /// Strips XML-style reasoning tags and their content.
    private static func stripXMLReasoningTags(_ text: String) -> String {
        var result = text
        let tags = ["thinking", "reasoning", "reflection", "analysis", "scratchpad", "internal", "meta"]
        for tag in tags {
            let pattern = #"<\#(tag)>[\s\S]*?</\#(tag)>"#
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { continue }
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
        }
        return result
    }

    /// Strips HTML comment blocks.
    private static func stripHTMLComments(_ text: String) -> String {
        let pattern = #"<!--[\s\S]*?-->"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    private static func repairKnownSpacingArtifacts(_ text: String) -> String {
        var result = text

        // 1. Repair camelCase mergers (e.g. "myExperience", "Tobuild", "Myfirst")
        // Match: lowercase+uppercase OR capital+lowercase mid-word
        if let camelRegex = try? NSRegularExpression(pattern: #"([a-z])([A-Z])"#, options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = camelRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1 $2")
        }
        
        // 1b. Repair start-of-word capital mergers (e.g., "Tobuild", "Myfirst")
        if let startCapRegex = try? NSRegularExpression(pattern: #"\b([A-Z])([a-z]+[a-z])([a-z]+)\b"#, options: []) {
            let range = NSRange(result.startIndex..., in: result)
            // This will catch words like "Tobuild" and split into "To build"
            let matches = startCapRegex.matches(in: result, range: range).reversed()
            for match in matches {
                if match.numberOfRanges >= 4,
                   let wordRange = Range(match.range, in: result),
                   let firstPartRange = Range(match.range(at: 1), in: result),
                   let middlePartRange = Range(match.range(at: 2), in: result) {
                    // Simple heuristic: if the second part looks like a standalone word (4+ chars), split it
                    if middlePartRange.upperBound.utf16Offset(in: result) - middlePartRange.lowerBound.utf16Offset(in: result) >= 3 {
                        let firstPart = String(result[firstPartRange])
                        let rest = String(result[middlePartRange.lowerBound...])
                        // Only split if it looks reasonable (avoid breaking legitimate compound words)
                        if ["To", "My", "We", "On", "In", "At", "Of", "For"].contains(firstPart) {
                            result.replaceSubrange(wordRange, with: "\(firstPart) \(rest)")
                        }
                    }
                }
            }
        }

        // 2. Repair common high-frequency lowercase mergers seen in Flash model output
        let commonMergers = [
            ("ofthese", "of these"),
            ("ofthe", "of the"),
            ("ona", "on a"),
            ("lookingfor", "looking for"),
            ("backfor", "back for"),
            ("wewere", "we were"),
            ("forthat", "for that"),
            ("andthe", "and the"),
            ("technicalrequirements", "technical requirements"),
            ("myexperience", "my experience"),
            ("directlytranslates", "directly translates"),
            ("directlydrive", "directly drive"),
            ("thekey", "the key"),
            ("themost", "the most"),
            ("focuson", "focus on"),
            ("goingwell", "going well"),
            ("digginginto", "digging into"),
            ("toreproduce", "to reproduce"),
            ("confirmthe", "confirm the"),
            ("meantthat", "meant that"),
            ("wherethe", "where the"),
            ("duringpeak", "during peak"),
            ("stabledelivery", "stable delivery"),
            ("criticalincidents", "critical incidents"),
            ("asituation", "a situation"),
            ("irecall", "I recall"),
            ("iapproach", "I approach"),
            ("mytesting", "my testing"),
            ("thatmigration", "that migration"),
            ("myfirst", "my first"),
            ("tobuild", "to build"),
            ("wheni", "when I"),
            ("wethen", "we then"),
        ]
        
        for (merger, replacement) in commonMergers {
            let pattern = #"\b\#(merger)\b"#
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: replacement)
            }
        }

        if let bulletRegex = try? NSRegularExpression(pattern: #"(^|\n)([\-\•\*])(?=[A-Za-z])"#, options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = bulletRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1$2 ")
        }

        return result
    }
    
    private static let splitProperNounMap: [(broken: String, fixed: String)] = [
        ("postgre sql", "PostgreSQL"),
        ("no sql",      "NoSQL"),
        ("my sql",      "MySQL"),
        ("mongo db",    "MongoDB"),
        ("dynamo db",   "DynamoDB"),
        ("rabbit mq",   "RabbitMQ"),
        ("io t",        "IoT"),
        ("graph ql",    "GraphQL"),
        ("git hub",     "GitHub"),
        ("git lab",     "GitLab"),
        ("kube rnetes", "Kubernetes"),
        ("terra form",  "Terraform"),
    ]
    
    private static func repairSplitProperNouns(_ text: String) -> String {
        var result = text
        for (broken, fixed) in splitProperNounMap {
            let pattern = #"\b\#(broken)\b"#
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: fixed)
            }
        }
        
        // Also fix percentage splitting e.g. "3 0%" -> "30%", "4 5%" -> "45%"
        if let regex = try? NSRegularExpression(pattern: #"\b(\d)\s(\d+%)\b"#, options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1$2")
        }
        return result
    }
}
