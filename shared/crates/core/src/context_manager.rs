use crate::config::AppConfig;
use crate::models::{ConversationTurn, QuestionCategory, SpeakerLabel, UserProfile};
use crate::question_classifier::classify_question;

use std::sync::Mutex;

// ─────────────────────────────────────────────
// MARK: - ContextManager
// ─────────────────────────────────────────────

/// Manages conversation history and builds context-aware prompts for Gemini.
/// Uses `Mutex<Vec>` for interior mutability — UniFFI requires `&self`.
#[derive(uniffi::Object)]
pub struct ContextManager {
    history: Mutex<Vec<ConversationTurn>>,
    summary: Mutex<String>,
    max_context_tokens: i32,
    #[allow(dead_code)]
    max_history_turns: usize,
}

#[uniffi::export]
impl ContextManager {
    /// Create a new ContextManager with default configuration.
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self {
            history: Mutex::new(Vec::new()),
            summary: Mutex::new(String::new()),
            max_context_tokens: AppConfig::MAX_CONTEXT_TOKENS,
            max_history_turns: AppConfig::MAX_HISTORY_TURNS,
        }
    }

    /// Add a conversation turn to the history.
    pub fn add_turn(&self, turn: ConversationTurn) {
        let dropped_turns = {
            let mut history = self.history.lock().expect("history lock poisoned");
            history.push(turn);

            let max = self.max_history_turns;
            if history.len() > max {
                let excess = history.len() - max;
                history.drain(..excess).collect::<Vec<_>>()
            } else {
                Vec::new()
            }
        };

        if !dropped_turns.is_empty() {
            let next_summary = summarize_turns(&dropped_turns);
            if !next_summary.is_empty() {
                let mut summary = self.summary.lock().expect("summary lock poisoned");
                *summary = merge_summary_segments(&[summary.clone(), next_summary]);
            }
        }
    }

    /// Build a complete prompt including system instructions, conversation
    /// history, and the current question.
    pub fn build_prompt(&self, question: &str, profile: &UserProfile) -> String {
        let system_prompt = build_system_prompt(profile);
        let history_text = self.format_history();
        let category = classify_question(question);

        let mut prompt = system_prompt;

        if !history_text.is_empty() {
            prompt.push_str("\n\n--- Conversation So Far ---\n");
            prompt.push_str(&history_text);
        }

        prompt.push_str(&format!("\n\n--- Current Question ({}) ---\n", category.display_name()));
        prompt.push_str(&format!("Interviewer: {}\n", question));
        prompt.push_str("\nProvide your answer:");

        prompt
    }

    /// Classify a question into a category.
    pub fn classify(&self, text: &str) -> QuestionCategory {
        classify_question(text)
    }

    /// Get the current number of turns in history.
    pub fn turn_count(&self) -> i32 {
        self.history.lock().expect("history lock poisoned").len() as i32
    }

    /// Clear all conversation history (new session).
    pub fn clear_history(&self) {
        self.history.lock().expect("history lock poisoned").clear();
        self.summary.lock().expect("summary lock poisoned").clear();
    }

    /// Get the last N turns as a snapshot (for platform UI display).
    pub fn recent_turns(&self, n: i32) -> Vec<ConversationTurn> {
        let history = self.history.lock().expect("history lock poisoned");
        let start = if history.len() as i32 > n { history.len() - n as usize } else { 0 };
        history[start..].to_vec()
    }

    /// Get a summary of the conversation history for when it gets too long.
    pub fn summarize_history(&self) -> String {
        let history = self.history.lock().expect("history lock poisoned");
        if history.is_empty() {
            let summary = self.summary.lock().expect("summary lock poisoned");
            return summary.clone();
        }

        let total_turns = history.len();
        let interviewer_turns = history
            .iter()
            .filter(|t| matches!(t.speaker, SpeakerLabel::Interviewer))
            .count();
        let candidate_turns = history
            .iter()
            .filter(|t| matches!(t.speaker, SpeakerLabel::Candidate))
            .count();
        let topics = extract_topics_from(&history);

        let live_summary = format!(
            "Conversation summary: {} total turns ({} interviewer, {} candidate). Topics covered: {}",
            total_turns, interviewer_turns, candidate_turns, topics
        );

        let summary = self.summary.lock().expect("summary lock poisoned");
        if summary.is_empty() {
            live_summary
        } else {
            merge_summary_segments(&[summary.clone(), live_summary])
        }
    }
}

impl ContextManager {
    /// Format the conversation history for inclusion in a prompt.
    fn format_history(&self) -> String {
        let history = self.history.lock().expect("history lock poisoned");
        let summary = self.summary.lock().expect("summary lock poisoned").clone();
        let mut token_budget = self.max_context_tokens;
        let mut lines = Vec::new();
        let mut summary_text = String::new();

        if !summary.is_empty() {
            summary_text = format!("Earlier summary: {}", summary);
            let summary_tokens = estimate_tokens(&summary_text);
            token_budget = (token_budget - summary_tokens).max(0);
        }

        // Build from most recent turns, respecting token budget
        for turn in history.iter().rev() {
            if !turn.is_usable() {
                continue;
            }
            let line = turn.prompt_representation();
            let tokens = turn.estimated_tokens() as i32;
            if token_budget - tokens < 0 {
                break;
            }
            token_budget -= tokens;
            lines.push(line);
        }

        lines.reverse();
        if summary_text.is_empty() {
            lines.join("\n")
        } else if lines.is_empty() {
            summary_text
        } else {
            format!("{}\n{}", summary_text, lines.join("\n"))
        }
    }
}

/// Extract topic keywords from the conversation for the summary.
fn extract_topics_from(history: &[ConversationTurn]) -> String {
    let mut categories = std::collections::HashSet::new();
    for turn in history {
        if matches!(turn.speaker, SpeakerLabel::Interviewer) {
            let cat = classify_question(&turn.text);
            if !matches!(cat, QuestionCategory::Unknown) {
                categories.insert(cat.display_name());
            }
        }
    }

    if categories.is_empty() {
        "general interview topics".to_string()
    } else {
        categories.into_iter().collect::<Vec<_>>().join(", ")
    }
}


// ─────────────────────────────────────────────
// MARK: - System Prompt Builder
// ─────────────────────────────────────────────

/// Build the system prompt based on user profile settings.
pub fn build_system_prompt(profile: &UserProfile) -> String {
    let tone_instruction = match profile.tone {
        crate::models::ResponseTone::Formal => "Use a formal, professional tone.",
        crate::models::ResponseTone::Casual => "Use a friendly, conversational tone.",
        crate::models::ResponseTone::Technical => "Use highly technical language with precise terminology.",
        crate::models::ResponseTone::Executive => "Use strategic, executive-level language.",
        crate::models::ResponseTone::Balanced => "Use a balanced, professional yet approachable tone.",
    };

    let length_instruction = match profile.length {
        crate::models::ResponseLength::Concise => "Keep answers concise: 2-3 sentences maximum.",
        crate::models::ResponseLength::Detailed => "Provide detailed answers: 3-5 sentences with supporting evidence.",
        crate::models::ResponseLength::Comprehensive => "Give comprehensive answers with examples, evidence, and structure.",
    };

    let format_instruction = if profile.use_bullet_points {
        "Use bullet points for structured responses when appropriate."
    } else {
        "Use paragraph format rather than bullet points."
    };

    let language_instruction = if profile.simple_language {
        "Use simple, clear language avoiding jargon."
    } else {
        "Use industry-appropriate vocabulary."
    };

    let mut prompt = format!(
        "You are an expert {} interview coach helping a {} {} in the {} industry.\n\
         {}\n{}\n{}\n{}\n\
         Format: [Direct answer] → [Supporting evidence/STAR story] → [Conclusion]\n\
         Answer as if you ARE the candidate — speak in first person.",
        profile.meeting_type.display_name().to_lowercase(),
        profile.experience_level,
        profile.role,
        profile.industry,
        tone_instruction,
        length_instruction,
        format_instruction,
        language_instruction,
    );

    if !profile.company_name.is_empty() {
        prompt.push_str(&format!(
            "\nCompany: {}",
            trim_text(&profile.company_name, AppConfig::PROMPT_COMPANY_NAME_MAX_CHARACTERS)
        ));
    }
    if !profile.job_description.is_empty() {
        prompt.push_str(&format!(
            "\nJob Description: {}",
            trim_text(
                &profile.job_description,
                AppConfig::PROMPT_JOB_DESCRIPTION_MAX_CHARACTERS,
            )
        ));
    }
    if !profile.extra_context.is_empty() {
        prompt.push_str(&format!(
            "\nAdditional Context: {}",
            trim_text(&profile.extra_context, AppConfig::PROMPT_EXTRA_CONTEXT_MAX_CHARACTERS)
        ));
    }

    prompt
}

fn trim_text(text: &str, limit: usize) -> String {
    let flattened = text
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if flattened.chars().count() <= limit {
        flattened
    } else {
        flattened.chars().take(limit).collect::<String>() + "..."
    }
}

fn summarize_turns(turns: &[ConversationTurn]) -> String {
    if turns.is_empty() {
        return String::new();
    }

    let categories = turns
        .iter()
        .filter(|turn| matches!(turn.speaker, SpeakerLabel::Interviewer))
        .map(|turn| turn.question_category.display_name())
        .filter(|value| *value != QuestionCategory::Unknown.display_name())
        .collect::<Vec<_>>();

    let interviewer_prompts = turns
        .iter()
        .filter(|turn| matches!(turn.speaker, SpeakerLabel::Interviewer))
        .rev()
        .take(3)
        .map(|turn| trim_text(&turn.text, 100))
        .collect::<Vec<_>>();

    let candidate_points = turns
        .iter()
        .filter(|turn| matches!(turn.speaker, SpeakerLabel::Candidate))
        .rev()
        .take(3)
        .map(|turn| trim_text(&turn.text, 100))
        .collect::<Vec<_>>();

    let mut segments = Vec::new();
    if !categories.is_empty() {
        let mut seen = Vec::new();
        for category in categories {
            if !seen.contains(&category) {
                seen.push(category);
            }
            if seen.len() >= 3 {
                break;
            }
        }
        segments.push(format!("Earlier topics: {}.", seen.join(", ")));
    }

    if !interviewer_prompts.is_empty() {
        let prompts = interviewer_prompts.into_iter().rev().collect::<Vec<_>>();
        segments.push(format!("Asked before: {}.", prompts.join(" | ")));
    }

    if !candidate_points.is_empty() {
        let answers = candidate_points.into_iter().rev().collect::<Vec<_>>();
        segments.push(format!("I already covered: {}.", answers.join(" | ")));
    }

    merge_summary_segments(&segments)
}

fn merge_summary_segments(segments: &[String]) -> String {
    segments
        .iter()
        .flat_map(|segment| segment.lines())
        .map(|line| line.trim().to_string())
        .filter(|line| !line.is_empty())
        .rev()
        .take(AppConfig::HISTORY_SUMMARY_MAX_ITEMS)
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .collect::<Vec<_>>()
        .join("\n")
}

fn estimate_tokens(text: &str) -> i32 {
    ((text.chars().count() as i32) / 4).max(1)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_system_prompt_contains_profile_info() {
        let profile = UserProfile::default();
        let prompt = build_system_prompt(&profile);
        assert!(prompt.contains("Software Engineer"));
        assert!(prompt.contains("Tech"));
        assert!(prompt.contains("Mid-Level"));
    }

    #[test]
    fn test_system_prompt_includes_company() {
        let mut profile = UserProfile::default();
        profile.company_name = "Google".to_string();
        let prompt = build_system_prompt(&profile);
        assert!(prompt.contains("Company: Google"));
    }

    #[test]
    fn test_summary_preserved_when_history_overflows() {
        let manager = ContextManager::new();

        for index in 0..(AppConfig::MAX_HISTORY_TURNS + 4) {
            let speaker = if index % 2 == 0 {
                SpeakerLabel::Interviewer
            } else {
                SpeakerLabel::Candidate
            };
            let mut turn = ConversationTurn::new(
                speaker,
                format!("Turn {} focused on system design trade-offs", index),
                0.95,
            );
            turn.question_category = QuestionCategory::Technical;
            manager.add_turn(turn);
        }

        let summary = manager.summarize_history();
        assert!(summary.contains("Earlier topics: Technical."));
        assert!(summary.contains("Turn 0 focused on system design trade-offs"));
        assert_eq!(manager.turn_count() as usize, AppConfig::MAX_HISTORY_TURNS);
    }
}
