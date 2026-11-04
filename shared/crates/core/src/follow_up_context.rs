//! Follow-up context snapshot — distills recent conversation turns into the
//! signals used by the follow-up predictor and prefetch prompt builders.
//!
//! Canonical port of the macOS `FollowUpContextSnapshot.swift` /
//! `FollowUpContextAnalyzer` (Swift-only before this port; Windows gains it
//! via the shared core).

use crate::models::{ConversationTurn, QuestionCategory, SpeakerLabel};
use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

/// Default number of recent turns to keep (AppConfig.followUpContextTurns).
pub const DEFAULT_FOLLOW_UP_CONTEXT_TURNS: u32 = 6;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ConversationDirection {
    InterviewerLed,
    CandidateLed,
    Mixed,
    Unknown,
}

/// Conversational intents detected in the focus turn.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum FollowUpIntent {
    Timeline,
    Status,
    Response,
    Planning,
    Priority,
    Team,
    Technical,
    Growth,
    General,
}

#[derive(Debug, Clone, uniffi::Record)]
pub struct FollowUpContextSnapshot {
    pub recent_turns: Vec<ConversationTurn>,
    pub focus_turn: Option<ConversationTurn>,
    pub previous_turn: Option<ConversationTurn>,
    pub direction: ConversationDirection,
    pub anchor_terms: Vec<String>,
    pub intents: Vec<FollowUpIntent>,
    pub fingerprint: String,
}

impl FollowUpContextSnapshot {
    pub fn category_hint(&self) -> QuestionCategory {
        self.focus_turn
            .as_ref()
            .map(|t| t.question_category)
            .or_else(|| self.previous_turn.as_ref().map(|t| t.question_category))
            .unwrap_or(QuestionCategory::Unknown)
    }

    pub fn has_candidate_participation(&self) -> bool {
        self.recent_turns
            .iter()
            .any(|t| t.speaker == SpeakerLabel::Candidate && t.is_usable())
    }

    pub fn is_thin(&self) -> bool {
        self.recent_turns.len() < 2 && self.anchor_terms.is_empty()
    }

    pub fn has_intent(&self, intent: FollowUpIntent) -> bool {
        self.intents.contains(&intent)
    }
}

/// Record accessors exported for the platforms (uniffi records carry no methods).
#[uniffi::export]
pub fn snapshot_category_hint(snapshot: FollowUpContextSnapshot) -> QuestionCategory {
    snapshot.category_hint()
}

#[uniffi::export]
pub fn snapshot_has_candidate_participation(snapshot: FollowUpContextSnapshot) -> bool {
    snapshot.has_candidate_participation()
}

#[uniffi::export]
pub fn snapshot_is_thin(snapshot: FollowUpContextSnapshot) -> bool {
    snapshot.is_thin()
}

// ─────────────────────────────────────────────
// MARK: - Analyzer
// ─────────────────────────────────────────────

static STOP_WORDS: Lazy<HashSet<&'static str>> = Lazy::new(|| {
    [
        "a", "an", "and", "are", "be", "can", "did", "do", "for", "from", "how", "i", "if", "in",
        "is", "it", "me", "my", "of", "on", "or", "the", "this", "to", "we", "what", "when",
        "where", "who", "why", "with", "would", "you", "your", "right", "now", "there", "their",
        "they", "them", "about",
    ]
    .into_iter()
    .collect()
});

const PHRASE_ANCHORS: [(&str, &str); 20] = [
    ("right now", "current status"),
    ("current status", "current status"),
    ("next step", "next steps"),
    ("next steps", "next steps"),
    ("not replying", "response"),
    ("no reply", "response"),
    ("follow up", "follow-up"),
    ("follow-up", "follow-up"),
    ("timeline", "timeline"),
    ("tomorrow", "tomorrow"),
    ("today", "today"),
    ("plan", "plan"),
    ("priority", "priority"),
    ("prioritize", "priority"),
    ("reply", "response"),
    ("respond", "response"),
    ("status", "current status"),
    ("team", "team"),
    ("role", "role"),
    ("project", "project"),
];

// "deadline" overflowed the array above in the Swift source order; keep it.
const EXTRA_PHRASE_ANCHORS: [(&str, &str); 1] = [("deadline", "deadline")];

/// Build a context snapshot from conversation history. Pass `max_turns = 0`
/// for the default window (6 turns).
#[uniffi::export]
pub fn build_follow_up_snapshot(
    history: Vec<ConversationTurn>,
    max_turns: u32,
) -> FollowUpContextSnapshot {
    let max_turns = if max_turns == 0 {
        DEFAULT_FOLLOW_UP_CONTEXT_TURNS as usize
    } else {
        max_turns as usize
    };

    let useful: Vec<ConversationTurn> = history
        .into_iter()
        .filter(|t| t.speaker != SpeakerLabel::Ai)
        .filter(is_useful_turn)
        .collect();
    let start = useful.len().saturating_sub(max_turns);
    let recent_turns: Vec<ConversationTurn> = useful[start..].to_vec();

    let focus_turn = recent_turns.last().cloned();
    let previous_turn = if recent_turns.len() >= 2 {
        recent_turns.get(recent_turns.len() - 2).cloned()
    } else {
        None
    };
    let anchor_terms = extract_anchor_terms(&recent_turns);
    let intents = detect_intents(
        focus_turn.as_ref().map(|t| t.text.as_str()).unwrap_or(""),
        focus_turn
            .as_ref()
            .map(|t| t.question_category)
            .unwrap_or(QuestionCategory::Unknown),
        &anchor_terms,
    );
    let direction = infer_direction(&recent_turns);
    let fingerprint = recent_turns
        .iter()
        .map(|t| {
            format!(
                "{}:{}",
                t.speaker.serialized_value(),
                normalized_fingerprint_text(&t.text)
            )
        })
        .collect::<Vec<_>>()
        .join("|");

    FollowUpContextSnapshot {
        recent_turns,
        focus_turn,
        previous_turn,
        direction,
        anchor_terms,
        intents,
        fingerprint,
    }
}

fn is_useful_turn(turn: &ConversationTurn) -> bool {
    // A short refusal, correction, or acknowledgement can change the next move.
    // Length is not evidence of conversational relevance.
    turn.text.chars().any(char::is_alphanumeric)
}

fn infer_direction(turns: &[ConversationTurn]) -> ConversationDirection {
    let interviewer = turns
        .iter()
        .filter(|t| t.speaker == SpeakerLabel::Interviewer)
        .count();
    let candidate = turns
        .iter()
        .filter(|t| t.speaker == SpeakerLabel::Candidate)
        .count();

    match (interviewer, candidate) {
        (0, 0) => ConversationDirection::Unknown,
        (i, c) if i > 0 && c > 0 => ConversationDirection::Mixed,
        (i, _) if i > 0 => ConversationDirection::InterviewerLed,
        (_, c) if c > 0 => ConversationDirection::CandidateLed,
        _ => ConversationDirection::Unknown,
    }
}

fn extract_anchor_terms(turns: &[ConversationTurn]) -> Vec<String> {
    let combined = turns
        .iter()
        .map(|t| t.text.clone())
        .collect::<Vec<_>>()
        .join(" ")
        .to_lowercase();
    let mut anchors: Vec<String> = Vec::new();

    for (phrase, anchor) in PHRASE_ANCHORS.iter().chain(EXTRA_PHRASE_ANCHORS.iter()) {
        if combined.contains(phrase) {
            anchors.push((*anchor).to_string());
        }
    }

    let focus_text = turns
        .last()
        .map(|t| t.text.to_lowercase())
        .unwrap_or(combined);
    let tokens: Vec<String> = focus_text
        .split(|c: char| !c.is_alphanumeric())
        .filter(|t| t.chars().count() >= 4)
        .filter(|t| !STOP_WORDS.contains(t))
        .take(4)
        .map(|t| t.to_string())
        .collect();
    anchors.extend(tokens);

    let mut seen = HashSet::new();
    anchors.into_iter().filter(|a| seen.insert(a.clone())).collect()
}

fn detect_intents(
    text: &str,
    category: QuestionCategory,
    anchors: &[String],
) -> Vec<FollowUpIntent> {
    /// Keyword-triggered intents plus the categories that force them.
    const INTENT_RULES: [(FollowUpIntent, &[&str], &[QuestionCategory]); 8] = [
        (
            FollowUpIntent::Timeline,
            &["when", "timeline", "tomorrow", "schedule", "next step", "next steps"],
            &[],
        ),
        (
            FollowUpIntent::Status,
            &["right now", "currently", "status", "doing"],
            &[],
        ),
        (
            FollowUpIntent::Response,
            &["reply", "respond", "response", "follow up", "follow-up", "not replying"],
            &[],
        ),
        (
            FollowUpIntent::Planning,
            &["plan", "approach", "handle", "work through"],
            &[],
        ),
        (
            FollowUpIntent::Priority,
            &["priority", "prioritize", "urgent"],
            &[],
        ),
        (
            FollowUpIntent::Team,
            &["team", "manager", "collaborat", "stakeholder"],
            &[],
        ),
        (
            FollowUpIntent::Technical,
            &["api", "system", "database", "architecture", "code", "deploy"],
            &[QuestionCategory::Technical, QuestionCategory::SystemDesign],
        ),
        (
            FollowUpIntent::Growth,
            &["growth", "career", "role", "success"],
            &[QuestionCategory::Competency],
        ),
    ];

    let lowered = text.to_lowercase();
    let mut intents: Vec<FollowUpIntent> = INTENT_RULES
        .iter()
        .filter(|(_, tokens, categories)| {
            categories.contains(&category) || tokens.iter().any(|token| lowered.contains(token))
        })
        .map(|(intent, _, _)| *intent)
        .collect();

    if intents.is_empty() && !anchors.is_empty() {
        intents.push(FollowUpIntent::General);
    }

    intents
}

static MULTI_SPACE_RE: Lazy<Regex> = Lazy::new(|| Regex::new(r"\s+").expect("static regex"));

fn normalized_fingerprint_text(text: &str) -> String {
    let lowered = text.to_lowercase();
    MULTI_SPACE_RE.replace_all(&lowered, " ").trim().to_string()
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::UtteranceIntent;

    pub(crate) fn turn(speaker: SpeakerLabel, text: &str) -> ConversationTurn {
        let mut t = ConversationTurn::new(speaker, text.to_string(), 0.9);
        t.utterance_intent = UtteranceIntent::Question;
        t
    }

    #[test]
    fn snapshot_windows_and_filters_history() {
        let history = vec![
            turn(SpeakerLabel::Ai, "AI response that should be excluded from context"),
            turn(SpeakerLabel::Interviewer, "  "), // empty → filtered
            turn(SpeakerLabel::Interviewer, "What is your plan for the migration project timeline?"),
            turn(SpeakerLabel::Candidate, "I would start with the database schema and then move the API layer."),
        ];
        let snapshot = build_follow_up_snapshot(history, 0);
        assert_eq!(snapshot.recent_turns.len(), 2);
        assert_eq!(snapshot.direction, ConversationDirection::Mixed);
        assert!(snapshot.has_candidate_participation());
        assert!(!snapshot.is_thin());
        assert!(snapshot.focus_turn.is_some());
        assert_eq!(
            snapshot.focus_turn.as_ref().unwrap().speaker,
            SpeakerLabel::Candidate
        );
    }

    #[test]
    fn anchors_come_from_phrases_and_focus_tokens() {
        let history = vec![turn(
            SpeakerLabel::Interviewer,
            "What is the timeline for the deployment project right now?",
        )];
        let snapshot = build_follow_up_snapshot(history, 0);
        assert!(snapshot.anchor_terms.contains(&"timeline".to_string()));
        assert!(snapshot.anchor_terms.contains(&"current status".to_string()));
        assert!(snapshot.anchor_terms.contains(&"project".to_string()));
        // Focus-token anchors: "timeline", "deployment", "project" (>=4 chars, non-stop-words)
        assert!(snapshot.anchor_terms.contains(&"deployment".to_string()));
    }

    #[test]
    fn intents_detected_from_focus_turn() {
        let history = vec![turn(
            SpeakerLabel::Interviewer,
            "When should we schedule the next steps for the team and stakeholders?",
        )];
        let snapshot = build_follow_up_snapshot(history, 0);
        assert!(snapshot.has_intent(FollowUpIntent::Timeline));
        assert!(snapshot.has_intent(FollowUpIntent::Team));
    }

    #[test]
    fn fingerprint_is_stable_and_normalized() {
        let history = vec![turn(SpeakerLabel::Interviewer, "What's the PLAN, exactly?!")];
        let snapshot = build_follow_up_snapshot(history.clone(), 0);
        let again = build_follow_up_snapshot(history, 0);
        assert_eq!(snapshot.fingerprint, again.fingerprint);
        assert!(snapshot.fingerprint.contains("what's the plan, exactly?!"));
    }

    #[test]
    fn brief_replies_remain_the_focus_across_conversation_types() {
        for text in ["No.", "Why?", "At six.", "হ্যাঁ", "可以"] {
            let snapshot = build_follow_up_snapshot(vec![
                turn(SpeakerLabel::Interviewer, "Can we agree on this proposal for the next meeting?"),
                turn(SpeakerLabel::Candidate, text),
            ], 0);
            assert_eq!(snapshot.focus_turn.unwrap().text, text);
            assert!(snapshot.recent_turns.iter().any(|t| t.speaker == SpeakerLabel::Candidate));
        }
    }

    #[test]
    fn different_non_english_conversations_have_different_cache_keys() {
        let first = build_follow_up_snapshot(vec![turn(SpeakerLabel::Candidate, "আগামীকাল দেখা হবে")], 0);
        let second = build_follow_up_snapshot(vec![turn(SpeakerLabel::Candidate, "আজ দেখা হবে না")], 0);
        assert_ne!(first.fingerprint, second.fingerprint);
    }

    #[test]
    fn punctuation_and_unicode_marks_are_part_of_the_conversation_identity() {
        for (a, b) in [("We can go.", "We can go?"), ("দিন", "দেন")] {
            let first = build_follow_up_snapshot(vec![turn(SpeakerLabel::Candidate, a)], 0);
            let second = build_follow_up_snapshot(vec![turn(SpeakerLabel::Candidate, b)], 0);
            assert_ne!(first.fingerprint, second.fingerprint);
        }
    }

    #[test]
    fn empty_history_is_thin_and_unknown() {
        let snapshot = build_follow_up_snapshot(vec![], 0);
        assert!(snapshot.is_thin());
        assert_eq!(snapshot.direction, ConversationDirection::Unknown);
        assert_eq!(snapshot.category_hint(), QuestionCategory::Unknown);
        assert!(!snapshot.has_candidate_participation());
    }
}
