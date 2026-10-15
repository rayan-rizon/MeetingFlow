//! `qa-prompt` — scenario → real production prompt, for the QA harness.
//!
//! The QA harness must grade the model on what the app actually sends it, not
//! on a re-implementation of the prompt. This binary is the seam: it takes a
//! scenario file, drives the same `ContextManager` the app drives, and prints
//! the resolved system instruction, user prompt and sampling policy as JSON.
//!
//! Subcommands (all read JSON on stdin, write JSON on stdout):
//!   build     — [Scenario] -> [BuiltPrompt]
//!   sanitize  — {"texts": [String]} -> {"texts": [String]}  (model-output sanitizer)
//!   validate  — [ValidateRequest] -> [ValidateResult]       (response quality validator)
//!
//! Used by `scripts/qa-eval/run.mjs`.

use std::io::{self, Read, Write};

use meeting_flow_core::context_manager::{build_system_prompt, ContextManager};
use meeting_flow_core::models::{
    ConversationTurn, MeetingType, QuestionCategory, ResponseLength, ResponseTone, SpeakerLabel,
    UserProfile, UtteranceIntent,
};
use meeting_flow_core::question_classifier::{classify_intent, classify_question};
use meeting_flow_core::response_quality::{
    validate_response_quality, ResponseBand, ResponseQualityScore,
};
use meeting_flow_core::response_sanitizer::sanitize_response_output;
use meeting_flow_core::response_text_processor::finalize_response_text;
use meeting_flow_core::resolve_adaptive_policy;
use serde::{Deserialize, Serialize};
use serde_json::Value;

// ─────────────────────────────────────────────
// MARK: - Scenario schema (authored by hand in scripts/qa-eval/suites)
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Scenario {
    id: String,
    #[serde(default)]
    criterion: String,
    #[serde(default)]
    title: String,
    #[serde(default)]
    profile: ProfileSpec,
    #[serde(default)]
    history: Vec<TurnSpec>,
    /// Pre-existing rolled-up summary, as the platform would supply it.
    #[serde(default)]
    summary: Option<String>,
    #[serde(default)]
    pinned: Vec<TurnSpec>,
    #[serde(default)]
    screen_context: String,
    turn: TurnSpec,
    /// "ingest" (default) runs history through `add_turn`, exercising the
    /// cross-speaker dedup/re-attribution rules. "snapshot" installs it
    /// verbatim, as the platform's own history manager does.
    #[serde(default)]
    history_mode: Option<String>,
    /// Everything the graders need. Opaque here, echoed back untouched.
    #[serde(default)]
    expect: Value,
    #[serde(default)]
    judge: Value,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct ProfileSpec {
    #[serde(default)]
    meeting_type: Option<String>,
    #[serde(default)]
    tone: Option<String>,
    #[serde(default)]
    length: Option<String>,
    #[serde(default)]
    role: Option<String>,
    #[serde(default)]
    industry: Option<String>,
    #[serde(default)]
    experience_level: Option<String>,
    #[serde(default)]
    company_name: Option<String>,
    #[serde(default)]
    use_bullet_points: Option<bool>,
    #[serde(default)]
    simple_language: Option<bool>,
    #[serde(default)]
    extra_context: Option<String>,
    #[serde(default)]
    resume_text: Option<String>,
    #[serde(default)]
    job_description: Option<String>,
    #[serde(default)]
    interview_language: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct TurnSpec {
    speaker: String,
    text: String,
    /// Absolute turn timestamp. Defaults to index * 5000 ms, which keeps turns
    /// outside the 3s cross-speaker dedup window unless a scenario wants them
    /// inside it.
    #[serde(default)]
    at_ms: Option<i64>,
    #[serde(default)]
    confidence: Option<f32>,
    #[serde(default)]
    language: Option<String>,
    /// Omit to let the core classifier decide, as the app does.
    #[serde(default)]
    category: Option<String>,
    #[serde(default)]
    intent: Option<String>,
}

// ─────────────────────────────────────────────
// MARK: - Output schema
// ─────────────────────────────────────────────

#[derive(Debug, Serialize)]
struct BuiltPrompt {
    id: String,
    criterion: String,
    title: String,
    system: String,
    user: String,
    policy: PolicyOut,
    /// History as the context manager holds it after ingestion — a turn missing
    /// here was dropped or re-attributed by the dedup rules.
    history_after: Vec<TurnOut>,
    turn_classified: TurnOut,
    expect: Value,
    judge: Value,
    /// The scenario itself, so the finalize step can rebuild profile and turn.
    scenario: Scenario,
}

#[derive(Debug, Serialize)]
struct PolicyOut {
    band: String,
    min_words: u32,
    max_words: u32,
    min_sentences: u32,
    max_sentences: u32,
    max_output_tokens: u32,
    top_p: f64,
    top_k: u32,
    prefers_bullets: bool,
    is_brief: bool,
    utterance_intent: String,
}

#[derive(Debug, Serialize)]
struct TurnOut {
    speaker: String,
    text: String,
    at_ms: i64,
    category: String,
    intent: String,
}

// ─────────────────────────────────────────────
// MARK: - Lenient enum parsing
// ─────────────────────────────────────────────

/// "Business Meeting", "business_meeting" and "businessMeeting" all mean the
/// same thing to a scenario author, so normalise before matching.
fn key(raw: &str) -> String {
    raw.chars()
        .filter(|c| c.is_alphanumeric())
        .flat_map(|c| c.to_lowercase())
        .collect()
}

fn parse_speaker(raw: &str) -> SpeakerLabel {
    match key(raw).as_str() {
        "interviewer" | "them" | "other" | "speaker" | "colleague" | "client" => {
            SpeakerLabel::Interviewer
        }
        "candidate" | "you" | "user" | "me" => SpeakerLabel::Candidate,
        "ai" | "assistant" => SpeakerLabel::Ai,
        _ => SpeakerLabel::Unknown,
    }
}

fn parse_meeting_type(raw: &str) -> MeetingType {
    match key(raw).as_str() {
        "interview" => MeetingType::Interview,
        "businessmeeting" | "meeting" => MeetingType::BusinessMeeting,
        "teamsync" | "standup" => MeetingType::TeamSync,
        "oneonone" | "1on1" => MeetingType::OneOnOne,
        "projectplanning" | "planning" => MeetingType::ProjectPlanning,
        "salescall" | "sales" => MeetingType::SalesCall,
        "customersupport" | "support" | "clientcall" => MeetingType::CustomerSupport,
        "presentation" => MeetingType::Presentation,
        "training" => MeetingType::Training,
        "casual" => MeetingType::Casual,
        "networking" => MeetingType::Networking,
        "brainstorming" | "brainstorm" => MeetingType::Brainstorming,
        _ => MeetingType::Unknown,
    }
}

fn parse_tone(raw: &str) -> ResponseTone {
    match key(raw).as_str() {
        "formal" => ResponseTone::Formal,
        "casual" => ResponseTone::Casual,
        "technical" => ResponseTone::Technical,
        "executive" => ResponseTone::Executive,
        _ => ResponseTone::Balanced,
    }
}

fn parse_length(raw: &str) -> ResponseLength {
    match key(raw).as_str() {
        "concise" => ResponseLength::Concise,
        "comprehensive" => ResponseLength::Comprehensive,
        _ => ResponseLength::Detailed,
    }
}

fn parse_category(raw: &str) -> QuestionCategory {
    match key(raw).as_str() {
        "behavioral" => QuestionCategory::Behavioral,
        "technical" => QuestionCategory::Technical,
        "situational" => QuestionCategory::Situational,
        "competency" => QuestionCategory::Competency,
        "roleplay" => QuestionCategory::Roleplay,
        "smalltalk" => QuestionCategory::SmallTalk,
        "systemdesign" => QuestionCategory::SystemDesign,
        "casestudy" => QuestionCategory::CaseStudy,
        "culturefit" => QuestionCategory::CultureFit,
        _ => QuestionCategory::Unknown,
    }
}

fn parse_intent(raw: &str) -> UtteranceIntent {
    match key(raw).as_str() {
        "question" => UtteranceIntent::Question,
        "checkin" => UtteranceIntent::CheckIn,
        "acknowledgement" | "acknowledgment" => UtteranceIntent::Acknowledgement,
        "instruction" => UtteranceIntent::Instruction,
        "scheduling" => UtteranceIntent::Scheduling,
        "statement" => UtteranceIntent::Statement,
        "filler" => UtteranceIntent::Filler,
        _ => UtteranceIntent::Unknown,
    }
}

fn parse_band(raw: &str) -> ResponseBand {
    match key(raw).as_str() {
        "micro" => ResponseBand::Micro,
        "short" => ResponseBand::Short,
        "expanded" => ResponseBand::Expanded,
        _ => ResponseBand::Standard,
    }
}

// ─────────────────────────────────────────────
// MARK: - Scenario → core types
// ─────────────────────────────────────────────

fn build_profile(spec: &ProfileSpec) -> UserProfile {
    let mut profile = UserProfile::default();
    if let Some(v) = &spec.meeting_type {
        profile.meeting_type = parse_meeting_type(v);
    }
    if let Some(v) = &spec.tone {
        profile.tone = parse_tone(v);
    }
    if let Some(v) = &spec.length {
        profile.length = parse_length(v);
    }
    if let Some(v) = &spec.role {
        profile.role = v.clone();
    }
    if let Some(v) = &spec.industry {
        profile.industry = v.clone();
    }
    if let Some(v) = &spec.experience_level {
        profile.experience_level = v.clone();
    }
    if let Some(v) = &spec.company_name {
        profile.company_name = v.clone();
    }
    if let Some(v) = spec.use_bullet_points {
        profile.use_bullet_points = v;
    }
    if let Some(v) = spec.simple_language {
        profile.simple_language = v;
    }
    if let Some(v) = &spec.extra_context {
        profile.extra_context = v.clone();
    }
    if let Some(v) = &spec.resume_text {
        profile.resume_text = v.clone();
    }
    if let Some(v) = &spec.job_description {
        profile.job_description = v.clone();
    }
    if let Some(v) = &spec.interview_language {
        profile.interview_language = v.clone();
    }
    profile
}

fn build_turn(spec: &TurnSpec, index: usize) -> ConversationTurn {
    let speaker = parse_speaker(&spec.speaker);
    // An unclassified turn is what the app has before its own classifier runs,
    // so default to the core classifier rather than to Unknown.
    let category = match &spec.category {
        Some(v) => parse_category(v),
        None => classify_question(&spec.text),
    };
    let intent = match &spec.intent {
        Some(v) => parse_intent(v),
        None => classify_intent(&spec.text, category),
    };
    ConversationTurn {
        id: format!("qa-turn-{index}"),
        speaker,
        text: spec.text.clone(),
        timestamp_ms: spec.at_ms.unwrap_or((index as i64) * 5_000),
        confidence: spec.confidence.unwrap_or(0.95),
        detected_language: spec.language.clone().unwrap_or_else(|| "en".to_string()),
        question_category: category,
        utterance_intent: intent,
    }
}

fn turn_out(turn: &ConversationTurn) -> TurnOut {
    TurnOut {
        speaker: turn.speaker.serialized_value().to_string(),
        text: turn.text.clone(),
        at_ms: turn.timestamp_ms,
        category: turn.question_category.serialized_value().to_string(),
        intent: turn.utterance_intent.serialized_value().to_string(),
    }
}

fn band_name(band: ResponseBand) -> &'static str {
    match band {
        ResponseBand::Micro => "micro",
        ResponseBand::Short => "short",
        ResponseBand::Standard => "standard",
        ResponseBand::Expanded => "expanded",
    }
}

fn build_one(scenario: &Scenario) -> BuiltPrompt {
    let profile = build_profile(&scenario.profile);
    let manager = ContextManager::new();

    let history: Vec<ConversationTurn> = scenario
        .history
        .iter()
        .enumerate()
        .map(|(i, spec)| build_turn(spec, i))
        .collect();

    let snapshot_mode = scenario.history_mode.as_deref() == Some("snapshot");
    if snapshot_mode {
        manager.set_history_snapshot(history.clone(), scenario.summary.clone());
    } else {
        for turn in &history {
            manager.add_turn(turn.clone());
        }
        if scenario.summary.is_some() {
            // `add_turn` only rolls a summary up on prune; a scenario that
            // supplies one wants it present regardless.
            manager.set_history_snapshot(
                manager.recent_turns(i32::MAX),
                scenario.summary.clone(),
            );
        }
    }

    let live_turn = build_turn(&scenario.turn, scenario.history.len());

    // ResponseManager calls `context.addTurn(turn)` and *then*
    // `generateResponse(for: turn)`, so by the time the prompt is built the live
    // turn is already the last element of history. Several prompt branches
    // (notably the follow-up anchor, which searches `history[..len-1]`) depend
    // on that, so the harness must reproduce the same ordering.
    if snapshot_mode {
        let mut with_live = manager.recent_turns(i32::MAX);
        with_live.push(live_turn.clone());
        manager.set_history_snapshot(with_live, scenario.summary.clone());
    } else {
        manager.add_turn(live_turn.clone());
    }

    let history_after = manager.recent_turns(i32::MAX);
    let pinned: Vec<ConversationTurn> = scenario
        .pinned
        .iter()
        .enumerate()
        .map(|(i, spec)| build_turn(spec, 10_000 + i))
        .collect();

    let policy = resolve_adaptive_policy(
        live_turn.clone(),
        profile.clone(),
        live_turn.detected_language.clone(),
    );

    let user = manager.build_prompt_for_turn(
        live_turn.clone(),
        &profile,
        pinned,
        scenario.screen_context.clone(),
    );

    BuiltPrompt {
        id: scenario.id.clone(),
        criterion: scenario.criterion.clone(),
        title: scenario.title.clone(),
        system: build_system_prompt(&profile),
        user,
        policy: PolicyOut {
            band: band_name(policy.band).to_string(),
            min_words: policy.min_words,
            max_words: policy.max_words,
            min_sentences: policy.min_sentences,
            max_sentences: policy.max_sentences,
            max_output_tokens: policy.max_output_tokens,
            top_p: policy.top_p,
            top_k: policy.top_k,
            prefers_bullets: policy.prefers_bullets,
            is_brief: policy.is_brief,
            utterance_intent: policy.utterance_intent.serialized_value().to_string(),
        },
        history_after: history_after.iter().map(turn_out).collect(),
        turn_classified: turn_out(&live_turn),
        scenario: scenario.clone(),
        expect: scenario.expect.clone(),
        judge: scenario.judge.clone(),
    }
}

// ─────────────────────────────────────────────
// MARK: - sanitize / validate
// ─────────────────────────────────────────────

#[derive(Debug, Deserialize)]
struct SanitizeRequest {
    texts: Vec<String>,
    /// Optional, parallel to `texts`: run the app's full finalize step (sanitizer
    /// plus the unknown-facts backstop) instead of the sanitizer alone.
    #[serde(default)]
    scenarios: Vec<Scenario>,
}

#[derive(Debug, Serialize)]
struct SanitizeResponse {
    texts: Vec<String>,
}

#[derive(Debug, Deserialize)]
struct ValidateRequest {
    id: String,
    text: String,
    question: String,
    min_words: i32,
    max_words: i32,
    band: String,
    #[serde(default)]
    is_brief: bool,
    #[serde(default)]
    is_role_play: bool,
    #[serde(default)]
    expected_language: Option<String>,
    #[serde(default)]
    detected_response_language: Option<String>,
    #[serde(default)]
    base_confidence: Option<f32>,
}

/// Name every penalty the validator actually charged, so a report can say
/// *why* an answer scored badly rather than only how badly.
fn penalty_names(score: &ResponseQualityScore) -> Vec<String> {
    [
        ("length_adherence", score.length_adherence_penalty),
        ("filler", score.filler_penalty),
        ("placeholder", score.placeholder_penalty),
        ("question_echo", score.question_echo_penalty),
        ("substance", score.substance_penalty),
        ("language_mismatch", score.language_mismatch_penalty),
        ("coherence", score.coherence_penalty),
        ("truncation", score.truncation_penalty),
    ]
    .into_iter()
    .filter(|(_, value)| *value > 0.0)
    .map(|(name, value)| format!("{name}:{value:.2}"))
    .collect()
}

#[derive(Debug, Serialize)]
struct ValidateResult {
    id: String,
    word_count: i32,
    total_penalty: f32,
    adjusted_confidence: f32,
    requires_replacement: bool,
    issues: Vec<String>,
}

fn run_validate(requests: Vec<ValidateRequest>) -> Vec<ValidateResult> {
    requests
        .into_iter()
        .map(|r| {
            let score = validate_response_quality(
                r.text.clone(),
                r.question.clone(),
                r.min_words,
                r.max_words,
                parse_band(&r.band),
                r.is_brief,
                r.is_role_play,
                r.expected_language.clone(),
                r.detected_response_language.clone(),
                r.base_confidence.unwrap_or(1.0),
            );
            let issues = penalty_names(&score);
            ValidateResult {
                id: r.id,
                word_count: r.text.split_whitespace().count() as i32,
                total_penalty: score.total_penalty(),
                adjusted_confidence: score.adjusted_confidence(),
                requires_replacement: score.requires_replacement(),
                issues,
            }
        })
        .collect()
}

// ─────────────────────────────────────────────
// MARK: - main
// ─────────────────────────────────────────────

fn main() {
    let command = std::env::args().nth(1).unwrap_or_else(|| "build".to_string());
    let mut input = String::new();
    io::stdin()
        .read_to_string(&mut input)
        .expect("qa-prompt: failed to read stdin");

    let output = match command.as_str() {
        "build" => {
            let scenarios: Vec<Scenario> =
                serde_json::from_str(&input).expect("qa-prompt: invalid scenario JSON");
            let built: Vec<BuiltPrompt> = scenarios.iter().map(build_one).collect();
            serde_json::to_string_pretty(&built).expect("qa-prompt: serialize failed")
        }
        "sanitize" => {
            let request: SanitizeRequest =
                serde_json::from_str(&input).expect("qa-prompt: invalid sanitize JSON");
            let response = SanitizeResponse {
                texts: request
                    .texts
                    .into_iter()
                    .enumerate()
                    .map(|(i, text)| match request.scenarios.get(i) {
                        Some(sc) => finalize_response_text(
                            text,
                            build_turn(&sc.turn, sc.history.len()),
                            build_profile(&sc.profile),
                            None,
                        ),
                        None => sanitize_response_output(text),
                    })
                    .collect(),
            };
            serde_json::to_string_pretty(&response).expect("qa-prompt: serialize failed")
        }
        "validate" => {
            let requests: Vec<ValidateRequest> =
                serde_json::from_str(&input).expect("qa-prompt: invalid validate JSON");
            serde_json::to_string_pretty(&run_validate(requests))
                .expect("qa-prompt: serialize failed")
        }
        other => {
            eprintln!("qa-prompt: unknown subcommand '{other}' (build | sanitize | validate)");
            std::process::exit(2);
        }
    };

    let mut stdout = io::stdout();
    stdout.write_all(output.as_bytes()).expect("qa-prompt: write failed");
    stdout.write_all(b"\n").expect("qa-prompt: write failed");
}
