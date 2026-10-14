//! Code analysis — prompt construction and response parsing for the
//! screenshot → problem → solution flow.
//!
//! Canonical port of the macOS `CodeAnalysisService.swift` (source of truth;
//! the C# copy used a drifted prompt/response format). Vision/HTTP calls and
//! UI state stay platform-side; both platforms delegate prompts and parsing
//! here.

use once_cell::sync::Lazy;
use regex::Regex;

// ─────────────────────────────────────────────
// MARK: - Types
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CodeProblemType {
    Algorithm,
    DataStructure,
    SystemDesign,
    Sql,
    Debugging,
    General,
}

impl CodeProblemType {
    pub fn display_name(&self) -> &'static str {
        match self {
            CodeProblemType::Algorithm => "Algorithm",
            CodeProblemType::DataStructure => "Data Structure",
            CodeProblemType::SystemDesign => "System Design",
            CodeProblemType::Sql => "SQL",
            CodeProblemType::Debugging => "Debugging",
            CodeProblemType::General => "General",
        }
    }

    fn from_raw(raw: &str) -> Self {
        match raw.trim().to_lowercase().as_str() {
            "algorithm" => CodeProblemType::Algorithm,
            "data_structure" => CodeProblemType::DataStructure,
            "system_design" => CodeProblemType::SystemDesign,
            "sql" | "database" => CodeProblemType::Sql, // "database" = legacy Windows taxonomy
            "debugging" => CodeProblemType::Debugging,
            _ => CodeProblemType::General, // includes legacy "frontend"
        }
    }
}

/// Structured result of a screenshot analysis.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CodeAnalysisResult {
    pub contains_code: bool,
    pub screen_context: String,
    pub problem_statement: String,
    pub extracted_code: String,
    pub language: String,
    pub problem_type: CodeProblemType,
    pub constraints: String,
}

/// AI-generated solution for a detected coding problem.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CodeSolution {
    pub code: String,
    pub language: String,
    pub explanation: String,
    pub time_complexity: String,
    pub space_complexity: String,
    pub approach: String,
}

// ─────────────────────────────────────────────
// MARK: - Prompts
// ─────────────────────────────────────────────

/// Vision prompt for screenshot analysis (Swift-canonical format).
#[uniffi::export]
pub fn build_code_analysis_prompt() -> String {
    r#"Analyze this screenshot carefully. Respond in EXACTLY this format with no extra text:

CONTAINS_CODE: true/false
SCREEN_CONTEXT: (1-2 sentence description of what's visible on screen)
PROBLEM_STATEMENT: (if code/problem visible, describe the problem being asked. If none, write "none")
EXTRACTED_CODE: (if code visible, extract it exactly. If none, write "none")
LANGUAGE: (programming language detected, or "none")
PROBLEM_TYPE: (one of: algorithm, data_structure, system_design, sql, debugging, general)
CONSTRAINTS: (any constraints mentioned like time/space limits, input size, etc. If none, write "none")"#
        .to_string()
}

/// Solution-generation prompt for a detected problem (Swift-canonical format).
#[uniffi::export]
pub fn build_code_solution_prompt(analysis: CodeAnalysisResult) -> String {
    let existing_code = if !analysis.extracted_code.is_empty() && analysis.extracted_code != "none"
    {
        format!(
            "**Existing Code:**\n```{}\n{}\n```",
            analysis.language, analysis.extracted_code
        )
    } else {
        String::new()
    };
    let constraints = if !analysis.constraints.is_empty() && analysis.constraints != "none" {
        format!("**Constraints:** {}", analysis.constraints)
    } else {
        String::new()
    };
    let language = if analysis.language.is_empty() || analysis.language == "none" {
        "Python"
    } else {
        &analysis.language
    };

    format!(
        r#"Solve the problem currently on the user's screen.

**Problem:** {}

{}

{}

**Language:** {}

Respond in EXACTLY this format:

APPROACH: (1-2 sentence explanation. If no problem/code is found to solve, write exactly "none")
TIME_COMPLEXITY: O(...) (or "none")
SPACE_COMPLEXITY: O(...) (or "none")
EXPLANATION: (brief step-by-step explanation, 3-5 lines max. If no problem found, write exactly "none")
CODE:
```
(complete, clean, optimized solution code. If no problem found, leave empty.)
```"#,
        analysis.problem_statement, existing_code, constraints, language
    )
}

/// System instruction for solution generation. `role` may be empty.
///
/// Deliberately not interview-specific. The same screen-capture path now serves
/// design reviews, incident calls, and pairing sessions, where "coding interview
/// coach" produced answers pitched at an interviewer who is not in the room. The
/// explanation is written to be *said*, because that is what the user does with
/// it — see the length-floor note in
/// [`response_text_processor`](crate::response_text_processor) for the same
/// principle applied to spoken answers.
#[uniffi::export]
pub fn build_code_solution_system_instruction(role: String) -> String {
    let role_line = if role.is_empty() {
        String::new()
    } else {
        format!("You are helping a {role}.")
    };
    format!(
        "You are an expert programmer helping someone who is live in a meeting. \
         Write correct, clean, production-ready code in the language already in use. \
         Explain the approach in plain language the user could say out loud, in one or two sentences. \
         Name the real trade-off you are making instead of claiming the solution is optimal. {role_line}"
    )
    .trim_end()
    .to_string()
}

// ─────────────────────────────────────────────
// MARK: - Parsers
// ─────────────────────────────────────────────

/// Parse the vision model's structured analysis response.
#[uniffi::export]
pub fn parse_code_analysis_response(response: String) -> CodeAnalysisResult {
    let extract = |key: &str| extract_value(&response, key);

    // Multi-line EXTRACTED_CODE (between EXTRACTED_CODE: and LANGUAGE:)
    let multiline_code = extract_multiline_value(&response, "EXTRACTED_CODE", "LANGUAGE");

    let contains_code_raw = extract("CONTAINS_CODE").to_lowercase();
    // Canonical prompt says true/false; accept legacy yes/no responses too.
    let contains_code = contains_code_raw.contains("true") || contains_code_raw.starts_with("yes");

    let screen_context = extract("SCREEN_CONTEXT");
    let problem_statement = extract("PROBLEM_STATEMENT");
    let language = extract("LANGUAGE");
    let problem_type = CodeProblemType::from_raw(&extract("PROBLEM_TYPE"));
    let constraints = extract("CONSTRAINTS");

    let extracted_code = if multiline_code.is_empty() {
        extract("EXTRACTED_CODE")
    } else {
        multiline_code
    };

    CodeAnalysisResult {
        contains_code,
        screen_context: if screen_context.is_empty() {
            "Screen content captured".to_string()
        } else {
            screen_context
        },
        problem_statement: none_to_empty(problem_statement),
        extracted_code: none_to_empty(extracted_code),
        language: none_to_empty(language),
        problem_type,
        constraints: none_to_empty(constraints),
    }
}

/// Parse the solution model's structured response.
#[uniffi::export]
pub fn parse_code_solution_response(response: String, language: String) -> CodeSolution {
    let extract = |key: &str| strip_none_marker(extract_value(&response, key));

    let code = strip_none_marker(extract_code_block(&response));
    let explanation =
        strip_none_marker(extract_multiline_value(&response, "EXPLANATION", "CODE"));

    let language = if language.is_empty() || language == "none" {
        "Python".to_string()
    } else {
        language
    };

    CodeSolution {
        code,
        language,
        explanation: if explanation.is_empty() {
            extract("EXPLANATION")
        } else {
            explanation
        },
        time_complexity: extract("TIME_COMPLEXITY"),
        space_complexity: extract("SPACE_COMPLEXITY"),
        approach: extract("APPROACH"),
    }
}

/// Placeholder markers ("none", "n/a") the model emits for absent fields.
fn strip_none_marker(value: String) -> String {
    let lower = value.to_lowercase();
    if lower == "none" || lower == "n/a" {
        String::new()
    } else {
        value
    }
}

// ─────────────────────────────────────────────
// MARK: - Extraction helpers (Swift parity)
// ─────────────────────────────────────────────

/// First line starting with `KEY:` (case-insensitive), value after the colon.
fn extract_value(text: &str, key: &str) -> String {
    let prefix = format!("{}:", key.to_uppercase());
    for line in text.lines() {
        let trimmed = line.trim();
        if trimmed.to_uppercase().starts_with(&prefix) {
            return trimmed[prefix.len()..].trim().to_string();
        }
    }
    String::new()
}

/// Content between `START_KEY:` and `END_KEY:` lines, including the remainder
/// of the start line (unless empty or "none").
fn extract_multiline_value(text: &str, start_key: &str, end_key: &str) -> String {
    let start_prefix = format!("{}:", start_key.to_uppercase());
    let end_prefix = format!("{}:", end_key.to_uppercase());

    let mut capturing = false;
    let mut lines: Vec<String> = Vec::new();

    for line in text.lines() {
        let trimmed = line.trim();
        let upper = trimmed.to_uppercase();
        if upper.starts_with(&end_prefix) || upper.starts_with(&format!("```{end_prefix}")) {
            break;
        }
        if capturing {
            lines.push(line.to_string());
        } else if upper.starts_with(&start_prefix) {
            lines.extend(start_line_remainder(trimmed, start_prefix.len()));
            capturing = true;
        }
    }

    lines.join("\n").trim().to_string()
}

/// The value after `KEY:` on the section's first line, unless empty/"none".
fn start_line_remainder(trimmed_line: &str, prefix_len: usize) -> Option<String> {
    let after_key = trimmed_line[prefix_len..].trim();
    if after_key.is_empty() || after_key == "none" {
        None
    } else {
        Some(after_key.to_string())
    }
}

static CODE_BLOCK_RE: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"```(?:[a-zA-Z0-9_+#.-]*|CODE:)\r?\n([\s\S]*?)```").expect("static regex"));

/// First fenced code block; falls back to the CODE: section with fences stripped.
fn extract_code_block(text: &str) -> String {
    if let Some(captures) = CODE_BLOCK_RE.captures(text) {
        return captures[1].trim().to_string();
    }
    extract_multiline_value(text, "CODE", "---END---")
        .replace("```", "")
        .trim()
        .to_string()
}

fn none_to_empty(value: String) -> String {
    if value == "none" {
        String::new()
    } else {
        value
    }
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;

    const ANALYSIS_RESPONSE: &str = r#"CONTAINS_CODE: true
SCREEN_CONTEXT: A LeetCode problem page showing an array question.
PROBLEM_STATEMENT: Find two numbers in an array that sum to a target.
EXTRACTED_CODE: def two_sum(nums, target):
    pass
LANGUAGE: Python
PROBLEM_TYPE: algorithm
CONSTRAINTS: 2 <= nums.length <= 10^4"#;

    #[test]
    fn parses_analysis_response() {
        let result = parse_code_analysis_response(ANALYSIS_RESPONSE.to_string());
        assert!(result.contains_code);
        assert_eq!(
            (result.problem_type, result.language.as_str(), result.constraints.as_str()),
            (CodeProblemType::Algorithm, "Python", "2 <= nums.length <= 10^4")
        );
        // Multi-line capture keeps both the signature and the body.
        assert!(result.extracted_code.contains("def two_sum") && result.extracted_code.contains("pass"));
    }

    #[test]
    fn analysis_none_fields_become_empty() {
        let response = "CONTAINS_CODE: false\nSCREEN_CONTEXT: A slide deck.\nPROBLEM_STATEMENT: none\nEXTRACTED_CODE: none\nLANGUAGE: none\nPROBLEM_TYPE: general\nCONSTRAINTS: none";
        let result = parse_code_analysis_response(response.to_string());
        assert!(!result.contains_code);
        // Every `none` field maps to an empty string.
        assert_eq!(
            (
                result.problem_statement.as_str(),
                result.extracted_code.as_str(),
                result.language.as_str(),
                result.constraints.as_str(),
            ),
            ("", "", "", "")
        );
    }

    #[test]
    fn analysis_accepts_legacy_yes_and_database_taxonomy() {
        let response = "CONTAINS_CODE: yes\nSCREEN_CONTEXT: SQL editor.\nPROBLEM_TYPE: database";
        let result = parse_code_analysis_response(response.to_string());
        assert!(result.contains_code);
        assert_eq!(result.problem_type, CodeProblemType::Sql);
    }

    #[test]
    fn analysis_defaults_screen_context() {
        let result = parse_code_analysis_response("CONTAINS_CODE: false".to_string());
        assert_eq!(result.screen_context, "Screen content captured");
        assert_eq!(result.problem_type, CodeProblemType::General);
    }

    const SOLUTION_RESPONSE: &str = r#"APPROACH: Use a hash map for one-pass lookup.
TIME_COMPLEXITY: O(n)
SPACE_COMPLEXITY: O(n)
EXPLANATION: Iterate once, storing complements.
Check each number against the map.
CODE:
```python
def two_sum(nums, target):
    seen = {}
    for i, n in enumerate(nums):
        if target - n in seen:
            return [seen[target - n], i]
        seen[n] = i
```"#;

    #[test]
    fn parses_solution_response() {
        let solution = parse_code_solution_response(SOLUTION_RESPONSE.to_string(), "Python".to_string());
        assert_eq!(
            (
                solution.approach.as_str(),
                solution.time_complexity.as_str(),
                solution.space_complexity.as_str(),
            ),
            ("Use a hash map for one-pass lookup.", "O(n)", "O(n)")
        );
        // Code is captured without the markdown fences.
        assert!(solution.code.contains("def two_sum") && !solution.code.contains("```"));
        // Explanation keeps both of its lines.
        assert!(
            solution.explanation.contains("storing complements")
                && solution.explanation.contains("against the map")
        );
    }

    #[test]
    fn solution_defaults_language_to_python() {
        let solution = parse_code_solution_response(SOLUTION_RESPONSE.to_string(), "none".to_string());
        assert_eq!(solution.language, "Python");
    }

    #[test]
    fn solution_none_values_become_empty() {
        let response = "APPROACH: none\nTIME_COMPLEXITY: n/a\nSPACE_COMPLEXITY: none\nEXPLANATION: none\nCODE:\n```\n```";
        let solution = parse_code_solution_response(response.to_string(), "Go".to_string());
        // `none` / `n/a` values all map to empty strings.
        assert_eq!(
            (
                solution.approach.as_str(),
                solution.time_complexity.as_str(),
                solution.explanation.as_str(),
                solution.code.as_str(),
            ),
            ("", "", "", "")
        );
    }

    #[test]
    fn solution_code_fallback_without_fences() {
        let response = "APPROACH: Sort first.\nCODE:\nsorted(nums)[0]";
        let solution = parse_code_solution_response(response.to_string(), "Python".to_string());
        assert_eq!(solution.code, "sorted(nums)[0]");
    }

    #[test]
    fn solution_accepts_code_label_inside_fence_without_leaking_into_explanation() {
        let response = "EXPLANATION: Keep claim and update atomic.\r\n```CODE:\r\ndef apply_event(event):\r\n    return event.id\r\n```";
        let solution = parse_code_solution_response(response.to_string(), "Python".to_string());
        assert_eq!(solution.explanation, "Keep claim and update atomic.");
        assert_eq!(solution.code, "def apply_event(event):\r\n    return event.id");
    }

    #[test]
    fn solution_accepts_cpp_fence_with_windows_line_endings() {
        let response = "CODE:\r\n```c++\r\nint main() { return 0; }\r\n```";
        let solution = parse_code_solution_response(response.to_string(), "C++".to_string());
        assert_eq!(solution.code, "int main() { return 0; }");
    }

    #[test]
    fn solution_prompt_includes_analysis_fields() {
        let analysis = CodeAnalysisResult {
            contains_code: true,
            screen_context: "ctx".to_string(),
            problem_statement: "Reverse a linked list".to_string(),
            extracted_code: "struct Node;".to_string(),
            language: "C++".to_string(),
            problem_type: CodeProblemType::DataStructure,
            constraints: "O(1) space".to_string(),
        };
        let prompt = build_code_solution_prompt(analysis);
        for expected in [
            "Reverse a linked list",
            "struct Node;",
            "**Constraints:** O(1) space",
            "**Language:** C++",
        ] {
            assert!(prompt.contains(expected), "prompt missing: {expected}");
        }
    }

    #[test]
    fn system_instruction_embeds_role() {
        let with_role = build_code_solution_system_instruction("Data Engineer".to_string());
        assert!(with_role.contains("You are helping a Data Engineer."));
        let without = build_code_solution_system_instruction(String::new());
        assert!(!without.contains("helping a"));
        // The instruction no longer assumes the user is in an interview — the
        // same path now serves design reviews and incident calls.
        assert!(!with_role.to_lowercase().contains("interview"));
        assert!(!with_role.to_lowercase().contains("candidate"));
    }
}
