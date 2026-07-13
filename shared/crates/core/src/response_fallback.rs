//! Fallback answer construction — deterministic, grounded answers used when
//! generation fails validation or gets cut off. Port of
//! `ResponseFallbackAnswerBuilder.swift` + `ResponseFallbackAnswerPlan.swift`.

use crate::adaptive_response_policy::{meeting_group, MeetingGroup};
use crate::models::{
    ConversationTurn, MeetingType, QuestionCategory, ResponseLength, ResponseTone, UserProfile,
    UtteranceIntent,
};

/// Build the deterministic fallback answer for a turn.
#[uniffi::export]
pub fn build_fallback_answer(
    turn: ConversationTurn,
    profile: UserProfile,
    prior_response: Option<String>,
) -> String {
    if turn.utterance_intent != UtteranceIntent::Question {
        return conversational_reply(&turn, prior_response.as_deref());
    }
    if turn.question_category == QuestionCategory::SmallTalk {
        return small_talk_reply(&turn);
    }
    if crate::adaptive_response_policy::is_reflective_follow_up(turn.text.clone()) {
        return follow_up_reply(&profile, prior_response.as_deref());
    }
    if is_closing_question(&turn.text) {
        return closing_question_reply(&turn);
    }
    if is_roleplay_turn(&turn) {
        return roleplay_reply(&turn);
    }
    plan_sections(&turn, &profile).join(" ")
}

// ─────────────────────────────────────────────
// MARK: - Topic summary
// ─────────────────────────────────────────────

struct TopicSummary {
    keywords: Vec<String>,
}

const EXCLUDED_TOPIC_WORDS: [&str; 23] = [
    "about", "with", "that", "this", "there", "their", "would", "could", "should", "what",
    "when", "where", "which", "your", "you", "tell", "walk", "through", "time", "thing",
    "things", "question", "answer",
];
const EXTRA_EXCLUDED_TOPIC_WORDS: [&str; 2] = ["approach", "experience"];

impl TopicSummary {
    fn new(question: &str) -> Self {
        let keywords = question
            .to_lowercase()
            .split(|c: char| !c.is_alphanumeric())
            .filter(|w| w.chars().count() >= 4)
            .filter(|w| {
                !EXCLUDED_TOPIC_WORDS.contains(w) && !EXTRA_EXCLUDED_TOPIC_WORDS.contains(w)
            })
            .take(5)
            .map(|w| w.to_string())
            .collect();
        Self { keywords }
    }

    fn short_phrase(&self) -> String {
        if self.keywords.is_empty() {
            "the topic".to_string()
        } else {
            self.keywords.join(" ")
        }
    }

    fn contains(&self, term: &str) -> bool {
        self.keywords.iter().any(|k| k == term)
    }
}

// ─────────────────────────────────────────────
// MARK: - Reply variants
// ─────────────────────────────────────────────

fn conversational_reply(turn: &ConversationTurn, prior_response: Option<&str>) -> String {
    let topic = TopicSummary::new(&turn.text);
    let phrase = topic.short_phrase();

    match turn.utterance_intent {
        UtteranceIntent::Acknowledgement => {
            let prior_topic = prior_response
                .map(|prior| TopicSummary::new(prior).short_phrase())
                .unwrap_or_else(|| phrase.clone());
            format!("That connects to {prior_topic}. I would keep that point clear and move to the next question.")
        }
        UtteranceIntent::Instruction => {
            format!("Ready. I will shift toward {phrase} and keep the next answer focused.")
        }
        UtteranceIntent::Scheduling => {
            "That timing works. I will keep the next step clear and practical.".to_string()
        }
        UtteranceIntent::CheckIn => {
            "Yes, I am ready. I can keep going and stay concise.".to_string()
        }
        UtteranceIntent::Statement => {
            format!("That context helps. I will factor in {phrase} when I answer the next question.")
        }
        UtteranceIntent::Filler | UtteranceIntent::Unknown => {
            format!("Understood. I will stay focused on {phrase} and keep the response useful.")
        }
        UtteranceIntent::Question => {
            let mut fallback_turn =
                ConversationTurn::new(crate::models::SpeakerLabel::Interviewer, phrase, 1.0);
            fallback_turn.utterance_intent = UtteranceIntent::Question;
            plan_sections(&fallback_turn, &UserProfile::default()).join(" ")
        }
    }
}

fn small_talk_reply(turn: &ConversationTurn) -> String {
    let topic = TopicSummary::new(&turn.text);
    if topic.contains("weather") {
        return "The weather has been nice enough, thank you. I am ready to continue.".to_string();
    }
    if topic.contains("office") || topic.contains("finding") {
        return "No trouble finding it, thank you. I am glad to be here.".to_string();
    }
    if topic.contains("outside") || topic.contains("work") {
        return "Outside work, I like activities that help me reset and stay curious.".to_string();
    }
    "It has been a good day so far, thank you. I am ready to get started.".to_string()
}

fn follow_up_reply(profile: &UserProfile, prior_response: Option<&str>) -> String {
    let prior_topic = prior_response
        .map(|prior| TopicSummary::new(prior).short_phrase())
        .unwrap_or_else(|| "the previous point".to_string());
    format!(
        "The useful next angle is {prior_topic}: {}",
        follow_up_focus(profile.tone)
    )
}

fn follow_up_focus(tone: ResponseTone) -> &'static str {
    match tone {
        ResponseTone::Formal => {
            "state the concern precisely, assign clear ownership, and confirm the measurable next step."
        }
        ResponseTone::Casual => {
            "keep it simple, name what changed, and agree on the next thing to try."
        }
        ResponseTone::Technical => {
            "clarify the implementation trade-off, validation signal, and failure mode to watch."
        }
        ResponseTone::Executive => {
            "connect the trade-off to business risk, priority, and the decision that needs alignment."
        }
        ResponseTone::Balanced => {
            "clarify the trade-off, define the success signal, and decide what needs action next."
        }
    }
}

fn closing_question_reply(turn: &ConversationTurn) -> String {
    if turn.text.to_lowercase().contains("questions for us") {
        return "Yes. I would ask how the team defines success for this role, what the first priority would be, and where I could create the most useful impact early."
            .to_string();
    }
    "One thing I would share that we have not covered is how I work: I keep communication clear, surface risks early, and follow through on measurable outcomes."
        .to_string()
}

fn roleplay_reply(turn: &ConversationTurn) -> String {
    let phrase = TopicSummary::new(&turn.text).short_phrase();
    format!(
        "I would start by acknowledging {phrase} calmly and making the other person feel heard. Then I would ask one or two clarifying questions, restate the impact in plain language, and propose a concrete next step. The goal is to lower tension, show ownership, and create a follow-up path that is specific enough for the customer or stakeholder to trust."
    )
}

fn is_roleplay_turn(turn: &ConversationTurn) -> bool {
    if turn.question_category == QuestionCategory::Roleplay {
        return true;
    }
    let lowered = turn.text.to_lowercase();
    lowered.contains("pretend")
        || lowered.contains("role-play")
        || lowered.contains("unhappy customer")
        || lowered.contains("customer who")
}

fn is_closing_question(text: &str) -> bool {
    let lowered = text.to_lowercase();
    lowered.contains("questions for us")
        || lowered.contains("anything else")
        || lowered.contains("haven't covered")
        || lowered.contains("have not covered")
}

// ─────────────────────────────────────────────
// MARK: - Substantive answer plan
// ─────────────────────────────────────────────

fn plan_sections(turn: &ConversationTurn, profile: &UserProfile) -> Vec<String> {
    let topic = TopicSummary::new(&turn.text);
    let phrase = topic.short_phrase();
    let group = meeting_group(profile.meeting_type);

    let mut sections = vec![opening(group, &phrase)];
    if let Some(tone_frame) = tone_frame(profile.tone) {
        sections.push(tone_frame.to_string());
    }
    sections.push(approach(turn.question_category).to_string());
    sections.extend(depth_sections(profile, &phrase));
    sections.push(closing(group, &phrase));
    sections
}

fn opening(group: MeetingGroup, phrase: &str) -> String {
    match group {
        MeetingGroup::ClientCall => format!(
            "For your situation around {phrase}, the priority is a practical answer that reduces risk and makes the next step clear."
        ),
        MeetingGroup::Presentation => format!(
            "For {phrase}, I would structure the answer as a clear narrative: context, decision, trade-off, and measurable result."
        ),
        MeetingGroup::Brainstorming => format!(
            "For {phrase}, I would open with a few options instead of locking onto one answer too early."
        ),
        MeetingGroup::Casual => format!("For {phrase}, I would keep it simple and practical."),
        MeetingGroup::Meeting => {
            format!("For {phrase}, I would focus on the decision, owner, and success signal.")
        }
        MeetingGroup::Interview | MeetingGroup::Unknown => format!(
            "For {phrase}, I would answer with a specific example, the decision I made, and the result."
        ),
    }
}

fn approach(category: QuestionCategory) -> &'static str {
    match category {
        QuestionCategory::SystemDesign => {
            "I would clarify scale, traffic patterns, data ownership, reliability targets, and failure modes before choosing the architecture."
        }
        QuestionCategory::Technical => {
            "I would explain the core mechanism, name the trade-offs, and show how I would validate the approach with observable metrics."
        }
        QuestionCategory::Behavioral
        | QuestionCategory::Situational
        | QuestionCategory::Competency
        | QuestionCategory::CultureFit => {
            "I would use a situation-action-result structure, keep the story concrete, and connect the lesson back to the role."
        }
        QuestionCategory::CaseStudy => {
            "I would identify the customer problem, define the constraint, compare two options, and recommend the option with the clearest measurable upside."
        }
        QuestionCategory::Roleplay => {
            "I would stay calm, acknowledge the concern, ask for missing context, and move toward a concrete resolution."
        }
        QuestionCategory::SmallTalk | QuestionCategory::Unknown => {
            "I would keep the answer grounded in the prompt and avoid drifting into a generic response."
        }
    }
}

fn tone_frame(tone: ResponseTone) -> Option<&'static str> {
    match tone {
        ResponseTone::Formal => {
            Some("I would keep the language structured, precise, and focused on accountability.")
        }
        ResponseTone::Casual => {
            Some("I would keep the tone conversational and make the answer feel easy to follow.")
        }
        ResponseTone::Technical => Some(
            "I would include the technical constraint, implementation trade-off, and validation signal.",
        ),
        ResponseTone::Executive => Some(
            "I would connect the example to business impact, risk reduction, and prioritization.",
        ),
        ResponseTone::Balanced => None,
    }
}

fn depth_sections(profile: &UserProfile, phrase: &str) -> Vec<String> {
    let mut sections = vec![format!(
        "In a {} context, I would make the reasoning explicit: what I optimized for, what I intentionally deferred, and how I kept teammates aligned while the work moved forward.",
        profile.role
    )];

    if includes_execution_depth(profile) {
        sections.push(format!(
            "At the execution level, I would break the work into a small validation step, a clear delivery plan, and a feedback loop. For {phrase}, that means tracking quality signals such as reliability, response time, adoption, defects, or stakeholder confidence instead of relying only on opinion."
        ));
    }
    if includes_strategic_depth(profile) {
        sections.push(
            "At a more senior level, I would also look at second-order effects: operational load, cost, maintainability, handoff risk, and whether the decision still works as usage grows. I would document the trade-off, align the decision makers, and revisit the outcome with data after release."
                .to_string(),
        );
    }

    sections
}

fn includes_execution_depth(profile: &UserProfile) -> bool {
    if meeting_group(profile.meeting_type) == MeetingGroup::Presentation {
        return true;
    }
    if profile.experience_level == "Junior" {
        return false;
    }
    profile.length != ResponseLength::Concise
}

fn includes_strategic_depth(profile: &UserProfile) -> bool {
    profile.length == ResponseLength::Comprehensive
        || profile.experience_level == "Senior"
        || meeting_group(profile.meeting_type) == MeetingGroup::Presentation
}

fn closing(group: MeetingGroup, phrase: &str) -> String {
    match group {
        MeetingGroup::Brainstorming => {
            "A good next question would be: which option gives us the fastest learning with the least irreversible risk?"
                .to_string()
        }
        MeetingGroup::ClientCall => {
            "That gives the client a clear path: confirm the priority, choose the smallest reliable next step, and agree on how success will be measured."
                .to_string()
        }
        MeetingGroup::Casual => "That is the practical version I would start with.".to_string(),
        _ => format!("That keeps the answer specific, measurable, and tied back to {phrase}."),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::models::SpeakerLabel;

    fn turn(text: &str, intent: UtteranceIntent, category: QuestionCategory) -> ConversationTurn {
        let mut t = ConversationTurn::new(SpeakerLabel::Interviewer, text.to_string(), 1.0);
        t.utterance_intent = intent;
        t.question_category = category;
        t
    }

    #[test]
    fn substantive_answer_mentions_topic_and_structure() {
        let answer = build_fallback_answer(
            turn(
                "Tell me about your migration strategy for legacy databases",
                UtteranceIntent::Question,
                QuestionCategory::Technical,
            ),
            UserProfile::default(),
            None,
        );
        assert!(answer.contains("migration"));
        assert!(answer.contains("trade-offs"));
        assert!(answer.contains("specific example")); // interview opening
    }

    #[test]
    fn small_talk_weather_variant() {
        let answer = build_fallback_answer(
            turn(
                "How is the weather over there today?",
                UtteranceIntent::Question,
                QuestionCategory::SmallTalk,
            ),
            UserProfile::default(),
            None,
        );
        assert!(answer.contains("weather has been nice"));
    }

    #[test]
    fn acknowledgement_uses_prior_topic() {
        let answer = build_fallback_answer(
            turn("Okay, that makes sense", UtteranceIntent::Acknowledgement, QuestionCategory::Unknown),
            UserProfile::default(),
            Some("We discussed the deployment rollback process".to_string()),
        );
        assert!(answer.contains("deployment rollback process"));
    }

    #[test]
    fn reflective_follow_up_references_prior_response() {
        let answer = build_fallback_answer(
            turn(
                "Could you elaborate on that a little more?",
                UtteranceIntent::Question,
                QuestionCategory::Unknown,
            ),
            UserProfile::default(),
            Some("The caching layer reduced latency by forty percent".to_string()),
        );
        assert!(answer.contains("caching layer"));
    }

    #[test]
    fn closing_question_variant() {
        let answer = build_fallback_answer(
            turn(
                "Do you have any questions for us before we wrap?",
                UtteranceIntent::Question,
                QuestionCategory::Unknown,
            ),
            UserProfile::default(),
            None,
        );
        assert!(answer.contains("defines success"));
    }

    #[test]
    fn roleplay_detection_by_phrase() {
        let answer = build_fallback_answer(
            turn(
                "Pretend I am an unhappy customer complaining about billing",
                UtteranceIntent::Question,
                QuestionCategory::Unknown,
            ),
            UserProfile::default(),
            None,
        );
        assert!(answer.contains("feel heard"));
    }

    #[test]
    fn senior_comprehensive_gets_strategic_depth() {
        let mut profile = UserProfile::default();
        profile.experience_level = "Senior".to_string();
        profile.length = ResponseLength::Comprehensive;
        let answer = build_fallback_answer(
            turn(
                "How would you scale the ingestion pipeline for peak traffic?",
                UtteranceIntent::Question,
                QuestionCategory::SystemDesign,
            ),
            profile,
            None,
        );
        assert!(answer.contains("second-order effects"));
    }

    #[test]
    fn junior_concise_skips_execution_depth() {
        let mut profile = UserProfile::default();
        profile.experience_level = "Junior".to_string();
        profile.length = ResponseLength::Concise;
        let answer = build_fallback_answer(
            turn(
                "How would you scale the ingestion pipeline for peak traffic?",
                UtteranceIntent::Question,
                QuestionCategory::SystemDesign,
            ),
            profile,
            None,
        );
        assert!(!answer.contains("At the execution level"));
        assert!(!answer.contains("second-order effects"));
    }
}
