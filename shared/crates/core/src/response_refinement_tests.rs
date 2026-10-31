use super::*;

const SOUND_ANSWER: &str = "We should ship the migration on Friday because the rollback plan \
    is already tested and the on-call team has signed off on the checklist.";
const VAGUE_FOLLOW_UP: &str = "what about that?";

fn quality() -> ResponseQualityScore {
    ResponseQualityScore {
        base_confidence: 0.85,
        length_adherence_penalty: 0.0,
        filler_penalty: 0.0,
        placeholder_penalty: 0.0,
        question_echo_penalty: 0.0,
        substance_penalty: 0.0,
        language_mismatch_penalty: 0.0,
        coherence_penalty: 0.0,
        truncation_penalty: 0.0,
    }
}

fn low_quality() -> ResponseQualityScore {
    ResponseQualityScore {
        substance_penalty: 0.7,
        ..quality()
    }
}

fn answer(text: &str) -> RefinementAnswer {
    RefinementAnswer {
        text: text.to_string(),
        quality: quality(),
        needs_more_depth: false,
        has_profile_fact_conflict: false,
    }
}

fn turn() -> RefinementTurn {
    RefinementTurn {
        question: "When should we ship the migration?".to_string(),
        expected_language: Some("en".to_string()),
        meeting_type: MeetingType::BusinessMeeting,
        utterance_intent: UtteranceIntent::Question,
        question_category: QuestionCategory::Technical,
        band: ResponseBand::Standard,
        min_words: 20,
    }
}

fn client_call() -> RefinementTurn {
    RefinementTurn {
        meeting_type: MeetingType::SalesCall,
        ..turn()
    }
}

fn retried(text: &str) -> Option<RefinementRetry> {
    Some(RefinementRetry {
        text: text.to_string(),
        has_profile_fact_conflict: false,
    })
}

fn planned_gate(answer: RefinementAnswer, turn: RefinementTurn) -> Option<RefinementGate> {
    match plan_refinement(answer, turn, true) {
        RefinementPlan::Retry { gate, .. } => Some(gate),
        _ => None,
    }
}

// MARK: - Plan

#[test]
fn a_sound_answer_needs_no_retry() {
    assert_eq!(
        plan_refinement(answer(SOUND_ANSWER), turn(), true),
        RefinementPlan::Proceed
    );
}

#[test]
fn each_gate_claims_the_retry_when_it_alone_fails() {
    let cases = [
        (
            RefinementAnswer {
                quality: low_quality(),
                ..answer(SOUND_ANSWER)
            },
            turn(),
            RefinementGate::LowQuality,
        ),
        (answer("Sure, sounds good"), turn(), RefinementGate::OffTopic),
        (
            answer("The Friday release still fits."),
            RefinementTurn {
                question: VAGUE_FOLLOW_UP.to_string(),
                ..turn()
            },
            RefinementGate::AmbiguousFollowUp,
        ),
        (
            RefinementAnswer {
                needs_more_depth: true,
                ..answer(SOUND_ANSWER)
            },
            turn(),
            RefinementGate::Shallow,
        ),
        (
            answer(
                "We should move this onto Kafka on Friday because the rollback plan is \
                 tested and the on-call team has signed off on the checklist already.",
            ),
            client_call(),
            RefinementGate::ClientCall,
        ),
        (
            RefinementAnswer {
                has_profile_fact_conflict: true,
                ..answer(SOUND_ANSWER)
            },
            turn(),
            RefinementGate::ProfileFact,
        ),
    ];

    for (answer, turn, expected) in cases {
        assert_eq!(planned_gate(answer, turn), Some(expected));
    }
}

#[test]
fn a_wrong_profile_figure_claims_the_retry_before_any_other_failure() {
    let everything_wrong = RefinementAnswer {
        quality: low_quality(),
        needs_more_depth: true,
        has_profile_fact_conflict: true,
        ..answer(SOUND_ANSWER)
    };
    assert_eq!(
        planned_gate(everything_wrong.clone(), turn()),
        Some(RefinementGate::ProfileFact)
    );

    let shallow_with_a_wrong_figure = RefinementAnswer {
        quality: quality(),
        ..everything_wrong.clone()
    };
    assert_eq!(
        planned_gate(shallow_with_a_wrong_figure, turn()),
        Some(RefinementGate::ProfileFact)
    );

    let low_and_shallow = RefinementAnswer {
        has_profile_fact_conflict: false,
        ..everything_wrong
    };
    assert_eq!(
        planned_gate(low_and_shallow, turn()),
        Some(RefinementGate::LowQuality)
    );
}

#[test]
fn a_wrong_figure_the_retry_cannot_fix_is_still_withheld() {
    let wrong = RefinementAnswer {
        quality: low_quality(),
        has_profile_fact_conflict: true,
        ..answer(SOUND_ANSWER)
    };
    assert_eq!(
        resolve_refinement_retry(
            RefinementGate::ProfileFact,
            wrong.text.clone(),
            None,
            turn()
        ),
        RefinementRetryOutcome::KeepOriginal
    );
    assert_eq!(
        refinement_verdict(wrong, turn()),
        RefinementVerdict::Withhold {
            reason: RefinementWithholdReason::ProfileFactConflict
        }
    );
}

#[test]
fn a_gate_sends_the_retry_instructions_for_what_it_found() {
    let flags = |gate| retry_flags(gate);
    assert!(!flags(RefinementGate::LowQuality).force_relevance);
    assert!(flags(RefinementGate::OffTopic).force_relevance);
    assert!(flags(RefinementGate::Shallow).force_relevance);
    assert!(flags(RefinementGate::AmbiguousFollowUp).force_continuation);
    assert!(flags(RefinementGate::ClientCall).force_plain_language);
    assert!(flags(RefinementGate::TextIntegrity).force_text_cleanup);
    assert!(flags(RefinementGate::ProfileFact).force_relevance);
    assert!(flags(RefinementGate::ProfileFact).force_text_cleanup);
    assert!(flags(RefinementGate::ProfileFact).force_fact_accuracy);
    for gate in GATE_ORDER
        .into_iter()
        .filter(|gate| *gate != RefinementGate::ProfileFact)
    {
        assert!(!flags(gate).force_fact_accuracy);
    }
}

#[test]
fn with_the_retry_spent_only_low_quality_stops_the_answer() {
    let low = RefinementAnswer {
        quality: low_quality(),
        ..answer(SOUND_ANSWER)
    };
    assert_eq!(
        plan_refinement(low, turn(), false),
        RefinementPlan::Withhold
    );

    let shallow = RefinementAnswer {
        needs_more_depth: true,
        ..answer(SOUND_ANSWER)
    };
    assert_eq!(
        plan_refinement(shallow, turn(), false),
        RefinementPlan::Proceed
    );
}

// MARK: - Retry outcome

#[test]
fn a_failed_retry_withholds_only_a_low_quality_answer() {
    let outcome = |gate| resolve_refinement_retry(gate, SOUND_ANSWER.to_string(), None, turn());
    assert_eq!(
        outcome(RefinementGate::LowQuality),
        RefinementRetryOutcome::Withhold
    );
    for gate in GATE_ORDER
        .into_iter()
        .filter(|gate| *gate != RefinementGate::LowQuality)
    {
        assert_eq!(outcome(gate), RefinementRetryOutcome::KeepOriginal);
    }
}

#[test]
fn a_rewrite_of_a_sound_answer_is_refused_but_a_close_one_is_taken() {
    let unrelated = "Pricing depends on how many seats the customer buys each year.";
    assert_eq!(
        resolve_refinement_retry(
            RefinementGate::LowQuality,
            SOUND_ANSWER.to_string(),
            retried(unrelated),
            turn()
        ),
        RefinementRetryOutcome::KeepOriginal
    );

    let close = SOUND_ANSWER.replace("Friday", "Thursday");
    assert_eq!(
        resolve_refinement_retry(
            RefinementGate::LowQuality,
            SOUND_ANSWER.to_string(),
            retried(&close),
            turn()
        ),
        RefinementRetryOutcome::UseRetried { text: close }
    );
}

#[test]
fn a_rewrite_of_a_broken_answer_is_taken() {
    let unrelated = "Pricing depends on how many seats the customer buys each year.";
    let replacement = RefinementRetryOutcome::UseRetried {
        text: unrelated.to_string(),
    };
    assert_eq!(
        resolve_refinement_retry(
            RefinementGate::OffTopic,
            "Sure, sounds good".to_string(),
            retried(unrelated),
            turn()
        ),
        replacement
    );
}

#[test]
fn depth_retries_replace_the_answer_outright() {
    for gate in [RefinementGate::Shallow, RefinementGate::AmbiguousFollowUp] {
        assert_eq!(
            resolve_refinement_retry(gate, "Short.".to_string(), retried("Longer."), turn()),
            RefinementRetryOutcome::UseRetried {
                text: "Longer.".to_string()
            }
        );
    }
}

#[test]
fn a_client_call_retry_must_clear_the_rule_that_failed() {
    assert_eq!(
        resolve_refinement_retry(
            RefinementGate::ClientCall,
            SOUND_ANSWER.to_string(),
            retried("We can move this onto Kafka on Friday."),
            client_call()
        ),
        RefinementRetryOutcome::KeepOriginal
    );
}

#[test]
fn a_fact_retry_must_clear_the_conflict() {
    let still_wrong = Some(RefinementRetry {
        text: "Revenue grew 12 percent.".to_string(),
        has_profile_fact_conflict: true,
    });
    assert_eq!(
        resolve_refinement_retry(
            RefinementGate::ProfileFact,
            SOUND_ANSWER.to_string(),
            still_wrong,
            turn()
        ),
        RefinementRetryOutcome::KeepOriginal
    );
}

#[test]
fn an_integrity_retry_is_sanitized_before_it_is_used() {
    let clean = "The rollout finishes on Friday.";
    let raw = format!("{clean}\n<thinking>checking the plan</thinking>");
    assert_eq!(
        resolve_refinement_retry(
            RefinementGate::TextIntegrity,
            SOUND_ANSWER.to_string(),
            retried(&raw),
            turn()
        ),
        RefinementRetryOutcome::UseRetried {
            text: sanitize_response_output(raw)
        }
    );
}

// MARK: - Verdict

#[test]
fn a_sound_answer_is_delivered() {
    assert_eq!(
        refinement_verdict(answer(SOUND_ANSWER), turn()),
        RefinementVerdict::Deliver
    );
}

#[test]
fn a_complete_short_answer_survives_the_depth_check() {
    let complete = RefinementAnswer {
        needs_more_depth: true,
        ..answer("17% of 2,340 is 397.8.")
    };
    assert_eq!(refinement_verdict(complete, turn()), RefinementVerdict::Deliver);

    let bangla = RefinementAnswer {
        needs_more_depth: true,
        ..answer("হ্যাঁ, আমরা শুক্রবার পাঠাব।")
    };
    let bangla_turn = RefinementTurn {
        expected_language: Some("bn".to_string()),
        ..turn()
    };
    assert_eq!(refinement_verdict(bangla, bangla_turn), RefinementVerdict::Deliver);
}

#[test]
fn an_unusable_final_answer_is_withheld_with_its_reason() {
    let cases = [
        (
            RefinementAnswer {
                needs_more_depth: true,
                ..answer("Yes")
            },
            turn(),
            RefinementWithholdReason::TooShallow,
        ),
        (
            answer("Friday works well."),
            client_call(),
            RefinementWithholdReason::BelowMeetingDepth,
        ),
        (
            RefinementAnswer {
                has_profile_fact_conflict: true,
                ..answer(SOUND_ANSWER)
            },
            turn(),
            RefinementWithholdReason::ProfileFactConflict,
        ),
        (
            RefinementAnswer {
                quality: low_quality(),
                ..answer(SOUND_ANSWER)
            },
            turn(),
            RefinementWithholdReason::LowQuality,
        ),
        (
            answer("Sure, sounds good"),
            turn(),
            RefinementWithholdReason::OffTopic,
        ),
        (
            answer("We should ship the migration on Friday because the"),
            turn(),
            RefinementWithholdReason::CutOff,
        ),
        (answer("   "), turn(), RefinementWithholdReason::InvalidOutput),
    ];

    for (answer, turn, reason) in cases {
        assert_eq!(
            refinement_verdict(answer, turn),
            RefinementVerdict::Withhold { reason }
        );
    }
}

#[test]
fn meeting_depth_applies_only_to_the_turns_it_was_written_for() {
    let brief = "Friday works well.";
    let cases = [
        (client_call(), false),
        (
            RefinementTurn {
                band: ResponseBand::Short,
                ..client_call()
            },
            true,
        ),
        (
            RefinementTurn {
                utterance_intent: UtteranceIntent::Statement,
                ..client_call()
            },
            true,
        ),
    ];
    for (turn, passes) in cases {
        assert_eq!(!is_below_required_meeting_depth(brief, &turn), passes);
    }

    let presentation = RefinementTurn {
        meeting_type: MeetingType::Presentation,
        utterance_intent: UtteranceIntent::Instruction,
        ..turn()
    };
    assert!(is_below_required_meeting_depth(brief, &presentation));
    assert!(!is_below_required_meeting_depth(
        brief,
        &RefinementTurn {
            question_category: QuestionCategory::SmallTalk,
            ..presentation
        }
    ));
}

#[test]
fn word_similarity_ignores_case_and_handles_empty_text() {
    assert_eq!(jaccard_word_similarity("Ship it", "ship IT"), 1.0);
    assert_eq!(jaccard_word_similarity("ship it", "hold it"), 1.0 / 3.0);
    assert_eq!(jaccard_word_similarity("", "  "), 0.0);
    assert_eq!(jaccard_word_similarity("ΣΑΣ", "σας"), 0.0);
}

#[test]
fn a_short_answer_is_complete_past_invisible_trailing_space() {
    assert!(is_complete_short_answer("It ships Friday.\u{3000}\u{200B}"));
    assert!(!is_complete_short_answer("It ships"));
    assert!(!is_complete_short_answer("Ok."));
}

#[test]
fn a_changed_number_or_negation_is_a_different_question() {
    let base = "should we cut the budget by 10% this quarter";
    assert!(questions_differ_in_meaning(base, "should we cut the budget by 20% this quarter"));
    assert!(questions_differ_in_meaning(base, "should we not cut the budget by 10% this quarter"));
    assert!(questions_differ_in_meaning("did you lead it", "didn't you lead it"));
    assert!(questions_differ_in_meaning("the last two sprints", "the last three sprints"));
    assert!(!questions_differ_in_meaning(base, "So, should we cut the budget by 10% this quarter?"));
    assert!(!questions_differ_in_meaning("how would you scale the api", "how would you scale the api today"));
}
