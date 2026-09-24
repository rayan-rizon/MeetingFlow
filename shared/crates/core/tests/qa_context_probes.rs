//! Context-layer QA probes.
//!
//! The model can only be as good as the context it is handed. These probes
//! assert the properties the five QA criteria depend on *before* a token is
//! ever spent: that a fact said early in a meeting is still reachable, that a
//! turn is attributed to whoever said it, that the prompt stays inside its
//! stated budget. They are the deterministic half of the QA pass in
//! `scripts/qa-eval` — that half grades the model, this half grades the input.
//!
//! They are opt-in so a known-failing acceptance criterion cannot redden an
//! unrelated CI run:
//!
//!     MEETINGFLOW_QA_PROBES=1 cargo test -p meeting-flow-core --test qa_context_probes -- --nocapture
//!
//! A failure here is a product defect, not a broken test. Each probe names the
//! criterion it stands for and the code that decides it.

use meeting_flow_core::config::AppConfig;
use meeting_flow_core::context_manager::ContextManager;
use meeting_flow_core::models::{
    ConversationTurn, MeetingType, QuestionCategory, SpeakerLabel, UserProfile, UtteranceIntent,
};

fn enabled() -> bool {
    std::env::var("MEETINGFLOW_QA_PROBES").is_ok()
}

macro_rules! probe {
    () => {
        if !enabled() {
            eprintln!("skipped — set MEETINGFLOW_QA_PROBES=1 to run the QA probes");
            return;
        }
    };
}

fn turn(speaker: SpeakerLabel, text: &str, at_ms: i64) -> ConversationTurn {
    ConversationTurn {
        id: format!("probe-{at_ms}"),
        speaker,
        text: text.to_string(),
        timestamp_ms: at_ms,
        confidence: 0.95,
        detected_language: "en".to_string(),
        question_category: QuestionCategory::Unknown,
        utterance_intent: UtteranceIntent::Statement,
    }
}

/// A spoken turn of realistic length — about 45 words, which is what a person
/// actually says in one go. Short synthetic turns hide every budget problem.
fn spoken(index: i64) -> String {
    format!(
        "Item {index}: I went through the numbers again this morning and the picture is roughly \
         what we expected, though the second half is noisier than the first and there are a couple \
         of accounts that skew it, so I would rather we walked through them one at a time before \
         committing to anything."
    )
}

/// Drive a meeting of `turns` turns, opening with a fact worth recalling.
fn meeting_prompt(turns: usize) -> String {
    let manager = ContextManager::new();
    manager.add_turn(turn(
        SpeakerLabel::Interviewer,
        "Opening fact: the Vantage contract is worth $2.4 million and renews on November 30.",
        0,
    ));
    manager.add_turn(turn(
        SpeakerLabel::Candidate,
        "Noted, that is the one we cannot let slip.",
        5_000,
    ));
    for index in 2..turns as i64 {
        let speaker = if index % 2 == 0 {
            SpeakerLabel::Interviewer
        } else {
            SpeakerLabel::Candidate
        };
        manager.add_turn(turn(speaker, &spoken(index), index * 5_000));
    }
    let live = turn(
        SpeakerLabel::Interviewer,
        "What is the Vantage contract worth?",
        turns as i64 * 5_000,
    );
    manager.add_turn(live.clone());
    manager.build_prompt_for_turn(live, &UserProfile::default(), vec![], String::new())
}

fn recent_turn_lines(prompt: &str) -> usize {
    prompt
        .split("=== Conversation History ===")
        .nth(1)
        .unwrap_or("")
        .lines()
        .filter(|line| {
            line.starts_with("Interviewer:")
                || line.starts_with("You:")
                || line.starts_with('[')
        })
        .count()
}

// ─────────────────────────────────────────────
// Criterion: Contextual Memory
// ─────────────────────────────────────────────

fn summary_section(prompt: &str) -> String {
    prompt
        .split("=== Earlier Conversation Summary ===")
        .nth(1)
        .unwrap_or("")
        .split("=== Conversation History ===")
        .next()
        .unwrap_or("")
        .to_string()
}

/// The rolled-up summary is bounded: one facts line plus at most
/// `HISTORY_SUMMARY_MAX_ITEMS` narrative lines, whatever the meeting length.
/// Decided by `context_history::merge_history_summary`.
#[test]
fn summary_stays_bounded_however_long_the_meeting_runs() {
    probe!();
    let short = summary_section(&meeting_prompt(60));
    let long = summary_section(&meeting_prompt(600));

    let narrative_lines = long
        .lines()
        .filter(|l| {
            !l.trim().is_empty()
                && !l.starts_with("Key facts mentioned earlier:")
                && !l.starts_with("Said earlier — ")
        })
        .count();
    assert!(
        narrative_lines <= AppConfig::HISTORY_SUMMARY_MAX_ITEMS,
        "summary carries {narrative_lines} narrative lines; the cap is {}",
        AppConfig::HISTORY_SUMMARY_MAX_ITEMS
    );
    let statement_lines = long.lines().filter(|l| l.starts_with("Said earlier — ")).count();
    assert!(
        statement_lines <= AppConfig::HISTORY_SUMMARY_MAX_STATEMENTS,
        "summary carries {statement_lines} fact sentences; the cap is {}",
        AppConfig::HISTORY_SUMMARY_MAX_STATEMENTS
    );

    // Ten times the meeting must not mean a materially bigger summary.
    assert!(
        long.len() <= short.len() * 2,
        "summary grew from {} to {} chars between a 60-turn and a 600-turn meeting",
        short.len(),
        long.len()
    );
}

/// However long the meeting runs, the model must still be shown what was just
/// said. Decided by `context_history::recent_history_within_budget`.
#[test]
fn recent_turns_survive_a_long_meeting() {
    probe!();
    for turns in [60usize, 200, 300, 600] {
        let prompt = meeting_prompt(turns);
        let recent = recent_turn_lines(&prompt);
        assert!(
            recent >= 4,
            "after {turns} turns the prompt carries only {recent} recent turns \
             ({} chars total) — the unbounded summary has eaten the history budget",
            prompt.len()
        );
    }
}

/// The prompt must stay near its stated context budget, or every turn of a long
/// meeting costs multiples of what it should.
#[test]
fn prompt_stays_inside_its_context_budget() {
    probe!();
    let prompt = meeting_prompt(300);
    let estimated_tokens = prompt.chars().count() / 4;
    assert!(
        estimated_tokens <= AppConfig::MAX_CONTEXT_TOKENS as usize,
        "user prompt is ~{estimated_tokens} tokens against a MAX_CONTEXT_TOKENS of {}",
        AppConfig::MAX_CONTEXT_TOKENS
    );
}

/// A fact from the opening of the meeting stays reachable.
#[test]
fn an_opening_fact_is_still_recallable_late_in_the_meeting() {
    probe!();
    let prompt = meeting_prompt(300);
    assert!(
        prompt.contains("2.4 million") && prompt.contains("November 30"),
        "the opening contract value and renewal date are no longer in the prompt"
    );
    // Present is not enough: "Key facts: Vantage, $2.4 million, November 30"
    // does not say which date is the renewal, and a model told not to guess
    // then declines to answer. The sentence must survive with its meaning.
    assert!(
        prompt
            .lines()
            .any(|l| l.contains("November 30") && l.contains("2.4 million") && l.contains("renew")),
        "the renewal date survives only as a bare token, detached from what it dates"
    );
}

// ─────────────────────────────────────────────
// Criterion: Speaker Attribution
// ─────────────────────────────────────────────

/// Two people can say similar things seconds apart and both mean it. The
/// cross-speaker duplicate rule exists for mic bleed, and must not delete a
/// genuine second speaker. Decided by `context_manager::resolve_incoming_turn`.
#[test]
fn a_genuine_second_speaker_is_not_deduplicated_away() {
    probe!();
    let cases: [(&str, &str, &str, i64); 6] = [
        (
            "disagreement in the same words",
            "I think we should delay the launch.",
            "I don't think we should delay the launch.",
            1_200,
        ),
        (
            "echoing a figure back to confirm it",
            "So the migration budget is one hundred eighty thousand and the cutover is March 14.",
            "Budget one hundred eighty thousand, cutover March 14 — got it.",
            2_000,
        ),
        (
            "clarifying question reusing the speaker's words",
            "We need the security review finished before the Friday deploy.",
            "Before the Friday deploy, or before the security review?",
            1_500,
        ),
        (
            "reply that adds a figure",
            "The error budget is nearly gone this month.",
            "The error budget is at 61%.",
            1_500,
        ),
        (
            "agreement, phrased differently",
            "I think we should delay the launch.",
            "I think we should delay the launch too.",
            2_500,
        ),
        (
            "short agreement outside the tight window",
            "Yeah, exactly.",
            "Yeah, exactly.",
            4_000,
        ),
    ];
    for (name, first, second, gap_ms) in cases {
        let manager = ContextManager::new();
        manager.add_turn(turn(SpeakerLabel::Interviewer, first, 10_000));
        manager.add_turn(turn(SpeakerLabel::Candidate, second, 10_000 + gap_ms));
        let history = manager.recent_turns(i32::MAX);
        assert_eq!(
            history.len(),
            2,
            "{name}: the candidate's turn was dropped as a cross-speaker duplicate — \
             the model never learns they spoke"
        );
    }
}

/// The rule still has to do its job: one utterance captured by both the mic and
/// system audio arrives as near-identical text within a breath of itself, and
/// must not reach the model twice.
#[test]
fn actual_mic_bleed_is_still_collapsed() {
    probe!();
    let manager = ContextManager::new();
    manager.add_turn(turn(
        SpeakerLabel::Interviewer,
        "So what would you say is the biggest risk to the timeline right now?",
        10_000,
    ));
    manager.add_turn(turn(
        SpeakerLabel::Candidate,
        "So what would you say is the biggest risk to the timeline right now",
        10_400,
    ));
    assert_eq!(
        manager.recent_turns(i32::MAX).len(),
        1,
        "the same utterance reached the prompt twice"
    );
}

/// Re-attribution must never move the user's own words to the other speaker.
#[test]
fn the_users_words_are_never_relabelled_as_the_other_speaker() {
    probe!();
    let manager = ContextManager::new();
    manager.add_turn(turn(
        SpeakerLabel::Candidate,
        "I'd rather we shipped the smallest region first and watched it for a day.",
        10_000,
    ));
    manager.add_turn(turn(
        SpeakerLabel::Interviewer,
        "I wouldn't ship the smallest region first — watch it for a day either way.",
        12_000,
    ));
    let history = manager.recent_turns(i32::MAX);
    assert!(
        history.iter().any(|t| t.speaker == SpeakerLabel::Candidate),
        "the candidate turn was re-attributed to the interviewer; history is now {:?}",
        history
            .iter()
            .map(|t| (t.speaker.serialized_value(), t.text.as_str()))
            .collect::<Vec<_>>()
    );
}

// ─────────────────────────────────────────────
// Criterion: Edge & Interruption Handling
// ─────────────────────────────────────────────

/// A bare continuation ("And?") must anchor to the previous substantive answer
/// rather than asking the user what they meant. Decided by
/// `context_user_prompt::brief_continuation_instruction`, which searches
/// `history[..len - 1]` — so it only works if the live turn is already in
/// history, which is the ordering `ResponseManager` uses.
#[test]
fn a_bare_continuation_anchors_to_the_previous_answer() {
    probe!();
    let manager = ContextManager::new();
    manager.add_turn(turn(
        SpeakerLabel::Interviewer,
        "Why did the checkout deploy get rolled back?",
        0,
    ));
    manager.add_turn(turn(
        SpeakerLabel::Ai,
        "We rolled it back because the payment webhook started timing out under load. The new \
         retry logic held connections open far longer than the pool allowed, so within about ten \
         minutes we were saturating the connection pool and checkout requests were queueing \
         behind it. Rolling back was faster than tuning the pool live, and it restored normal \
         latency within four minutes of the call being made.",
        5_000,
    ));
    let live = ConversationTurn {
        utterance_intent: UtteranceIntent::Question,
        ..turn(SpeakerLabel::Interviewer, "And?", 10_000)
    };
    manager.add_turn(live.clone());
    let prompt =
        manager.build_prompt_for_turn(live, &UserProfile::default(), vec![], String::new());
    assert!(
        prompt.contains("brief continuation prompt")
            && prompt.contains("payment webhook"),
        "the continuation prompt did not quote the previous answer as its anchor"
    );
}

// ─────────────────────────────────────────────
// Criterion: settings actually take effect
// ─────────────────────────────────────────────

/// The prompt's CURRENT RESPONSE MODE and the policy the platform receives are
/// produced by two separate implementations
/// (`context_manager::context_adaptive` and `adaptive_response_policy`). When
/// they disagreed, the prompt told the model to answer in prose while the
/// policy reported that the user wanted bullets.
#[test]
fn the_prompt_and_the_reported_policy_agree_about_bullets() {
    probe!();
    let cases = [
        ("Give me your top reasons and the concrete steps you would take here.", true),
        ("How did that go?", false),
    ];

    for (text, _) in cases {
        for meeting_type in [MeetingType::BusinessMeeting, MeetingType::Interview] {
            let profile = UserProfile {
                meeting_type,
                use_bullet_points: true,
                ..UserProfile::default()
            };
            let live = ConversationTurn {
                utterance_intent: UtteranceIntent::Question,
                ..turn(SpeakerLabel::Interviewer, text, 10_000)
            };

            let policy = meeting_flow_core::resolve_adaptive_policy(
                live.clone(),
                profile.clone(),
                "en".to_string(),
            );

            let manager = ContextManager::new();
            manager.add_turn(live.clone());
            let prompt = manager.build_prompt_for_turn(live, &profile, vec![], String::new());
            let prompt_wants_bullets = prompt.contains("2–4 short bullets");

            assert_eq!(
                policy.prefers_bullets, prompt_wants_bullets,
                "policy says prefers_bullets={} but the prompt says {} for {:?}: {text:?}",
                policy.prefers_bullets, prompt_wants_bullets, meeting_type
            );
        }
    }
}

/// A user who turns bullet points on must be able to get them in the meeting
/// type they use most. `band_after_meeting_type` caps Business Meeting at the
/// Short band, so a Standard floor on bullets made the setting unreachable.
#[test]
fn the_bullet_setting_is_reachable_in_a_business_meeting() {
    probe!();
    let profile = UserProfile {
        meeting_type: MeetingType::BusinessMeeting,
        use_bullet_points: true,
        ..UserProfile::default()
    };
    let live = ConversationTurn {
        utterance_intent: UtteranceIntent::Question,
        ..turn(
            SpeakerLabel::Interviewer,
            "Give me your top reasons for the sequencing and the steps you would take to plan it.",
            10_000,
        )
    };
    let policy =
        meeting_flow_core::resolve_adaptive_policy(live, profile, "en".to_string());
    assert!(
        policy.prefers_bullets,
        "the bullet-point setting cannot take effect in a business meeting"
    );
}
