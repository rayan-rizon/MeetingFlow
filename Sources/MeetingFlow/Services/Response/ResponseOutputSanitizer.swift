import Foundation

/// Strips internal model reasoning and unresolved template placeholders
/// from response text before it reaches the UI layer.
enum ResponseOutputSanitizer {

    static func sanitize(_ text: String) -> String {
        var result = text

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

        return result
    }

    // MARK: - Private Helpers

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

        // 1. Repair camelCase mergers (e.g. "myExperience")
        if let camelRegex = try? NSRegularExpression(pattern: #"([a-z])([A-Z])"#, options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = camelRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1 $2")
        }

        // 2. Repair common high-frequency lowercase mergers seen in Flash model output
        let commonMergers = [
            "technicalrequirements", "myexperience", "directlytranslates", "directlydrive",
            "thekey", "themost", "focuson", "goingwell", "digginginto", "toreproduce",
            "confirmthe", "meantthat", "wherethe", "duringpeak", "stabledelivery",
            "criticalincidents", "asituation", "irecall", "forthat", "andthe"
        ]
        
        for merger in commonMergers {
            let pattern = #"\b\#(merger)\b"#
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                // We determine the best split point manually for these specific cases
                let fixed: String
                switch merger {
                case "technicalrequirements": fixed = "technical requirements"
                case "myexperience": fixed = "my experience"
                case "directlytranslates": fixed = "directly translates"
                case "directlydrive": fixed = "directly drive"
                case "thekey": fixed = "the key"
                case "themost": fixed = "the most"
                case "focuson": fixed = "focus on"
                case "goingwell": fixed = "going well"
                case "digginginto": fixed = "digging into"
                case "toreproduce": fixed = "to reproduce"
                case "confirmthe": fixed = "confirm the"
                case "meantthat": fixed = "meant that"
                case "wherethe": fixed = "where the"
                case "duringpeak": fixed = "during peak"
                case "stabledelivery": fixed = "stable delivery"
                case "criticalincidents": fixed = "critical incidents"
                case "asituation": fixed = "a situation"
                case "irecall": fixed = "I recall"
                case "forthat": fixed = "for that"
                case "andthe": fixed = "and the"
                default: continue
                }
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: fixed)
            }
        }

        if let bulletRegex = try? NSRegularExpression(pattern: #"(^|\n)([\-\•\*])(?=[A-Za-z])"#, options: []) {
            let range = NSRange(result.startIndex..., in: result)
            result = bulletRegex.stringByReplacingMatches(in: result, range: range, withTemplate: "$1$2 ")
        }

        return result
    }
}
