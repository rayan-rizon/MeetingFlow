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
    /// Input/output examples shown on screen, verbatim, joined with " | ".
    /// The solver traces its code against them, which is what catches the
    /// off-by-one a confident-looking answer otherwise ships with.
    #[uniffi(default = "")]
    pub examples: String,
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
    /// Edge cases and how the code handles each.
    #[uniffi(default = [])]
    pub edge_cases: Vec<String>,
    /// One line per on-screen example: the traced result and whether it matched.
    #[uniffi(default = [])]
    pub checks: Vec<String>,
    /// For a debugging problem: what was changed in the user's code and why.
    #[uniffi(default = "")]
    pub changes: String,
    /// Runnable checks the model wrote for the examples, each `CALL ==> EXPECTED`
    /// (see [`crate::code_verification`]). Empty for languages that cannot be run.
    #[uniffi(default = [])]
    pub tests: Vec<String>,
    /// Set once the code was actually run, to what ran it ("Python 3.12.4").
    /// While empty, `checks` are only what the model says it traced by hand.
    #[uniffi(default = "")]
    pub verified_by: String,
}

impl CodeSolution {
    /// Checks reported as matching the expected output. After a real run only a
    /// line that starts with the check mark counts, so a call that happens to
    /// contain the word "pass" can never raise the number.
    pub fn passing_check_count(&self) -> u32 {
        if !self.verified_by.is_empty() {
            return self.checks.iter().filter(|check| check.trim_start().starts_with('✓')).count() as u32;
        }
        self.checks.iter().filter(|check| check_passed(check)).count() as u32
    }
}

/// Whether one traced example line reports a match.
///
/// The prompt asks for ✓ / ✗, but models also write "pass", "matches" or
/// "correct". A line that says neither is not counted as passing: a badge that
/// claims more than the model said is worse than one that claims less.
fn check_passed(line: &str) -> bool {
    let lower = line.to_lowercase();
    if line.contains('✗') || line.contains('❌') || lower.contains("fail") || lower.contains("mismatch") {
        return false;
    }
    line.contains('✓') || line.contains('✔') || line.contains('✅')
        || lower.contains("pass") || lower.contains("matches") || lower.contains("correct")
}

#[uniffi::export]
pub fn code_solution_passing_check_count(solution: CodeSolution) -> u32 {
    solution.passing_check_count()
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
    build_code_solution_prompt_with(analysis, String::new())
}

/// Sentinel for "use whatever language is on screen".
pub const AUTO_LANGUAGE: &str = "auto";

/// The language a solution should be written in.
///
/// A bug fix is always written in the code's own language: translating
/// someone's broken Java into Python is not a fix. Otherwise an explicit
/// preference wins, then the language on screen, then Python.
#[uniffi::export]
pub fn resolve_solution_language(
    screen_language: String,
    preferred_language: String,
    problem_type: CodeProblemType,
) -> String {
    let screen = meaningful(&screen_language);
    let preferred = meaningful(&preferred_language)
        .filter(|lang| !lang.eq_ignore_ascii_case(AUTO_LANGUAGE));
    if problem_type == CodeProblemType::Debugging {
        if let Some(screen) = screen {
            return screen.to_string();
        }
    }
    preferred.or(screen).unwrap_or("Python").to_string()
}

fn meaningful(value: &str) -> Option<&str> {
    let trimmed = value.trim();
    if trimmed.is_empty() || trimmed.eq_ignore_ascii_case("none") {
        None
    } else {
        Some(trimmed)
    }
}

/// Solution prompt with the user's language preference applied.
///
/// The format puts APPROACH first because the answer streams: the sentence the
/// user says out loud is on screen within a second, while the code is still
/// being written. CHECKS come after CODE on purpose — tracing the examples
/// through code that has already been written is what makes them a check
/// rather than a restatement of the expected output.
#[uniffi::export]
pub fn build_code_solution_prompt_with(
    analysis: CodeAnalysisResult,
    preferred_language: String,
) -> String {
    let language = resolve_solution_language(
        analysis.language.clone(),
        preferred_language,
        analysis.problem_type,
    );
    let screen_language = meaningful(&analysis.language).unwrap_or("").to_string();
    let is_debugging = analysis.problem_type == CodeProblemType::Debugging;

    let mut context = format!("**Problem:** {}\n", analysis.problem_statement.trim());
    if let Some(code) = meaningful(&analysis.extracted_code) {
        let label = if is_debugging { "Code with the bug" } else { "Code on screen (starter code or the user's attempt)" };
        context.push_str(&format!("\n**{label}:**\n```{screen_language}\n{code}\n```\n"));
    }
    if let Some(examples) = meaningful(&analysis.examples) {
        context.push_str(&format!("\n**Examples shown on screen:** {examples}\n"));
    }
    if let Some(constraints) = meaningful(&analysis.constraints) {
        context.push_str(&format!("\n**Constraints:** {constraints}\n"));
    }
    context.push_str(&format!("\n**Language:** {language}\n"));

    let mut rules = vec![
        "Keep the exact function signature, class name and parameter names from the code on screen when there is one.".to_string(),
        "Choose the best approach for the stated constraints, and say so if a simpler one would also pass.".to_string(),
        "Comment only the non-obvious steps.".to_string(),
    ];
    if !screen_language.is_empty() && !screen_language.eq_ignore_ascii_case(&language) && !is_debugging {
        rules.push(format!(
            "The screen shows {screen_language}; write the solution in {language} and translate the signature faithfully."
        ));
    }
    if is_debugging {
        rules.push("This is a bug fix: change as little as possible, keep everything else identical, and return the whole corrected code.".to_string());
    }
    let rules = rules
        .iter()
        .map(|rule| format!("- {rule}"))
        .collect::<Vec<_>>()
        .join("\n");

    let changes_line = if is_debugging {
        "CHANGES: what you changed and why it fixes the failure, max 30 words"
    } else {
        "CHANGES: none"
    };

    let tests_block = crate::code_verification::tests_prompt_block(&language);

    format!(
        r#"Solve the problem on the user's screen. They are live in a meeting: they will say your approach out loud and type your code.

{context}
Rules:
{rules}

Respond in EXACTLY this format:

APPROACH: 1-2 sentences the user can say out loud. Write "none" if there is nothing to solve.
TIME_COMPLEXITY: O(...) or "none"
SPACE_COMPLEXITY: O(...) or "none"
{changes_line}
CODE:
```{language_tag}
the complete, correct solution
```
{tests_block}CHECKS:
- Example 1: input → what your code returns (expected ...) ✓ or ✗
- one line per example shown on screen; write "- none" if there are none
EDGE_CASES:
- an edge case and how the code handles it, max 14 words
- 2 to 4 lines
EXPLANATION: the steps in 3-5 short lines"#,
        language_tag = language.to_lowercase(),
        tests_block = tests_block,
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
        examples: String::new(),
    }
}

/// Every header the solution format uses. A line that starts with one of these
/// (outside a code fence) ends the section before it.
const SOLUTION_HEADERS: [&str; 9] = [
    "APPROACH",
    "TIME_COMPLEXITY",
    "SPACE_COMPLEXITY",
    "CHANGES",
    "CODE",
    "TESTS",
    "CHECKS",
    "EDGE_CASES",
    "EXPLANATION",
];

/// Parse the solution model's structured response.
///
/// Safe to call on a response that is still streaming: an unclosed code fence
/// yields the code written so far, and a section whose header has not arrived
/// yet is simply empty. The panel re-parses as tokens land, so the user sees
/// the approach, then the code growing, then the checks.
#[uniffi::export]
pub fn parse_code_solution_response(response: String, language: String) -> CodeSolution {
    let field = |key: &str| strip_none_marker(solution_section(&response, key).join(" ").trim().to_string());

    let language = if language.is_empty() || language == "none" {
        "Python".to_string()
    } else {
        language
    };

    CodeSolution {
        code: strip_none_marker(extract_code_block(&response)),
        language,
        explanation: strip_none_marker(solution_section(&response, "EXPLANATION").join("\n").trim().to_string()),
        time_complexity: field("TIME_COMPLEXITY"),
        space_complexity: field("SPACE_COMPLEXITY"),
        approach: field("APPROACH"),
        edge_cases: bullet_lines(&solution_section(&response, "EDGE_CASES")),
        checks: bullet_lines(&solution_section(&response, "CHECKS")),
        changes: field("CHANGES"),
        tests: bullet_lines(&solution_section(&response, "TESTS")),
        verified_by: String::new(),
    }
}

/// The header a line opens, if it opens one. Accepts a leading fence
/// (```CODE:) and markdown emphasis (**APPROACH:**) because models emit both.
fn solution_header(line: &str) -> Option<(&'static str, String)> {
    let trimmed = line.trim().trim_start_matches("```").trim_start_matches(['*', '#', ' ']);
    let upper = trimmed.to_uppercase();
    SOLUTION_HEADERS.iter().find_map(|header| {
        let prefix = format!("{header}:");
        let alt = format!("{header}**:");
        if upper.starts_with(&prefix) {
            Some((*header, trimmed[prefix.len()..].trim().trim_start_matches("**").trim().to_string()))
        } else if upper.starts_with(&alt) {
            Some((*header, trimmed[alt.len()..].trim().to_string()))
        } else {
            None
        }
    })
}

/// Lines belonging to `key`: the rest of its header line, then every line up
/// to the next header. Lines inside a code fence never count as headers.
fn solution_section(text: &str, key: &str) -> Vec<String> {
    let mut lines = Vec::new();
    let mut collecting = false;
    let mut in_fence = false;
    for line in text.lines() {
        let is_fence = line.trim_start().starts_with("```");
        if !in_fence {
            if let Some((header, rest)) = solution_header(line) {
                if collecting {
                    break;
                }
                if header == key {
                    collecting = true;
                    if !rest.is_empty() {
                        lines.push(rest);
                    }
                    // `CODE:` opening its own fence on the same line.
                    if is_fence {
                        in_fence = true;
                    }
                    continue;
                }
            }
        }
        if is_fence {
            in_fence = !in_fence;
        }
        if collecting {
            lines.push(line.to_string());
        }
    }
    lines
}

/// Bullet lines with their markers removed; `none` and blank lines dropped.
fn bullet_lines(lines: &[String]) -> Vec<String> {
    lines
        .iter()
        .map(|line| line.trim().trim_start_matches(['-', '*', '•', '·', '–']).trim().to_string())
        .filter(|line| !line.is_empty() && !line.eq_ignore_ascii_case("none") && line.chars().any(char::is_alphanumeric))
        .collect()
}

/// 1-based line numbers in `fixed` that do not appear in `original`.
///
/// Lines are compared trimmed, so re-indenting is not reported as a change. A
/// line counts as unchanged if it occurs anywhere in the original, which keeps
/// a moved-but-identical line quiet; the point is to show where to type.
#[uniffi::export]
pub fn code_solution_changed_lines(original: String, fixed: String) -> Vec<u32> {
    if original.trim().is_empty() {
        return Vec::new();
    }
    let known: std::collections::HashSet<&str> = original.lines().map(str::trim).collect();
    fixed
        .lines()
        .enumerate()
        .filter(|(_, line)| {
            let trimmed = line.trim();
            !trimmed.is_empty() && !known.contains(trimmed)
        })
        .map(|(index, _)| index as u32 + 1)
        .collect()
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

/// First fenced code block; falls back to the CODE: section.
///
/// The fallback covers two real shapes: a model that wrote no fences at all
/// (the section runs to the next header), and a response still streaming, whose
/// fence has opened but not closed yet (the code written so far, without the
/// opening fence line that carries the language tag).
fn extract_code_block(text: &str) -> String {
    if let Some(captures) = CODE_BLOCK_RE.captures(text) {
        return captures[1].trim().to_string();
    }
    let mut section = solution_section(text, "CODE");
    if section
        .iter()
        .find(|line| !line.trim().is_empty())
        .is_some_and(|line| line.trim_start().starts_with("```"))
    {
        let first = section.iter().position(|line| !line.trim().is_empty()).unwrap_or(0);
        section.drain(..=first);
        if let Some(close) = section.iter().position(|line| line.trim_start().starts_with("```")) {
            section.truncate(close);
        }
    }
    section.join("\n").replace("```", "").trim().to_string()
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
            examples: String::new(),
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
    const FULL_SOLUTION: &str = r#"APPROACH: Sort by start, then sweep and merge overlaps.
TIME_COMPLEXITY: O(n log n)
SPACE_COMPLEXITY: O(n)
CHANGES: none
CODE:
```python
def merge(self, intervals):
    intervals.sort()
    out = [intervals[0]]
    for s, e in intervals[1:]:
        if s <= out[-1][1]:
            out[-1][1] = max(out[-1][1], e)
        else:
            out.append([s, e])
    return out
```
CHECKS:
- Example 1: [[1,3],[2,6],[8,10]] → [[1,6],[8,10]] (expected [[1,6],[8,10]]) ✓
- Example 2: [[1,4],[4,5]] → [[1,5]] (expected [[1,5]]) ✓
EDGE_CASES:
- Single interval: returned unchanged
- Touching ends like [1,4],[4,5]: merged because of <=
EXPLANATION: Sorting puts overlaps next to each other.
One pass extends or appends."#;

    #[test]
    fn parses_the_full_solution_format() {
        let solution = parse_code_solution_response(FULL_SOLUTION.to_string(), "Python".to_string());
        assert_eq!(solution.approach, "Sort by start, then sweep and merge overlaps.");
        assert!(solution.code.starts_with("def merge") && solution.code.ends_with("return out"));
        assert_eq!(solution.checks.len(), 2);
        assert_eq!(solution.passing_check_count(), 2);
        assert_eq!(solution.edge_cases.len(), 2);
        assert!(solution.edge_cases[1].starts_with("Touching ends"));
        assert_eq!(solution.changes, "");
        assert!(solution.explanation.contains("One pass extends"));
        // The checks are not swallowed into the explanation or the code.
        assert!(!solution.explanation.contains("Example 1"));
        assert!(!solution.code.contains("Example 1"));
    }

    #[test]
    fn a_response_still_streaming_shows_the_code_written_so_far() {
        let cut = FULL_SOLUTION.find("    for s, e").unwrap();
        let partial = parse_code_solution_response(FULL_SOLUTION[..cut].to_string(), "Python".to_string());
        assert_eq!(partial.approach, "Sort by start, then sweep and merge overlaps.");
        assert!(partial.code.starts_with("def merge"), "code was {:?}", partial.code);
        // The opening ```python line is not shown as code.
        assert!(!partial.code.contains("python") && !partial.code.contains("```"));
        assert!(partial.checks.is_empty() && partial.explanation.is_empty());
    }

    #[test]
    fn only_the_approach_has_arrived() {
        let partial = parse_code_solution_response("APPROACH: Use two point".to_string(), "Go".to_string());
        assert_eq!(partial.approach, "Use two point");
        assert!(partial.code.is_empty());
    }

    #[test]
    fn a_failed_check_is_not_counted_as_passing() {
        let response = "CODE:\n```\nx\n```\nCHECKS:\n- Example 1: 3 (expected 3) ✓\n- Example 2: 4 (expected 5) ✗\n- Example 3: looks right";
        let solution = parse_code_solution_response(response.to_string(), "Python".to_string());
        assert_eq!(solution.checks.len(), 3);
        assert_eq!(solution.passing_check_count(), 1);
    }

    #[test]
    fn markdown_emphasis_on_headers_is_tolerated() {
        let response = "**APPROACH:** Hash map lookup.\n**TIME_COMPLEXITY:** O(n)\nCODE:\n```js\nconst a = 1;\n```";
        let solution = parse_code_solution_response(response.to_string(), "JavaScript".to_string());
        assert_eq!(solution.approach, "Hash map lookup.");
        assert_eq!(solution.time_complexity, "O(n)");
        assert_eq!(solution.code, "const a = 1;");
    }

    #[test]
    fn language_preference_rules() {
        let resolve = |screen: &str, preferred: &str, kind| {
            resolve_solution_language(screen.to_string(), preferred.to_string(), kind)
        };
        // Auto follows the screen, then Python.
        assert_eq!(resolve("Java", "auto", CodeProblemType::Algorithm), "Java");
        assert_eq!(resolve("none", "", CodeProblemType::Algorithm), "Python");
        // An explicit preference wins over the screen for a fresh problem.
        assert_eq!(resolve("Java", "C++", CodeProblemType::Algorithm), "C++");
        assert_eq!(resolve("", "Go", CodeProblemType::Algorithm), "Go");
        // A bug fix stays in the code's own language.
        assert_eq!(resolve("Java", "Python", CodeProblemType::Debugging), "Java");
        assert_eq!(resolve("", "Python", CodeProblemType::Debugging), "Python");
    }

    fn analysis(problem_type: CodeProblemType, language: &str) -> CodeAnalysisResult {
        CodeAnalysisResult {
            contains_code: true,
            screen_context: String::new(),
            problem_statement: "Merge overlapping intervals".to_string(),
            extracted_code: "class Solution:\n    def merge(self, intervals):".to_string(),
            language: language.to_string(),
            problem_type,
            constraints: "none".to_string(),
            examples: "[[1,3],[2,6]] -> [[1,6]]".to_string(),
        }
    }

    #[test]
    fn the_prompt_keeps_the_signature_and_checks_the_examples() {
        let prompt = build_code_solution_prompt_with(analysis(CodeProblemType::Algorithm, "Python"), "auto".to_string());
        assert!(prompt.contains("Keep the exact function signature"));
        assert!(prompt.contains("[[1,3],[2,6]] -> [[1,6]]"));
        assert!(prompt.contains("CHECKS:"));
        assert!(prompt.contains("```python"));
        // Constraints of "none" are not shown as a constraint.
        assert!(!prompt.contains("**Constraints:**"));
        // APPROACH is first so it streams first; CHECKS follow the code.
        assert!(prompt.find("APPROACH:").unwrap() < prompt.find("CODE:").unwrap());
        assert!(prompt.find("CODE:").unwrap() < prompt.find("CHECKS:").unwrap());
    }

    #[test]
    fn a_different_preferred_language_asks_for_a_faithful_translation() {
        let prompt = build_code_solution_prompt_with(analysis(CodeProblemType::Algorithm, "Python"), "Java".to_string());
        assert!(prompt.contains("**Language:** Java"));
        assert!(prompt.contains("The screen shows Python; write the solution in Java"));
    }

    #[test]
    fn a_debugging_prompt_asks_for_a_minimal_fix_and_what_changed() {
        let prompt = build_code_solution_prompt_with(analysis(CodeProblemType::Debugging, "Python"), "Java".to_string());
        assert!(prompt.contains("change as little as possible"));
        assert!(prompt.contains("CHANGES: what you changed"));
        assert!(prompt.contains("**Language:** Python"));
    }

    #[test]
    fn changed_lines_point_at_what_to_type() {
        let original = "def f(xs):\n    total = 0\n    for x in xs:\n        total += x\n    return x";
        let fixed = "def f(xs):\n    total = 0\n    for x in xs:\n        total += x\n    return total";
        assert_eq!(code_solution_changed_lines(original.to_string(), fixed.to_string()), vec![5]);
        // Re-indenting is not a change; no original means nothing to compare.
        assert!(code_solution_changed_lines("a = 1".to_string(), "    a = 1".to_string()).is_empty());
        assert!(code_solution_changed_lines(String::new(), fixed.to_string()).is_empty());
    }
}

