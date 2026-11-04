//! Screen insight — kind-aware understanding of a shared window.
//!
//! [`code_analysis`](crate::code_analysis) answers one question: "is there a
//! coding problem here, and what is it?" That is the right question in an
//! interview and the wrong one in every other meeting, where the shared window
//! is a slide, a spreadsheet, a dashboard, or a contract. Those screens used to
//! come back as a single descriptive sentence and nothing else.
//!
//! This module replaces the binary `contains_code` question with a *kind*, and
//! asks the vision model for the same thing a well-prepared participant would
//! take from the screen: what it claims, the specific numbers on it, the
//! question worth asking, and what does not add up.
//!
//! # Why one call
//!
//! The obvious shape — describe the screen, then send the description to a text
//! model for insight — costs two requests and is strictly lossier: the second
//! model reasons over prose about a chart instead of the chart. The vision model
//! has already read the pixels, so it produces the insight in the same response.
//! Only the code path escalates to a second call, because a solution needs long
//! output and the extracted code is a lossless text carrier of the problem.
//!
//! See [`ScreenAnalysis::warrants_solution_call`] for the other half of the cost
//! story: not every screen with code on it poses a problem to solve.

use crate::code_analysis::{CodeAnalysisResult, CodeProblemType};

// ─────────────────────────────────────────────
// MARK: - Types
// ─────────────────────────────────────────────

/// What kind of surface is being shared.
///
/// Deliberately coarse. The kind selects how the app presents the result and
/// whether a second call is worth making; finer taxonomy would cost prompt
/// tokens to define and buy nothing downstream.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ScreenKind {
    /// Source code, a coding problem, an editor, a terminal with code.
    Code,
    /// A presentation slide or deck.
    Slide,
    /// A spreadsheet or table — rows and columns of numbers.
    Data,
    /// A chart or graph: a metric over time or across categories.
    Chart,
    /// Architecture, flowchart, sequence, ER diagram, or a whiteboard sketch.
    Diagram,
    /// Results: a report, scorecard, experiment or test results, a review.
    Report,
    /// Prose: a document, spec, contract, ticket, email, PDF.
    Document,
    /// A mockup, prototype, or design tool canvas.
    Design,
    /// Live metrics, monitoring, analytics.
    Dashboard,
    /// Something broken: a stack trace, failing test, error dialog, log.
    Diagnostic,
    /// Recognisable content that fits none of the above.
    Other,
}

impl ScreenKind {
    pub fn display_name(&self) -> &'static str {
        match self {
            ScreenKind::Code => "Code",
            ScreenKind::Slide => "Slide",
            ScreenKind::Data => "Data",
            ScreenKind::Chart => "Chart",
            ScreenKind::Diagram => "Diagram",
            ScreenKind::Report => "Report",
            ScreenKind::Document => "Document",
            ScreenKind::Design => "Design",
            ScreenKind::Dashboard => "Dashboard",
            ScreenKind::Diagnostic => "Diagnostic",
            ScreenKind::Other => "Screen",
        }
    }

    /// SF Symbol name for the kind badge.
    pub fn icon_name(&self) -> &'static str {
        match self {
            ScreenKind::Code => "chevron.left.forwardslash.chevron.right",
            ScreenKind::Slide => "rectangle.on.rectangle",
            ScreenKind::Data => "tablecells",
            ScreenKind::Chart => "chart.bar.xaxis",
            ScreenKind::Diagram => "point.3.connected.trianglepath.dotted",
            ScreenKind::Report => "doc.richtext",
            ScreenKind::Document => "doc.text",
            ScreenKind::Design => "paintbrush",
            ScreenKind::Dashboard => "chart.line.uptrend.xyaxis",
            ScreenKind::Diagnostic => "exclamationmark.triangle",
            ScreenKind::Other => "rectangle.dashed",
        }
    }

    fn from_raw(raw: &str) -> Self {
        match raw.trim().to_lowercase().as_str() {
            "code" => ScreenKind::Code,
            "slide" | "slides" | "deck" | "presentation" => ScreenKind::Slide,
            "data" | "spreadsheet" | "table" => ScreenKind::Data,
            "chart" | "graph" | "plot" => ScreenKind::Chart,
            "diagram" | "architecture" | "flowchart" | "whiteboard" | "flow" => ScreenKind::Diagram,
            "report" | "results" | "result" | "scorecard" => ScreenKind::Report,
            "document" | "doc" | "text" => ScreenKind::Document,
            "design" | "mockup" | "ui" => ScreenKind::Design,
            "dashboard" | "metrics" | "analytics" => ScreenKind::Dashboard,
            "diagnostic" | "error" | "log" | "trace" => ScreenKind::Diagnostic,
            _ => ScreenKind::Other,
        }
    }
}

/// Everything one vision call returns about a shared window.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ScreenAnalysis {
    pub kind: ScreenKind,
    /// One line: what the screen is *saying*, not what it is.
    pub headline: String,
    /// The specific facts on screen — numbers, names, dates, verbatim.
    pub key_points: Vec<String>,
    /// A question worth asking about this screen. Empty when there isn't one.
    pub ask: String,
    /// The risk, gap, or inconsistency. Empty when nothing stands out.
    pub watch_out: String,
    /// One sentence the user could say out loud about this screen right now.
    #[uniffi(default = "")]
    pub say: String,
    /// Compact prose form, for the conversation context the answer model reads.
    pub screen_context: String,
    /// Code-path detail. Populated only when `kind == Code`.
    pub code: CodeAnalysisResult,
}

impl ScreenAnalysis {
    /// Whether the second (text) call to generate a solution is worth making.
    ///
    /// `contains_code` alone is the wrong gate and was costing real money: a
    /// teammate sharing a source file during a design review has code on screen
    /// and no question attached to it. That used to spend a full solution
    /// request to have the model answer "none" in every field.
    pub fn warrants_solution_call(&self) -> bool {
        let posed = self.code.contains_code && !self.code.problem_statement.trim().is_empty();
        match self.kind {
            ScreenKind::Code => posed,
            // An error is only fixable with the code that produced it on
            // screen; a bare stack trace gets a reading, not a paid guess.
            ScreenKind::Diagnostic => posed && !self.code.extracted_code.trim().is_empty(),
            _ => false,
        }
    }

    /// Whether the model actually read anything off the screen.
    ///
    /// A blank or unreadable window produces a headline and nothing else; the
    /// UI shows that as a failure to read rather than as an insight.
    pub fn has_insight(&self) -> bool {
        !self.headline.trim().is_empty() || !self.key_points.is_empty()
    }
}

/// Free function mirrors of the inherent methods, for the FFI surface.
#[uniffi::export]
pub fn screen_analysis_warrants_solution_call(analysis: ScreenAnalysis) -> bool {
    analysis.warrants_solution_call()
}

#[uniffi::export]
pub fn screen_analysis_has_insight(analysis: ScreenAnalysis) -> bool {
    analysis.has_insight()
}

#[uniffi::export]
pub fn screen_kind_display_name(kind: ScreenKind) -> String {
    kind.display_name().to_string()
}

#[uniffi::export]
pub fn screen_kind_icon_name(kind: ScreenKind) -> String {
    kind.icon_name().to_string()
}

// ─────────────────────────────────────────────
// MARK: - Prompt
// ─────────────────────────────────────────────

/// Hard ceiling on bullets kept from a response.
///
/// The cap is enforced here as well as stated in the prompt: a model that
/// ignores the instruction should not be able to flood the panel, and every
/// extra bullet is output tokens the user pays for.
pub const MAX_KEY_POINTS: usize = 6;

/// The single vision prompt for any shared window.
///
/// Written to be terse on purpose. Every field is capped in words because
/// output tokens are the part of a vision call the prompt can actually control
/// — the image cost is fixed once the pixels are chosen.
///
/// `ASK` and `WATCH` are asymmetric on purpose. An unqualified `or "none"` is an
/// easy out, and the two fields should not be equally easy to skip: a screen
/// carrying a claim or a number almost always has a question worth asking,
/// whereas a forced `WATCH` invites the model to invent a concern to fill the
/// field. So `ASK` is pushed for and `WATCH` keeps the escape hatch.
#[uniffi::export]
pub fn build_screen_insight_prompt() -> String {
    build_screen_insight_prompt_for(1)
}

/// The vision prompt for `image_count` screenshots sent as one image.
///
/// Several captures arrive stacked top to bottom on one numbered sheet (the
/// answer route takes one image per request). They are almost always parts of
/// one thing — a long problem scrolled in pieces, the slides of one section —
/// so the model is told to read them as one screen rather than to summarise
/// each separately.
#[uniffi::export]
pub fn build_screen_insight_prompt_for(image_count: u32) -> String {
    let subject = if image_count > 1 {
        format!(
            "{image_count} screenshots stacked top to bottom and numbered 1 to {image_count}. They are parts of the same screen, document or problem, captured in order; read them as one"
        )
    } else {
        "one window shared in a live meeting".to_string()
    };
    format!(
        r#"You are reading {subject}. Report what a sharp, well-prepared participant would take away from it.

Rules:
- Quote numbers, names, dates, and labels exactly as they appear. Never estimate or round.
- Describe only what is visible. If you cannot read something, leave the field "none".
- No preamble, no markdown, no commentary about yourself.

How to read each kind:
- chart: the metric and period, the trend, and the highest and lowest values with their labels.
- data: the totals, the outliers, and the rows that matter.
- diagram: the components and how data or control flows between them, one "A → B: what moves" per point.
- report: the outcome first, then the numbers against their target or baseline.
- dashboard: what is healthy and what is not, with the figures.
- slide or document: the claim and the evidence offered for it.
- diagnostic: what failed, where (file and line), and the most likely cause.
- code: the problem being posed, if any.

Reply in EXACTLY this format:

KIND: one of code, chart, data, diagram, report, dashboard, slide, document, design, diagnostic, other
HEADLINE: what this screen is claiming or showing, max 12 words
POINTS:
- a specific fact from the screen, max 15 words
- (2 to 4 lines, most important first; up to 6 for a chart, data, diagram or report)
SAY: one sentence the user could say out loud right now about this screen, max 30 words, built on its specifics
ASK: the sharpest question to ask about this screen, max 20 words. There is essentially always one worth asking — only write "none" if the screen carries no claim, number, or decision at all.
WATCH: the risk, gap, or thing that does not add up, max 20 words. Write "none" rather than inventing a concern that is not supported by what is on screen.

Then, ONLY if KIND is code or diagnostic, add these lines:

TYPE: one of algorithm, data_structure, system_design, sql, debugging, general
PROBLEM: the problem being posed, or the failure to fix; "none" if the code is just being shown
LANGUAGE: the programming language, or "none"
CONSTRAINTS: stated limits on time, space, or input size, or "none"
EXAMPLES: every input and expected output shown, verbatim, separated by " | ", or "none"
CODE:
the code exactly as written, including any starter function signature, or "none""#
    )
}

/// Whether a reading came back empty enough to be worth asking for again.
///
/// A model sometimes refuses, apologises or answers in prose instead of the
/// requested fields, and the parser then finds no headline and no points. That
/// is a failed read rather than a screen with nothing on it, because a blank
/// window still yields a KIND and a HEADLINE. One more attempt is cheaper than
/// the user re-capturing and re-explaining under time pressure.
#[uniffi::export]
pub fn screen_read_needs_retry(analysis: ScreenAnalysis) -> bool {
    !analysis.has_insight()
}

/// The vision prompt for a second attempt after [`screen_read_needs_retry`].
///
/// Same contract and fields, with a preface that says what the first attempt
/// missed: this is the user's own screen, transcribe before interpreting, and
/// do not answer in prose. It does not loosen the rules about quoting exactly.
#[uniffi::export]
pub fn build_screen_insight_retry_prompt(image_count: u32) -> String {
    format!(
        "A first attempt to read this image returned nothing usable. The image is a screenshot of the user's own screen, shared by them in their own meeting; reading it is the whole task, so do not refuse, apologise, or reply in sentences. Read the text on it first, line by line, then fill the fields. If part of it is cut off or too small to read, write \"none\" for that field only, but always give KIND and HEADLINE for whatever is visible.\n\n{}",
        build_screen_insight_prompt_for(image_count)
    )
}

// ─────────────────────────────────────────────
// MARK: - Parser
// ─────────────────────────────────────────────

/// Parse the unified screen-insight response.
///
/// Tolerant by design: a missing optional section yields an empty field rather
/// than a failure, because a partial read of a screen is still useful mid-meeting
/// and there is no second chance to re-ask without spending another call.
#[uniffi::export]
pub fn parse_screen_insight_response(response: String) -> ScreenAnalysis {
    let kind = ScreenKind::from_raw(&field(&response, "KIND"));
    let headline = clean(field(&response, "HEADLINE"));
    let key_points = parse_points(&response);
    let ask = clean(field(&response, "ASK"));
    let watch_out = clean(field(&response, "WATCH"));
    let say = clean(field(&response, "SAY"));

    let problem_statement = clean(field(&response, "PROBLEM"));
    let language = clean(field(&response, "LANGUAGE"));
    let constraints = clean(field(&response, "CONSTRAINTS"));
    let examples = clean(field(&response, "EXAMPLES"));
    let extracted_code = clean(trailing_section(&response, "CODE"));

    // `contains_code` stays the code path's own gate rather than a synonym for
    // `kind == Code`: a screenshot can be classified as code and still carry no
    // readable source, and the solution prompt needs the stricter signal.
    let contains_code = matches!(kind, ScreenKind::Code | ScreenKind::Diagnostic)
        && (!extracted_code.is_empty() || !problem_statement.is_empty());

    let code = CodeAnalysisResult {
        contains_code,
        screen_context: headline.clone(),
        problem_statement,
        extracted_code,
        language,
        problem_type: problem_type_from(&field(&response, "TYPE")),
        constraints,
        examples,
    };

    let screen_context = compose_context(&kind, &headline, &key_points, &watch_out);

    ScreenAnalysis {
        kind,
        headline,
        key_points,
        ask,
        watch_out,
        say,
        screen_context,
        code,
    }
}

/// Reuses the code taxonomy's own mapping so the two modules cannot drift.
fn problem_type_from(raw: &str) -> CodeProblemType {
    // `parse_code_analysis_response` owns the raw→enum mapping, including the
    // legacy aliases. Round-tripping through it keeps that knowledge in one place.
    crate::code_analysis::parse_code_analysis_response(format!("PROBLEM_TYPE: {raw}")).problem_type
}

/// The prose the answer model reads as context for the conversation.
///
/// Built from the structured fields rather than asked for separately: a
/// dedicated context field would be the same information a second time, paid
/// for twice.
fn compose_context(
    kind: &ScreenKind,
    headline: &str,
    key_points: &[String],
    watch_out: &str,
) -> String {
    if headline.is_empty() && key_points.is_empty() {
        return String::new();
    }

    let mut context = format!("[{}] ", kind.display_name());
    if headline.is_empty() {
        context.push_str("Shared screen.");
    } else {
        context.push_str(headline);
        if !headline.ends_with(['.', '!', '?']) {
            context.push('.');
        }
    }

    if !key_points.is_empty() {
        context.push(' ');
        context.push_str(&key_points.join("; "));
        context.push('.');
    }

    if !watch_out.is_empty() {
        context.push_str(" Watch: ");
        context.push_str(watch_out);
        if !watch_out.ends_with(['.', '!', '?']) {
            context.push('.');
        }
    }

    context
}

// ─────────────────────────────────────────────
// MARK: - Field extraction
// ─────────────────────────────────────────────

/// Value after `KEY:` on the first line that starts with it.
fn field(text: &str, key: &str) -> String {
    let prefix = format!("{key}:");
    text.lines()
        .map(str::trim)
        .find(|line| line.to_uppercase().starts_with(&prefix))
        .map(|line| line[prefix.len()..].trim().to_string())
        .unwrap_or_default()
}

/// Bullet lines under `POINTS:`, up to [`MAX_KEY_POINTS`].
///
/// Ends at the next `KEY:` header rather than at a fixed line count, so a model
/// that emits three bullets and a model that emits one are both read correctly.
fn parse_points(text: &str) -> Vec<String> {
    let mut points = Vec::new();
    let mut collecting = false;

    for line in text.lines() {
        let trimmed = line.trim();
        let upper = trimmed.to_uppercase();

        if upper.starts_with("POINTS:") {
            collecting = true;
            // A model that inlines the first point on the header line.
            let inline = clean(trimmed["POINTS:".len()..].trim().to_string());
            if let Some(point) = strip_bullet(&inline) {
                points.push(point);
            }
            continue;
        }

        if !collecting {
            continue;
        }

        // Any other recognised header closes the section.
        if is_section_header(&upper) {
            break;
        }

        if let Some(point) = strip_bullet(trimmed) {
            points.push(point);
            if points.len() == MAX_KEY_POINTS {
                break;
            }
        }
    }

    points
}

/// Headers that terminate the POINTS section.
fn is_section_header(upper_line: &str) -> bool {
    const HEADERS: [&str; 10] = [
        "ASK:",
        "WATCH:",
        "SAY:",
        "EXAMPLES:",
        "KIND:",
        "TYPE:",
        "PROBLEM:",
        "LANGUAGE:",
        "CONSTRAINTS:",
        "CODE:",
    ];
    HEADERS.iter().any(|header| upper_line.starts_with(header))
}

/// A bullet's text, or `None` when the line carries no content.
///
/// Accepts the several bullet characters models reach for; a line with no
/// marker at all is still taken, because dropping a real fact is worse than
/// keeping a stray line. A line with no letters or digits in it is not a fact
/// though — a model that wraps its whole answer in a code fence otherwise
/// contributes ``` as a bullet.
fn strip_bullet(line: &str) -> Option<String> {
    let stripped = line
        .trim_start_matches(['-', '*', '•', '·', '–', '—'])
        .trim();
    if !stripped.chars().any(char::is_alphanumeric) {
        return None;
    }
    let cleaned = clean(stripped.to_string());
    if cleaned.is_empty() {
        None
    } else {
        Some(cleaned)
    }
}

/// Everything after `KEY:` to the end of the response.
///
/// Used for CODE, which the prompt puts last precisely so it can run long
/// without a terminator the model has to remember to emit.
fn trailing_section(text: &str, key: &str) -> String {
    let prefix = format!("{key}:");
    let mut lines: Vec<&str> = Vec::new();
    let mut collecting = false;

    for line in text.lines() {
        if collecting {
            lines.push(line);
            continue;
        }
        let trimmed = line.trim();
        if trimmed.to_uppercase().starts_with(&prefix) {
            let remainder = trimmed[prefix.len()..].trim();
            if !remainder.is_empty() {
                lines.push(remainder);
            }
            collecting = true;
        }
    }

    lines
        .join("\n")
        .trim()
        .trim_start_matches("```")
        .trim_end_matches("```")
        .trim()
        .to_string()
}

/// Strip the placeholder markers a model emits for an absent field.
fn clean(value: String) -> String {
    let trimmed = value.trim();
    match trimmed.to_lowercase().as_str() {
        "none" | "n/a" | "na" | "-" | "unknown" => String::new(),
        _ => trimmed.to_string(),
    }
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;

    const SLIDE: &str = r#"KIND: slide
HEADLINE: Q3 revenue grew 40% on enterprise expansion
POINTS:
- Q3 revenue $4.2M, up from $3.0M in Q2
- Enterprise seats grew 62%, self-serve flat
- Churn 2.1%, down from 3.4%
ASK: What drove enterprise growth — new logos or expansion in existing accounts?
WATCH: Self-serve being flat is not mentioned anywhere on the slide"#;

    const CODE_PROBLEM: &str = r#"KIND: code
HEADLINE: LeetCode two-sum problem open in the editor
POINTS:
- Target sum given as an integer parameter
- Array length up to 10^4
ASK: none
WATCH: none
TYPE: algorithm
PROBLEM: Find two numbers in an array that sum to a target.
LANGUAGE: Python
CONSTRAINTS: 2 <= nums.length <= 10^4
CODE:
def two_sum(nums, target):
    pass"#;

    #[test]
    fn reads_a_slide_without_looking_for_code() {
        let analysis = parse_screen_insight_response(SLIDE.to_string());
        assert_eq!(analysis.kind, ScreenKind::Slide);
        assert_eq!(
            analysis.headline,
            "Q3 revenue grew 40% on enterprise expansion"
        );
        assert_eq!(analysis.key_points.len(), 3);
        assert!(analysis.key_points[0].contains("$4.2M"));
        assert!(analysis.ask.starts_with("What drove enterprise growth"));
        assert!(analysis.watch_out.contains("Self-serve"));
    }

    #[test]
    fn a_slide_never_triggers_the_solution_call() {
        let analysis = parse_screen_insight_response(SLIDE.to_string());
        assert!(!analysis.code.contains_code);
        // The expensive second request is reserved for the code path.
        assert!(!analysis.warrants_solution_call());
        assert!(analysis.has_insight());
    }

    #[test]
    fn reads_the_code_path_end_to_end() {
        let analysis = parse_screen_insight_response(CODE_PROBLEM.to_string());
        assert_eq!(analysis.kind, ScreenKind::Code);
        assert_eq!(analysis.code.problem_type, CodeProblemType::Algorithm);
        assert_eq!(analysis.code.language, "Python");
        assert_eq!(analysis.code.constraints, "2 <= nums.length <= 10^4");
        assert!(analysis.code.extracted_code.contains("def two_sum"));
        assert!(analysis.code.extracted_code.contains("pass"));
        assert!(analysis.warrants_solution_call());
    }

    #[test]
    fn code_on_screen_without_a_question_does_not_spend_a_solution_call() {
        // A teammate scrolling a source file during a design review. There is
        // code, there is no problem posed, and solving it would bill a full
        // request to produce "none" in every field.
        let response = "KIND: code\nHEADLINE: Auth middleware being walked through\nPOINTS:\n- Token refresh happens on every request\nASK: none\nWATCH: none\nTYPE: general\nPROBLEM: none\nLANGUAGE: Go\nCONSTRAINTS: none\nCODE:\nfunc Refresh(t Token) error { return nil }";
        let analysis = parse_screen_insight_response(response.to_string());
        assert!(analysis.code.contains_code);
        assert!(!analysis.warrants_solution_call());
    }

    #[test]
    fn none_markers_become_empty_across_every_field() {
        let response = "KIND: other\nHEADLINE: none\nPOINTS:\nASK: none\nWATCH: n/a\nPROBLEM: none\nLANGUAGE: none\nCONSTRAINTS: none\nCODE:\nnone";
        let analysis = parse_screen_insight_response(response.to_string());
        assert_eq!(
            (
                analysis.headline.as_str(),
                analysis.ask.as_str(),
                analysis.watch_out.as_str(),
                analysis.code.extracted_code.as_str(),
                analysis.code.problem_statement.as_str(),
            ),
            ("", "", "", "", "")
        );
        assert!(analysis.key_points.is_empty());
        // Nothing was read, and the UI needs to be able to tell.
        assert!(!analysis.has_insight());
        assert!(analysis.screen_context.is_empty());
    }

    #[test]
    fn context_carries_the_facts_not_just_the_headline() {
        let analysis = parse_screen_insight_response(SLIDE.to_string());
        let context = &analysis.screen_context;
        // The answer model gets the numbers, so an answer about Q3 can quote
        // them instead of describing that a chart exists.
        assert!(context.contains("$4.2M"));
        assert!(context.contains("2.1%"));
        assert!(context.starts_with("[Slide]"));
        assert!(context.contains("Watch:"));
    }

    #[test]
    fn bullet_count_is_capped_even_when_the_model_ignores_the_prompt() {
        let mut response = String::from("KIND: data\nHEADLINE: Sales table\nPOINTS:\n");
        for i in 0..12 {
            response.push_str(&format!("- row {i} value\n"));
        }
        response.push_str("ASK: none\nWATCH: none");
        let analysis = parse_screen_insight_response(response);
        assert_eq!(analysis.key_points.len(), MAX_KEY_POINTS);
    }

    #[test]
    fn points_end_at_the_next_header_not_at_a_line_count() {
        let response = "KIND: dashboard\nHEADLINE: Latency dashboard\nPOINTS:\n- p99 at 840ms\nASK: Why did p99 jump at 14:00?\nWATCH: none";
        let analysis = parse_screen_insight_response(response.to_string());
        assert_eq!(analysis.key_points, vec!["p99 at 840ms".to_string()]);
        // The ASK line must not have been swallowed as a fifth bullet.
        assert_eq!(analysis.ask, "Why did p99 jump at 14:00?");
    }

    #[test]
    fn a_stray_code_fence_is_not_read_as_a_fact() {
        // Models sometimes wrap the whole reply in a fence. The closing ```
        // used to land in the panel as a bullet.
        let response = "```\nKIND: data\nHEADLINE: Sales\nPOINTS:\n- 42 units sold\n```";
        let analysis = parse_screen_insight_response(response.to_string());
        assert_eq!(analysis.key_points, vec!["42 units sold".to_string()]);
    }

    #[test]
    fn accepts_the_bullet_characters_models_actually_use() {
        for marker in ["-", "*", "•", "–"] {
            let response =
                format!("KIND: slide\nHEADLINE: Roadmap\nPOINTS:\n{marker} Ship in March\nASK: none\nWATCH: none");
            let analysis = parse_screen_insight_response(response);
            assert_eq!(
                analysis.key_points,
                vec!["Ship in March".to_string()],
                "bullet marker {marker} was not read"
            );
        }
    }

    #[test]
    fn code_fences_are_stripped_from_the_trailing_code_section() {
        let response = "KIND: code\nHEADLINE: Snippet\nPOINTS:\n- one line\nASK: none\nWATCH: none\nTYPE: general\nPROBLEM: Fix the off-by-one\nLANGUAGE: Rust\nCONSTRAINTS: none\nCODE:\n```rust\nlet x = v[i + 1];\n```";
        let analysis = parse_screen_insight_response(response.to_string());
        assert_eq!(analysis.code.extracted_code, "rust\nlet x = v[i + 1];");
        assert!(analysis.warrants_solution_call());
    }

    #[test]
    fn unrecognised_kinds_fall_back_to_other_rather_than_to_code() {
        // Misreading an unknown screen as code is the expensive failure: it is
        // the only kind that can trigger a second billable call.
        for raw in ["hologram", "", "COD", "screenshot"] {
            let response = format!("KIND: {raw}\nHEADLINE: Something\nPOINTS:\n- a fact");
            let analysis = parse_screen_insight_response(response);
            assert_eq!(analysis.kind, ScreenKind::Other, "raw kind {raw:?}");
            assert!(!analysis.warrants_solution_call());
        }
    }

    #[test]
    fn kind_aliases_map_to_their_canonical_kind() {
        let cases = [
            ("deck", ScreenKind::Slide),
            ("spreadsheet", ScreenKind::Data),
            ("chart", ScreenKind::Chart),
            ("graph", ScreenKind::Chart),
            ("architecture", ScreenKind::Diagram),
            ("results", ScreenKind::Report),
            ("metrics", ScreenKind::Dashboard),
            ("stack trace", ScreenKind::Other),
            ("error", ScreenKind::Diagnostic),
            ("mockup", ScreenKind::Design),
        ];
        for (raw, expected) in cases {
            let response = format!("KIND: {raw}\nHEADLINE: x\nPOINTS:\n- y");
            assert_eq!(parse_screen_insight_response(response).kind, expected, "{raw}");
        }
    }

    #[test]
    fn every_kind_has_a_label_and_an_icon() {
        let kinds = [
            ScreenKind::Code,
            ScreenKind::Slide,
            ScreenKind::Data,
            ScreenKind::Chart,
            ScreenKind::Diagram,
            ScreenKind::Report,
            ScreenKind::Document,
            ScreenKind::Design,
            ScreenKind::Dashboard,
            ScreenKind::Diagnostic,
            ScreenKind::Other,
        ];
        for kind in kinds {
            assert!(!kind.display_name().is_empty());
            assert!(!kind.icon_name().is_empty());
        }
    }

    #[test]
    fn prompt_pushes_for_a_question_but_not_for_a_concern() {
        let prompt = build_screen_insight_prompt();
        assert!(prompt.contains("essentially always one worth asking"));
        assert!(prompt.contains("rather than inventing a concern"));
    }

    #[test]
    fn prompt_names_every_kind_the_parser_understands() {
        let prompt = build_screen_insight_prompt();
        for kind in [
            "code",
            "slide",
            "data",
            "chart",
            "diagram",
            "report",
            "document",
            "design",
            "dashboard",
            "diagnostic",
            "other",
        ] {
            assert!(prompt.contains(kind), "prompt never offers kind {kind}");
        }
    }
    #[test]
    fn reads_a_diagram_as_components_and_flow() {
        let response = "KIND: diagram\nHEADLINE: Checkout service architecture\nPOINTS:\n- API Gateway → Order Service: create order\n- Order Service → Kafka: order.created\n- Kafka → Billing: charge card\n- Billing → Postgres: write invoice\n- Order Service → Redis: idempotency key\nSAY: Every order goes through Kafka, so billing is asynchronous.\nASK: What happens to an order if Billing is down?\nWATCH: No retry or dead-letter path is drawn";
        let analysis = parse_screen_insight_response(response.to_string());
        assert_eq!(analysis.kind, ScreenKind::Diagram);
        // Diagrams get more than four points: a flow cut at four arrows is wrong.
        assert_eq!(analysis.key_points.len(), 5);
        assert_eq!(analysis.say, "Every order goes through Kafka, so billing is asynchronous.");
        assert!(!analysis.warrants_solution_call());
        assert!(analysis.screen_context.starts_with("[Diagram]"));
    }

    #[test]
    fn reads_a_chart_and_a_report_as_their_own_kinds() {
        let chart = parse_screen_insight_response("KIND: chart\nHEADLINE: Signups fell\nPOINTS:\n- 1,240 to 860".to_string());
        assert_eq!(chart.kind, ScreenKind::Chart);
        let report = parse_screen_insight_response("KIND: report\nHEADLINE: Q3 OKRs 2 of 3 hit\nPOINTS:\n- NPS 41 vs 45 target".to_string());
        assert_eq!(report.kind, ScreenKind::Report);
        assert!(!chart.warrants_solution_call() && !report.warrants_solution_call());
    }

    #[test]
    fn an_error_with_its_code_on_screen_gets_a_fix() {
        let response = "KIND: diagnostic\nHEADLINE: IndexError in sum_list\nPOINTS:\n- line 5: list index out of range\nSAY: none\nASK: none\nWATCH: none\nTYPE: debugging\nPROBLEM: IndexError: list index out of range at line 5\nLANGUAGE: Python\nCONSTRAINTS: none\nEXAMPLES: none\nCODE:\nfor i in range(len(xs) + 1):\n    total += xs[i]";
        let analysis = parse_screen_insight_response(response.to_string());
        assert_eq!(analysis.kind, ScreenKind::Diagnostic);
        assert_eq!(analysis.code.problem_type, CodeProblemType::Debugging);
        assert!(analysis.warrants_solution_call());
    }

    #[test]
    fn a_bare_stack_trace_does_not_spend_a_guess() {
        let response = "KIND: diagnostic\nHEADLINE: NullPointerException in checkout\nPOINTS:\n- at Cart.total(Cart.java:42)\nTYPE: debugging\nPROBLEM: NullPointerException at Cart.java:42\nLANGUAGE: Java\nCONSTRAINTS: none\nEXAMPLES: none\nCODE:\nnone";
        let analysis = parse_screen_insight_response(response.to_string());
        assert!(!analysis.warrants_solution_call());
    }

    #[test]
    fn examples_are_read_and_do_not_leak_into_the_code() {
        let response = format!("{CODE_PROBLEM}").replace(
            "CODE:",
            "EXAMPLES: [2,7,11,15], 9 -> [0,1] | [3,3], 6 -> [0,1]\nCODE:",
        );
        let analysis = parse_screen_insight_response(response);
        assert_eq!(analysis.code.examples, "[2,7,11,15], 9 -> [0,1] | [3,3], 6 -> [0,1]");
        assert!(!analysis.code.extracted_code.contains("EXAMPLES"));
    }

    #[test]
    fn a_refusal_or_prose_reply_is_a_failed_read_worth_one_retry() {
        for reply in ["I'm sorry, but I can't help with that.", "", "This looks like a coding problem about arrays."] {
            assert!(screen_read_needs_retry(parse_screen_insight_response(reply.to_string())), "{reply:?}");
        }
        let read = parse_screen_insight_response("KIND: chart\nHEADLINE: Signups fell\nPOINTS:\n- 860 in week 14".to_string());
        assert!(!screen_read_needs_retry(read));
    }

    #[test]
    fn the_retry_prompt_keeps_the_contract_and_says_what_went_wrong() {
        let retry = build_screen_insight_retry_prompt(2);
        assert!(retry.starts_with("A first attempt"));
        assert!(retry.contains("do not refuse"));
        assert!(retry.ends_with(&build_screen_insight_prompt_for(2)));
        for field in ["KIND:", "HEADLINE:", "EXAMPLES:", "CODE:"] {
            assert!(retry.contains(field), "retry prompt missing {field}");
        }
    }

    #[test]
    fn the_stacked_prompt_reads_several_screenshots_as_one() {
        let single = build_screen_insight_prompt();
        let stacked = build_screen_insight_prompt_for(3);
        assert!(single.contains("one window shared"));
        assert!(stacked.contains("3 screenshots stacked"));
        assert!(stacked.contains("read them as one"));
        for field in ["SAY:", "EXAMPLES:", "diagram:", "report:", "chart:"] {
            assert!(stacked.contains(field), "prompt missing {field}");
        }
    }
}

