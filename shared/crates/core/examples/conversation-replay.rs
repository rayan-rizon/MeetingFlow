//! Deterministic context replay and local timing. No provider calls or API keys.
use meeting_flow_core::{
    ContextManager, ConversationTurn, SpeakerLabel, UserProfile, UtteranceIntent,
};
use serde::Deserialize;
use std::time::Instant;

#[derive(Deserialize)]
struct Scenario {
    name: String,
    language: String,
    constraint: String,
    detail: String,
    question: String,
}

#[derive(Clone, Copy, Debug)]
enum QuestionPosition {
    BeforeScenario,
    AfterScenario,
}

fn replay(case: &Scenario, position: QuestionPosition) -> (bool, usize) {
    let manager = ContextManager::new();
    let mut history = Vec::new();
    if matches!(position, QuestionPosition::BeforeScenario) {
        let mut request =
            ConversationTurn::new(SpeakerLabel::Interviewer, case.question.clone(), 0.95);
        request.timestamp_ms = -1_000;
        request.utterance_intent = UtteranceIntent::Question;
        manager.observe_turn(request);
    }
    for index in 0..32 {
        let text = if index == 0 {
            case.constraint.clone()
        } else {
            format!("{} ({index})", case.detail)
        };
        let mut turn = ConversationTurn::new(SpeakerLabel::Interviewer, text, 0.95);
        turn.timestamp_ms = index * 1_000;
        turn.detected_language = case.language.clone();
        manager.observe_turn(turn.clone());
        history.push(turn);
    }
    manager.set_history_snapshot(history.into_iter().skip(12).collect(), None);
    let (text, intent) = match position {
        QuestionPosition::BeforeScenario => (case.detail.clone(), UtteranceIntent::Statement),
        QuestionPosition::AfterScenario => (case.question.clone(), UtteranceIntent::Question),
    };
    let mut question = ConversationTurn::new(SpeakerLabel::Interviewer, text, 0.95);
    question.timestamp_ms = 40_000;
    question.detected_language = case.language.clone();
    question.utterance_intent = intent;
    let prompt =
        manager.build_prompt_for_turn(question, &UserProfile::default(), vec![], String::new());
    (
        prompt.contains(&case.constraint) && prompt.contains(&case.question),
        prompt.len().div_ceil(4),
    )
}

fn main() {
    let cases: Vec<Scenario> = serde_json::from_str(include_str!(
        "../../../test-fixtures/conversation-context.json"
    ))
    .unwrap();
    let mut results = Vec::new();
    for case in cases {
        for position in [
            QuestionPosition::BeforeScenario,
            QuestionPosition::AfterScenario,
        ] {
            let mut times = Vec::new();
            let mut tokens = 0;
            for _ in 0..25 {
                let start = Instant::now();
                let (retained, estimate) = replay(&case, position);
                assert!(retained, "lost constraint in {}", case.name);
                tokens = estimate;
                times.push(start.elapsed().as_secs_f64() * 1_000.0);
            }
            times.sort_by(f64::total_cmp);
            results.push(
            serde_json::json!({"case": case.name, "question_position": format!("{position:?}"), "constraint_retained": true,
            "local_replay_p50_ms": times[12], "local_replay_p95_ms": times[23],
            "prompt_utf8_bytes_div_4": tokens}),
        );
        }
    }
    println!(
        "{}",
        serde_json::to_string_pretty(&serde_json::json!({
        "mode": "offline; local assembly only, not STT or model accuracy/latency",
        "iterations_per_case":25, "results":results}))
        .unwrap()
    );
}
