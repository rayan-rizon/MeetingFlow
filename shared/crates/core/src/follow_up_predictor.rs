//! Follow-up predictor — anticipates the questions a candidate would
//! naturally ask next, from the candidate's perspective.
//!
//! Canonical port of the macOS `FollowUpPredictor.swift` (879 LOC; the C# copy
//! had drifted badly). Pure logic: context-aware generation first, then role
//! and category fallbacks.
//!
//! Priority order:
//! 1. Context-aware questions from the actual conversation content + role
//! 2. Role-specific fallbacks when context is thin
//! 3. Generic candidate questions as a last resort

use crate::adaptive_response_policy::{meeting_group, MeetingGroup};
use crate::follow_up_context::{FollowUpContextSnapshot, FollowUpIntent};
use crate::models::{ConversationTurn, MeetingType, QuestionCategory, SpeakerLabel};
use std::collections::HashSet;

/// Default number of suggestions (AppConfig.prefetchMaxConcurrent).
pub const DEFAULT_MAX_SUGGESTIONS: u32 = 3;

// ─────────────────────────────────────────────
// MARK: - Silence suggestions
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum SilenceSuggestionKind {
    Question,
    Reply,
    Clarification,
}

impl SilenceSuggestionKind {
    /// Matches the Swift `SilenceSuggestion.Kind` raw values (JSON wire format).
    pub fn serialized_value(&self) -> &'static str {
        match self {
            SilenceSuggestionKind::Question => "question",
            SilenceSuggestionKind::Reply => "reply",
            SilenceSuggestionKind::Clarification => "clarification",
        }
    }

    pub fn from_raw(raw: &str) -> Option<Self> {
        match raw {
            "question" => Some(SilenceSuggestionKind::Question),
            "reply" => Some(SilenceSuggestionKind::Reply),
            "clarification" => Some(SilenceSuggestionKind::Clarification),
            _ => None,
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SilenceSuggestion {
    pub text: String,
    pub kind: SilenceSuggestionKind,
}

// ─────────────────────────────────────────────
// MARK: - Public API
// ─────────────────────────────────────────────

/// Predict the top follow-up questions a candidate might ask.
/// `max_results = 0` uses the default (3).
#[uniffi::export]
pub fn predict_follow_ups(
    snapshot: FollowUpContextSnapshot,
    category_hint: Option<QuestionCategory>,
    role: String,
    meeting_type: MeetingType,
    max_results: u32,
) -> Vec<String> {
    let max_results = effective_max(max_results);
    let role = role.to_lowercase();
    let display_role = title_case(&role);
    let category = category_hint.unwrap_or_else(|| snapshot.category_hint());
    let mut candidates: Vec<String> = Vec::new();

    // 1. Context-aware questions (highest priority).
    let contextual = generate_contextual_questions(&snapshot, &role, &display_role);
    candidates.extend(contextual.iter().cloned());

    // 2. Conversation depth heuristic — 6+ turns shifts to deeper questions.
    if snapshot.recent_turns.len() >= 6 && candidates.len() < max_results {
        candidates.extend(depth_questions(&display_role));
    }

    // 3. Role-specific questions.
    if candidates.len() < max_results {
        candidates.extend(role_based_questions(&role));
    }

    // Steps 4–5: generic fallbacks, used only when the contextual signal is weak.
    let is_thin = snapshot.is_thin();
    append_meeting_type_fallbacks(&mut candidates, is_thin, meeting_type);
    let weak_signal = is_thin || contextual.is_empty();
    append_category_fallbacks(&mut candidates, category, weak_signal, max_results);

    dedupe(candidates).into_iter().take(max_results).collect()
}

/// Meeting-type fallbacks only when context is genuinely thin.
fn append_meeting_type_fallbacks(
    candidates: &mut Vec<String>,
    snapshot_is_thin: bool,
    meeting_type: MeetingType,
) {
    if candidates.is_empty() && snapshot_is_thin {
        candidates.extend(
            meeting_type_questions(meeting_group(meeting_type))
                .iter()
                .map(|s| s.to_string()),
        );
    }
}

/// Category fallbacks only when the contextual signal is weak.
fn append_category_fallbacks(
    candidates: &mut Vec<String>,
    category: QuestionCategory,
    weak_signal: bool,
    max_results: usize,
) {
    if candidates.len() < max_results && weak_signal {
        candidates.extend(
            candidate_category_questions(category)
                .iter()
                .map(|s| s.to_string()),
        );
    }
}

/// Predict silence-time suggestions (replies, clarifications, or questions).
/// `max_results = 0` uses the default (3).
#[uniffi::export]
pub fn predict_silence_suggestions(
    snapshot: FollowUpContextSnapshot,
    role: String,
    meeting_type: MeetingType,
    max_results: u32,
) -> Vec<SilenceSuggestion> {
    let max_results = effective_max(max_results);
    if !snapshot.has_candidate_participation() {
        return Vec::new();
    }

    if meeting_group(meeting_type) == MeetingGroup::Interview {
        let has_hiring = has_hiring_context(&snapshot, &role);
        let questions: Vec<SilenceSuggestion> = predict_follow_ups(
            snapshot.clone(),
            Some(snapshot.category_hint()),
            role,
            meeting_type,
            max_results as u32,
        )
        .into_iter()
        .filter(|q| has_hiring || !GENERIC_INTERVIEW_SILENCE_FILLERS.contains(&q.as_str()))
        .map(|q| SilenceSuggestion {
            text: q,
            kind: SilenceSuggestionKind::Question,
        })
        .collect();
        return questions;
    }

    let role = role.to_lowercase();
    let display_role = title_case(&role);
    let mut suggestions: Vec<SilenceSuggestion> = Vec::new();

    if let Some(focus_turn) = &snapshot.focus_turn {
        match focus_turn.speaker {
            SpeakerLabel::Interviewer => {
                suggestions.extend(adaptive_silence_replies(&snapshot));
            }
            SpeakerLabel::Candidate => {
                suggestions.extend(candidate_continuation_suggestions(&snapshot, &display_role));
            }
            SpeakerLabel::Ai | SpeakerLabel::Unknown => {}
        }
    }

    if suggestions.is_empty() && !snapshot.is_thin() {
        suggestions.extend(adaptive_silence_replies(&snapshot));
    }

    let mut seen = HashSet::new();
    suggestions
        .into_iter()
        .filter(|s| seen.insert(s.text.clone()))
        .take(max_results)
        .collect()
}

fn effective_max(max_results: u32) -> usize {
    if max_results == 0 {
        DEFAULT_MAX_SUGGESTIONS as usize
    } else {
        max_results as usize
    }
}

// ─────────────────────────────────────────────
// MARK: - Context-aware generation
// ─────────────────────────────────────────────

fn generate_contextual_questions(
    snapshot: &FollowUpContextSnapshot,
    role: &str,
    display_role: &str,
) -> Vec<String> {
    if snapshot.recent_turns.is_empty() {
        return Vec::new();
    }

    let mut questions: Vec<String> = Vec::new();

    if let Some(focus_turn) = &snapshot.focus_turn {
        match focus_turn.speaker {
            SpeakerLabel::Candidate => {
                questions.extend(candidate_led_questions(snapshot, display_role));
            }
            SpeakerLabel::Interviewer => {
                let last_answer = snapshot
                    .recent_turns
                    .iter()
                    .rev()
                    .find(|t| t.speaker == SpeakerLabel::Candidate)
                    .map(|t| t.text.clone())
                    .unwrap_or_default();
                questions.extend(conversation_questions(
                    &focus_turn.text,
                    &last_answer,
                    display_role,
                ));
            }
            SpeakerLabel::Ai | SpeakerLabel::Unknown => {}
        }
    }

    let topics = extract_topics(&snapshot.recent_turns, &snapshot.anchor_terms);
    questions.extend(topic_questions(&topics, role, display_role));

    questions
}

fn candidate_led_questions(snapshot: &FollowUpContextSnapshot, display_role: &str) -> Vec<String> {
    let questions: Vec<String> = CANDIDATE_INTENT_QUESTION_RULES
        .iter()
        .filter(|(intent, _)| snapshot.has_intent(*intent))
        .flat_map(|(_, rule_questions)| rule_questions.iter().map(|q| q.to_string()))
        .collect();

    if !questions.is_empty() {
        return questions;
    }
    match snapshot.anchor_terms.first() {
        Some(anchor) => anchor_driven_questions(anchor, display_role),
        None => Vec::new(),
    }
}

fn suggestion(text: impl Into<String>, kind: SilenceSuggestionKind) -> SilenceSuggestion {
    SilenceSuggestion {
        text: text.into(),
        kind,
    }
}

fn primary_anchor_text(snapshot: &FollowUpContextSnapshot) -> String {
    snapshot
        .anchor_terms
        .first()
        .cloned()
        .unwrap_or_else(|| "that".to_string())
        .replace('-', " ")
}

/// Silence replies keyed off the detected intents; each intent pair
/// contributes a (reply/clarification, question) pair.
fn adaptive_silence_replies(snapshot: &FollowUpContextSnapshot) -> Vec<SilenceSuggestion> {
    let anchor_text = primary_anchor_text(snapshot);
    let mut suggestions: Vec<SilenceSuggestion> = Vec::new();

    suggestions.extend(planning_silence_replies(snapshot));
    suggestions.extend(team_silence_replies(snapshot));
    suggestions.extend(technical_silence_replies(snapshot, &anchor_text));
    suggestions.extend(timeline_silence_replies(snapshot));

    if suggestions.is_empty() {
        suggestions.extend(reflective_silence_fallback(snapshot, &anchor_text));
    }

    suggestions
}

fn planning_silence_replies(snapshot: &FollowUpContextSnapshot) -> Vec<SilenceSuggestion> {
    let planning_focused = snapshot.has_intent(FollowUpIntent::Planning)
        || snapshot.has_intent(FollowUpIntent::Priority);
    if !planning_focused {
        return Vec::new();
    }
    vec![
        suggestion(
            "That makes sense. I would start with the highest-priority piece first.",
            SilenceSuggestionKind::Reply,
        ),
        suggestion(
            "Which part would you want to tackle first?",
            SilenceSuggestionKind::Question,
        ),
    ]
}

fn team_silence_replies(snapshot: &FollowUpContextSnapshot) -> Vec<SilenceSuggestion> {
    if !snapshot.has_intent(FollowUpIntent::Team) {
        return Vec::new();
    }
    vec![
        suggestion(
            "That helps. I am trying to understand how coordination works in practice.",
            SilenceSuggestionKind::Clarification,
        ),
        suggestion(
            "Who would I work with most closely on that?",
            SilenceSuggestionKind::Question,
        ),
    ]
}

fn technical_silence_replies(
    snapshot: &FollowUpContextSnapshot,
    anchor_text: &str,
) -> Vec<SilenceSuggestion> {
    if !snapshot.has_intent(FollowUpIntent::Technical) {
        return Vec::new();
    }
    vec![
        suggestion(
            "That makes sense. Let me make sure I understand the technical constraint you are highlighting.",
            SilenceSuggestionKind::Clarification,
        ),
        suggestion(
            format!("Can you say a bit more about how {anchor_text} shows up in practice?"),
            SilenceSuggestionKind::Question,
        ),
    ]
}

fn timeline_silence_replies(snapshot: &FollowUpContextSnapshot) -> Vec<SilenceSuggestion> {
    let timeline_focused = snapshot.has_intent(FollowUpIntent::Timeline)
        || snapshot.has_intent(FollowUpIntent::Status);
    if !timeline_focused {
        return Vec::new();
    }
    vec![
        suggestion(
            "That is helpful context. I am thinking through how that timeline affects the next step.",
            SilenceSuggestionKind::Reply,
        ),
        suggestion(
            "What should happen next from here?",
            SilenceSuggestionKind::Question,
        ),
    ]
}

fn reflective_silence_fallback(
    snapshot: &FollowUpContextSnapshot,
    anchor_text: &str,
) -> Vec<SilenceSuggestion> {
    let Some(focus_turn) = &snapshot.focus_turn else {
        return Vec::new();
    };
    if !is_useful_text(&focus_turn.text) {
        return Vec::new();
    }
    vec![
        suggestion(
            "That makes sense. I want to reflect back the main point before I add to it.",
            SilenceSuggestionKind::Reply,
        ),
        suggestion(
            format!("Could you expand a bit on {anchor_text} so I respond more precisely?"),
            SilenceSuggestionKind::Clarification,
        ),
    ]
}

fn candidate_continuation_suggestions(
    snapshot: &FollowUpContextSnapshot,
    display_role: &str,
) -> Vec<SilenceSuggestion> {
    let candidate_led: Vec<SilenceSuggestion> = candidate_led_questions(snapshot, display_role)
        .into_iter()
        .map(|q| SilenceSuggestion {
            text: q,
            kind: SilenceSuggestionKind::Question,
        })
        .collect();

    if !candidate_led.is_empty() {
        return candidate_led;
    }

    let Some(anchor) = snapshot.anchor_terms.first() else {
        return Vec::new();
    };
    vec![SilenceSuggestion {
        text: format!(
            "I want to stay on {} for a second because that seems central here.",
            anchor.replace('-', " ")
        ),
        kind: SilenceSuggestionKind::Reply,
    }]
}

fn anchor_driven_questions(anchor: &str, display_role: &str) -> Vec<String> {
    match anchor {
        "tomorrow" | "today" | "timeline" | "next steps" => vec![
            "What should I expect on the timeline from here?".to_string(),
            "What would be the most useful next step to clarify?".to_string(),
        ],
        "current status" | "status" => vec![
            "What is the current status from your side?".to_string(),
            "What should I understand about what's happening right now?".to_string(),
        ],
        "response" | "reply" | "follow-up" => vec![
            "Is there any blocker preventing a response right now?".to_string(),
            "What's the best way to follow up from here?".to_string(),
        ],
        "plan" | "priority" => vec![
            "What would a good plan look like from here?".to_string(),
            "Which step should I prioritize first?".to_string(),
        ],
        "team" | "role" => vec![
            "Who should I stay aligned with on this next?".to_string(),
            format!("How does this fit into the broader {display_role} role?"),
        ],
        _ => vec![
            format!("What should I understand about {anchor} from here?"),
            format!("What's the most useful next step around {anchor}?"),
        ],
    }
}

fn conversation_questions(
    interviewer_question: &str,
    candidate_answer: &str,
    display_role: &str,
) -> Vec<String> {
    if !is_useful_text(interviewer_question) {
        return Vec::new();
    }

    let q = interviewer_question.to_lowercase();
    let a = candidate_answer.to_lowercase();

    let mut questions: Vec<String> = matching_rule_questions(INTERVIEWER_QUESTION_RULES, &q, display_role);

    // Direct conversation references from key entities.
    questions.extend(
        extract_key_entities(interviewer_question)
            .into_iter()
            .take(2)
            .map(|entity| format!("How relevant is {entity} to this {display_role} role day to day?")),
    );

    questions.extend(matching_rule_questions(ANSWER_QUESTION_RULES, &a, display_role));

    questions
}

fn matching_rule_questions(rules: &[TextRule], text: &str, display_role: &str) -> Vec<String> {
    rules
        .iter()
        .filter(|rule| rule.matches(text))
        .flat_map(|rule| rule.render(display_role))
        .collect()
}

// ─────────────────────────────────────────────
// MARK: - Entity & topic extraction
// ─────────────────────────────────────────────

fn extract_key_entities(text: &str) -> Vec<String> {
    if !is_useful_text(text) {
        return Vec::new();
    }

    let mut entities: Vec<String> = Vec::new();
    let lowered = text.to_lowercase();

    let mut matched_topics: Vec<&str> = TOPIC_CANDIDATE_QUESTIONS
        .iter()
        .map(|(topic, _)| *topic)
        .filter(|topic| lowered.contains(topic))
        .collect();
    matched_topics.sort_by_key(|topic| std::cmp::Reverse(topic.len()));
    entities.extend(matched_topics.iter().take(2).map(|t| topic_display_name(t)));

    let structured_tokens: Vec<String> = text
        .split_whitespace()
        .map(|token| token.trim_matches(|c: char| c.is_ascii_punctuation()).to_string())
        .filter(|token| {
            token.chars().count() >= 3
                && (token.contains('/')
                    || token.contains('-')
                    || token.chars().any(|c| c.is_uppercase()))
        })
        .take(2)
        .collect();
    entities.extend(structured_tokens);

    let mut seen = HashSet::new();
    entities
        .into_iter()
        .filter(|e| seen.insert(e.to_lowercase()))
        .collect()
}

fn extract_topics(turns: &[ConversationTurn], anchors: &[String]) -> Vec<String> {
    let combined: String = turns
        .iter()
        .filter(|t| is_useful_text(&t.text))
        .map(|t| t.text.to_lowercase())
        .collect::<Vec<_>>()
        .join(" ");

    let mut found: Vec<String> = TOPIC_CANDIDATE_QUESTIONS
        .iter()
        .map(|(topic, _)| *topic)
        .filter(|topic| combined.contains(topic))
        .map(|t| t.to_string())
        .collect();

    found.extend(
        anchors
            .iter()
            .filter(|anchor| topic_question(anchor).is_some())
            .cloned(),
    );

    found
}

fn topic_questions(topics: &[String], role: &str, display_role: &str) -> Vec<String> {
    let focus = role_focus(role);
    let mut questions: Vec<String> = Vec::new();

    for topic in topics.iter().take(3) {
        if let Some(q) = topic_question(topic) {
            questions.push(q.to_string());
        }
        if let Some(focused) = focused_question(topic, focus, display_role) {
            questions.push(focused);
        }
    }
    questions
}

// ─────────────────────────────────────────────
// MARK: - Role focus
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum RoleFocus {
    Engineering,
    Product,
    Design,
    Data,
    Infrastructure,
    Security,
    Business,
    General,
}

const ROLE_FOCUS_RULES: [(RoleFocus, &[&str]); 7] = [
    (RoleFocus::Security, &["security", "infosec", "pentest"]),
    (RoleFocus::Infrastructure, &["devops", "sre", "platform", "cloud", "infrastructure"]),
    (RoleFocus::Engineering, &["engineer", "developer", "ios", "android", "frontend", "backend"]),
    (RoleFocus::Product, &["product", "project", "program manager"]),
    (RoleFocus::Design, &["designer", "ux", "ui"]),
    (RoleFocus::Data, &["data", "machine learning", "ml", "ai engineer"]),
    (RoleFocus::Business, &["sales", "marketing", "business"]),
];

fn role_focus(role: &str) -> RoleFocus {
    ROLE_FOCUS_RULES
        .iter()
        .find(|(_, keywords)| keywords.iter().any(|k| role.contains(k)))
        .map(|(focus, _)| *focus)
        .unwrap_or(RoleFocus::General)
}

fn focused_question(topic: &str, focus: RoleFocus, display_role: &str) -> Option<String> {
    use RoleFocus::*;
    match (focus, topic) {
        (Engineering, "architecture") | (Engineering, "microservices") | (Engineering, "api")
        | (Engineering, "database") => Some(format!(
            "How much ownership would a {display_role} have over {} decisions?",
            topic_display_name(topic)
        )),
        (Engineering, "aws") | (Engineering, "docker") | (Engineering, "kubernetes")
        | (Engineering, "ci/cd") | (Infrastructure, "aws") | (Infrastructure, "docker")
        | (Infrastructure, "kubernetes") | (Infrastructure, "ci/cd") => Some(format!(
            "How hands-on is this {display_role} role with the team's {} work?",
            topic_display_name(topic)
        )),
        (Engineering, "performance") | (Data, "performance") => Some(format!(
            "What performance goals or constraints matter most for this {display_role} role?"
        )),
        (Security, "security") => Some(
            "How involved would I be in security reviews and secure development practices in this role?"
                .to_string(),
        ),
        (Product, "stakeholder") | (Product, "agile") | (Product, "scrum") => Some(format!(
            "How much cross-functional ownership would this {display_role} role have around {}?",
            topic_display_name(topic)
        )),
        _ => None,
    }
}

// ─────────────────────────────────────────────
// MARK: - Static question tables (Swift parity)
// ─────────────────────────────────────────────

fn depth_questions(display_role: &str) -> Vec<String> {
    vec![
        format!("What does a typical day look like for a {display_role} here?"),
        format!("What are the biggest growth opportunities for someone in the {display_role} role?"),
    ]
}

fn role_based_questions(role: &str) -> Vec<String> {
    for (keywords, questions) in ROLE_DOMAIN_QUESTIONS {
        if keywords.iter().any(|k| role.contains(k)) {
            return questions.iter().take(2).map(|q| q.to_string()).collect();
        }
    }
    Vec::new()
}

const ROLE_DOMAIN_QUESTIONS: [(&[&str], &[&str]); 10] = [
    (
        &["software", "developer", "engineer", "frontend", "backend", "fullstack", "full-stack", "full stack", "ios", "android", "mobile", "web dev"],
        &[
            "What does the code review process look like?",
            "How often does the team ship to production?",
            "Do you do pair programming or mob sessions?",
            "What's the testing culture like here?",
            "How do you handle tech debt?",
            "What's the on-call rotation like?",
            "Are engineers involved in product decisions?",
            "What's the CI/CD pipeline like?",
        ],
    ),
    (
        &["digital marketing", "marketing", "growth", "seo", "sem", "content", "social media", "brand", "performance marketing"],
        &[
            "What marketing channels are performing best right now?",
            "What's the monthly ad budget I'd be managing?",
            "Which analytics tools does the team use?",
            "How do you measure campaign success here?",
            "Is there a content strategy I'd be building on?",
            "How closely does marketing work with the product team?",
            "What's the team's approach to A/B testing?",
            "Are there any upcoming product launches I'd support?",
        ],
    ),
    (
        &["cybersecurity", "security", "infosec", "information security", "penetration", "pentest", "soc", "threat", "compliance"],
        &[
            "What's the current security posture of the organization?",
            "Which security frameworks do you follow?",
            "How does the team handle incident response?",
            "What security tools and platforms are in place?",
            "Is there a bug bounty or vulnerability disclosure program?",
            "How often do you run security audits?",
            "What's the biggest security challenge you're facing?",
            "How does security collaborate with the dev team?",
        ],
    ),
    (
        &["data scientist", "data science", "machine learning", "ml engineer", "ai engineer", "data analyst", "analytics"],
        &[
            "What data infrastructure does the team use?",
            "How are models deployed to production?",
            "What kinds of datasets would I be working with?",
            "How does the team evaluate model performance?",
            "Is there a preference for specific ML frameworks?",
            "How closely does data science work with engineering?",
        ],
    ),
    (
        &["product manager", "project manager", "program manager", "scrum master", "agile coach", "pm"],
        &[
            "How are product priorities decided here?",
            "What does the sprint cadence look like?",
            "How much customer interaction would I have?",
            "What tools does the team use for roadmapping?",
            "How do you balance stakeholder requests with tech debt?",
            "What's the team's approach to user research?",
        ],
    ),
    (
        &["designer", "ux", "ui", "product design", "graphic design", "visual design", "interaction design"],
        &[
            "What does the design process look like here?",
            "Which design tools does the team use?",
            "How closely do designers work with developers?",
            "Is there an existing design system?",
            "How do you gather user feedback on designs?",
            "What's the handoff process like?",
        ],
    ),
    (
        &["devops", "sre", "site reliability", "infrastructure", "cloud", "platform engineer"],
        &[
            "What cloud providers are you using?",
            "How is infrastructure managed — IaC or manual?",
            "What does the monitoring and alerting setup look like?",
            "How do you handle deployments and rollbacks?",
            "What's the uptime target for the platform?",
            "Is there a dedicated on-call rotation?",
        ],
    ),
    (
        &["qa", "quality", "test engineer", "tester", "automation"],
        &[
            "What's the current test coverage like?",
            "Which testing frameworks does the team use?",
            "Is there a dedicated QA process or is it shared with devs?",
            "How do you handle regression testing?",
            "What's the release testing process?",
        ],
    ),
    (
        &["sales", "business development", "account executive", "bdr", "sdr"],
        &[
            "What does the sales cycle look like?",
            "What CRM tools does the team use?",
            "How are leads generated and qualified?",
            "What's the average deal size?",
            "How is quota structured here?",
        ],
    ),
    (
        &["hr", "human resources", "people ops", "recruiter", "talent"],
        &[
            "What's the company culture like?",
            "How does the team handle employee engagement?",
            "What HRIS system do you use?",
            "How is performance evaluated?",
            "What's the hiring volume like right now?",
        ],
    ),
];

const CANDIDATE_INTENT_QUESTION_RULES: &[(FollowUpIntent, &[&str])] = &[
    (FollowUpIntent::Timeline, &[
        "What timeline should I expect from here?",
        "What would be the most useful thing to clarify about next steps?",
    ]),
    (FollowUpIntent::Status, &[
        "What is the current status from your side?",
        "What should I understand about what's happening right now?",
    ]),
    (FollowUpIntent::Response, &[
        "Is there any blocker preventing a response right now?",
        "What's the best way to follow up from here?",
    ]),
    (FollowUpIntent::Planning, &[
        "What would a good plan look like from here?",
        "Which step should come first?",
    ]),
    (FollowUpIntent::Priority, &[
        "What should I prioritize first?",
        "Which item matters most to resolve next?",
    ]),
    (FollowUpIntent::Team, &[
        "Who should I stay aligned with on this next?",
        "How should this be coordinated across the team?",
    ]),
    (FollowUpIntent::Technical, &[
        "Which technical constraint matters most for the next step?",
        "How hands-on would I be with the implementation details here?",
    ]),
    (FollowUpIntent::Growth, &[
        "What would strong progress look like from here?",
        "What should I focus on to stand out in this context?",
    ]),
];

struct TextRule {
    keywords: &'static [&'static str],
    required_keywords: &'static [&'static str],
    templates: &'static [&'static str],
}

impl TextRule {
    fn matches(&self, text: &str) -> bool {
        self.required_keywords.iter().all(|k| text.contains(k))
            && self.keywords.iter().any(|k| text.contains(k))
    }

    fn render(&self, display_role: &str) -> Vec<String> {
        self.templates
            .iter()
            .map(|t| t.replace("{role}", display_role))
            .collect()
    }
}

const INTERVIEWER_QUESTION_RULES: &[TextRule] = &[
    TextRule {
        keywords: &["challenge", "difficult", "struggle", "hard time"],
        required_keywords: &[],
        templates: &[
            "What's the biggest challenge the {role} team is facing right now?",
            "How does the team typically handle unexpected setbacks?",
        ],
    },
    TextRule {
        keywords: &["team", "collaborat", "work with", "cross-functional"],
        required_keywords: &[],
        templates: &[
            "How big is the {role} team I'd be joining?",
            "What does collaboration look like day to day here?",
        ],
    },
    TextRule {
        keywords: &["lead", "manag", "direct", "oversee"],
        required_keywords: &[],
        templates: &[
            "What's the management style like on the {role} team?",
            "How much autonomy would I have as a {role}?",
        ],
    },
    TextRule {
        keywords: &["fail", "mistake", "went wrong", "regret"],
        required_keywords: &[],
        templates: &[
            "How does the team handle mistakes — is there a blameless culture?",
            "What's the process when something goes wrong in production?",
        ],
    },
    TextRule {
        keywords: &["success", "proud", "achievement", "accomplish"],
        required_keywords: &[],
        templates: &[
            "What does success look like for a {role} after 6 months?",
            "How are achievements recognized on the team?",
        ],
    },
    TextRule {
        keywords: &["design", "architect", "build", "implement", "system"],
        required_keywords: &[],
        templates: &[
            "What's the current tech stack I'd be working with?",
            "Is there room to propose new tools or approaches?",
        ],
    },
    TextRule {
        keywords: &["conflict", "disagree", "pushback", "tension"],
        required_keywords: &[],
        templates: &[
            "How does the {role} team usually resolve disagreements?",
            "Is there a culture of open feedback here?",
        ],
    },
    TextRule {
        keywords: &["role", "company", "position", "leaving"],
        required_keywords: &["why"],
        templates: &[
            "What do people enjoy most about working here?",
            "What's the growth path for a {role}?",
        ],
    },
    TextRule {
        keywords: &["experience", "background", "tell me about yourself", "walk me through"],
        required_keywords: &[],
        templates: &[
            "What kind of experience matters most for this {role} role?",
            "What does the onboarding process look like for a {role}?",
        ],
    },
    TextRule {
        keywords: &["approach", "how would you", "solve", "process"],
        required_keywords: &[],
        templates: &[
            "What tools does the {role} team use for this kind of work?",
            "Is there a preferred methodology the team follows?",
        ],
    },
];

const ANSWER_QUESTION_RULES: &[TextRule] = &[
    TextRule {
        keywords: &["project", "built", "developed", "launched"],
        required_keywords: &[],
        templates: &["Are there similar projects planned that I'd get to work on as a {role}?"],
    },
    TextRule {
        keywords: &["learn", "improve", "grow", "training"],
        required_keywords: &[],
        templates: &["Does the company offer learning resources or training budgets?"],
    },
    TextRule {
        keywords: &["%", "percent", "reduced", "increased", "improved"],
        required_keywords: &[],
        templates: &["What metrics does the {role} team track most closely?"],
    },
];

fn candidate_category_questions(category: QuestionCategory) -> &'static [&'static str] {
    match category {
        QuestionCategory::Behavioral => &[
            "How does the team handle high-pressure situations?",
            "What's an example of a recent team win?",
            "How do you support work-life balance here?",
        ],
        QuestionCategory::Technical => &[
            "What's the tech stack I'd be working with?",
            "How does the team approach code quality?",
            "Are there any major tech migrations planned?",
        ],
        QuestionCategory::Situational => &[
            "How does the team prioritize when everything feels urgent?",
            "What happens when a project doesn't go as planned?",
            "How are decisions made when there's disagreement?",
        ],
        QuestionCategory::Competency => &[
            "What skills matter most for this role?",
            "What does growth look like here?",
            "How do top performers stand out on the team?",
        ],
        QuestionCategory::SmallTalk => &[
            "What do you enjoy most about working here?",
            "How long have you been with the company?",
            "What's the team vibe like?",
        ],
        QuestionCategory::Roleplay => &[
            "How would this kind of scenario play out in real life here?",
            "Does the team run through these situations regularly?",
        ],
        _ => &[
            "What should I know about the team that's not in the job description?",
            "What's the next step in the interview process?",
            "Is there anything else you'd like me to elaborate on?",
        ],
    }
}

fn meeting_type_questions(group: MeetingGroup) -> &'static [&'static str] {
    match group {
        MeetingGroup::Interview => &[
            "What does success look like in this role after the first few months?",
            "What tends to differentiate the people who do best here?",
        ],
        MeetingGroup::Meeting => &[
            "Which outcome matters most from this discussion?",
            "What risks or dependencies should we resolve first?",
        ],
        MeetingGroup::ClientCall => &[
            "What would make this feel like a successful outcome for you?",
            "What's the biggest blocker you're trying to solve right now?",
        ],
        MeetingGroup::Presentation => &[
            "Which part would you like me to go deeper on?",
            "What questions usually come up after this kind of presentation?",
        ],
        MeetingGroup::Casual => &[
            "What part of this topic matters most to you personally?",
            "What's the most useful next step from here?",
        ],
        MeetingGroup::Brainstorming => &[
            "Which direction feels most promising to explore next?",
            "What constraint should we optimize around first?",
        ],
        MeetingGroup::Unknown => &[
            "What would be the most useful next step from here?",
            "What context would help move this conversation forward?",
        ],
    }
}

const GENERIC_INTERVIEW_SILENCE_FILLERS: [&str; 3] = [
    "What should I know about the team that's not in the job description?",
    "What's the next step in the interview process?",
    "Is there anything else you'd like me to elaborate on?",
];

fn has_hiring_context(snapshot: &FollowUpContextSnapshot, role: &str) -> bool {
    let combined = std::iter::once(role.to_string())
        .chain(snapshot.recent_turns.iter().map(|t| t.text.clone()))
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase();

    const HIRING_SIGNALS: [&str; 11] = [
        "interview", "job", "role", "position", "hiring", "team", "manager", "company",
        "process", "offer", "candidate",
    ];
    HIRING_SIGNALS.iter().any(|signal| combined.contains(signal))
}

// ─────────────────────────────────────────────
// MARK: - Topic table & helpers
// ─────────────────────────────────────────────

const TOPIC_CANDIDATE_QUESTIONS: [(&str, &str); 27] = [
    ("react", "Is the frontend primarily React, or are there other frameworks too?"),
    ("swift", "Are there plans to adopt newer Swift features like async/await?"),
    ("python", "What does the team use Python for — data, backend, or automation?"),
    ("java", "What version of Java is the codebase on?"),
    ("kubernetes", "How mature is the Kubernetes setup here?"),
    ("docker", "Is everything containerized, or just specific services?"),
    ("aws", "Which AWS services does the team rely on most?"),
    ("gcp", "How deep is the team's investment in Google Cloud?"),
    ("azure", "Is there a multi-cloud strategy, or all Azure?"),
    ("machine learning", "How are ML models deployed and monitored in production?"),
    ("ai", "How is the team thinking about AI adoption?"),
    ("database", "What databases does the team use?"),
    ("sql", "Are there any plans to migrate or optimize the database layer?"),
    ("api", "Is the API RESTful, GraphQL, or something else?"),
    ("microservices", "How many microservices is the team managing?"),
    ("architecture", "Is there a push toward any specific architecture pattern?"),
    ("performance", "What performance benchmarks does the team aim for?"),
    ("security", "How is security handled during development?"),
    ("ci/cd", "What does the CI/CD pipeline look like?"),
    ("agile", "How strictly does the team follow Agile?"),
    ("scrum", "How long are your sprint cycles?"),
    ("remote", "Is the team fully remote or hybrid?"),
    ("deadline", "How does the team handle tight deadlines?"),
    ("stakeholder", "How much stakeholder interaction would I have?"),
    ("budget", "What kind of budget does the team work with?"),
    ("mentor", "Is there a mentorship program or culture here?"),
    ("startup", "What stage is the company at right now?"),
];

fn topic_question(topic: &str) -> Option<&'static str> {
    TOPIC_CANDIDATE_QUESTIONS
        .iter()
        .find(|(key, _)| *key == topic)
        .map(|(_, question)| *question)
}

fn topic_display_name(topic: &str) -> String {
    match topic {
        "ci/cd" => "CI/CD".to_string(),
        "aws" => "AWS".to_string(),
        "gcp" => "GCP".to_string(),
        "api" => "API".to_string(),
        "sql" => "SQL".to_string(),
        _ => title_case(topic),
    }
}

fn is_useful_text(text: &str) -> bool {
    let normalized = text.trim();
    if normalized.chars().count() < 12 {
        return false;
    }

    let lowered = normalized.to_lowercase();
    let words = lowered
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| !w.is_empty())
        .count();
    if words >= 4 {
        return true;
    }

    TOPIC_CANDIDATE_QUESTIONS
        .iter()
        .any(|(topic, _)| lowered.contains(topic))
}

fn title_case(text: &str) -> String {
    text.split(' ')
        .filter(|w| !w.is_empty())
        .map(|word| {
            let mut chars = word.chars();
            match chars.next() {
                Some(first) => first.to_uppercase().collect::<String>() + chars.as_str(),
                None => String::new(),
            }
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn dedupe(items: Vec<String>) -> Vec<String> {
    let mut seen = HashSet::new();
    items.into_iter().filter(|i| seen.insert(i.clone())).collect()
}

#[cfg(test)]
#[path = "follow_up_predictor_tests.rs"]
mod tests;
