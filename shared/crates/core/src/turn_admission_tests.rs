//! Cases ported from the macOS `TurnContinuationTests` and mic-bleed tests,
//! which define the behaviour this module reproduces.

use super::*;

const COMMITTED: f64 = 1_000.0;

fn turn(text: &str, at: f64) -> AdmissionTurn {
    AdmissionTurn {
        id: format!("{text}@{at}"),
        speaker: SpeakerLabel::Interviewer,
        text: text.to_string(),
        time_s: COMMITTED + at,
        confidence: 0.9,
        source: AdmissionSource::SystemAudio,
        speaker_identity_id: Some("soniox:1".to_string()),
        pause_before_s: None,
        latest_fragment: None,
        latest_fragment_s: None,
    }
}

fn candidate(text: &str, at: f64) -> AdmissionTurn {
    AdmissionTurn {
        speaker: SpeakerLabel::Candidate,
        source: AdmissionSource::Microphone,
        speaker_identity_id: None,
        ..turn(text, at)
    }
}

fn voice(mut t: AdmissionTurn, id: &str, pause: Option<f64>) -> AdmissionTurn {
    t.speaker_identity_id = Some(id.to_string());
    t.pause_before_s = pause;
    t
}

fn joined(previous: &AdmissionTurn, incoming: &AdmissionTurn, now_offset: f64) -> Option<String> {
    continued_text(previous, incoming, Some(COMMITTED), COMMITTED + now_offset).map(|(text, _)| text)
}

#[test]
fn fragment_resumed_within_window_joins_the_previous_turn() {
    let previous = turn("Recently?", -1.0);
    assert_eq!(
        joined(&previous, &turn("The Jamuna River?", 0.8), 2.0).as_deref(),
        Some("Recently? The Jamuna River?")
    );
}

#[test]
fn later_speech_is_a_turn_of_its_own() {
    assert_eq!(joined(&turn("Recently?", -1.0), &turn("Next question.", 2.0), 2.0), None);
}

#[test]
fn another_voice_or_speaker_never_joins_without_a_clock() {
    let previous = turn("Recently?", -1.0);
    assert_eq!(joined(&previous, &voice(turn("Yes.", 0.5), "soniox:2", None), 2.0), None);
    let mut other = turn("Yes.", 0.5);
    other.speaker = SpeakerLabel::Candidate;
    assert_eq!(joined(&previous, &other, 2.0), None);
}

#[test]
fn follow_up_question_joins_despite_a_voice_flip() {
    let previous = turn("What's your name?", -1.0);
    let follow_up = |pause| voice(turn("And where are you from?", 0.5), "soniox:2", pause);
    assert_eq!(
        joined(&previous, &follow_up(Some(0.66)), 1.0).as_deref(),
        Some("What's your name? And where are you from?")
    );
    assert_eq!(joined(&previous, &follow_up(Some(1.3)), 1.0), None);
    assert_eq!(joined(&previous, &follow_up(None), 1.0), None);
    let reply = voice(turn("Yes, it's Rayan.", 0.5), "soniox:2", Some(0.3));
    assert_eq!(joined(&previous, &reply, 1.0), None);
}

#[test]
fn statement_joins_the_question_despite_a_voice_flip() {
    let previous = turn("What's your name? What's your plan for tomorrow?", -2.4);
    let statement = voice(turn("I think you should quit this as soon as possible.", 0.5), "soniox:2", Some(0.48));
    assert_eq!(
        joined(&previous, &statement, 2.4).as_deref(),
        Some("What's your name? What's your plan for tomorrow? I think you should quit this as soon as possible.")
    );
    let reply = voice(turn("Sure, go ahead.", 0.5), "soniox:2", Some(0.3));
    assert_eq!(joined(&previous, &reply, 1.0), None);
}

#[test]
fn the_same_speech_captured_twice_is_a_repeat() {
    let full = "What's your name? What's your plan for tomorrow? I think you should quit this as soon as possible.";
    assert!(is_repeated_capture(full, "What's your plan for tomorrow? I think you quit this as soon as possible."));
    assert!(!is_repeated_capture("What's your plan for tomorrow?", full));
    assert!(!is_repeated_capture("What's your plan for tomorrow?", "What's your plan for next week?"));
    assert!(!is_repeated_capture(
        "You should quit this as soon as possible.",
        "You should not quit this as soon as possible."
    ));
    assert!(!is_repeated_capture("How many people were on the team?", "How many people were on the team? 12?"));
    assert!(!is_repeated_capture("Why?", "Why?"));
}

#[test]
fn repeat_of_the_speakers_line_is_dropped_until_someone_answers() {
    let full = turn("What's your name? What's your plan for tomorrow? I think you should quit this as soon as possible.", -10.0);
    let repeated = voice(turn("What's your plan for tomorrow? I think you quit this as soon as possible.", 0.0), "soniox:2", None);
    assert_eq!(admit_turn(vec![full.clone()], repeated, None, COMMITTED), TurnAdmission::DropRepeat);

    let answered = vec![full.clone(), candidate("I'm not sure, let me think.", 2.0)];
    let asked_again = turn("What's your plan for tomorrow? I think you should quit.", 5.0);
    assert_eq!(admit_turn(answered, asked_again, None, COMMITTED + 6.0), TurnAdmission::Append);

    let much_later = turn("What's your plan for tomorrow? I think you should quit.", 60.0);
    assert_eq!(admit_turn(vec![full], much_later, None, COMMITTED + 60.0), TurnAdmission::Append);
}

#[test]
fn the_same_line_said_again_after_a_pause_is_a_new_turn() {
    // 2026-11-10: Google Translate played "Hey, what's up? What are you doing?"
    // again 9s after the first time; the second line vanished from the
    // transcript as "a repeat". It came after silence on the provider's clock:
    // someone saying it again, not the same audio delivered twice.
    let said = "Hey, what's up? What are you doing?";
    let first = turn(said, 0.0);
    let again = voice(turn(said, 9.0), "soniox:1", Some(5.0));
    assert_eq!(admit_turn(vec![first.clone()], again, None, COMMITTED + 9.0), TurnAdmission::Append);

    // The same audio delivered twice follows with no silence, or none reported.
    let echoed = voice(turn(said, 9.0), "soniox:1", Some(0.2));
    assert_eq!(admit_turn(vec![first.clone()], echoed, None, COMMITTED + 9.0), TurnAdmission::DropRepeat);
    let unreported = turn(said, 9.0);
    assert_eq!(admit_turn(vec![first], unreported, None, COMMITTED + 9.0), TurnAdmission::DropRepeat);
}

#[test]
fn the_second_half_of_a_replayed_line_joins_its_own_first_half() {
    // 2026-11-10 replay: the provider split "Hey, what's up? What are you
    // doing?" into two turns. On the second play, "What are you doing?" matched
    // the FIRST play's older line and was dropped as a repeat, so the transcript
    // kept only "Hey, what's up?". It follows the latest line, so it continues it.
    let first_play = turn("Hey, what's up? What are you doing?", 0.0);
    let half = voice(turn("Hey, what's up?", 9.0), "soniox:1", Some(5.0));
    let second_half = voice(turn("What are you doing?", 10.2), "soniox:1", Some(0.66));
    let last = LastHumanTurn { id: half.id.clone(), added_at_s: COMMITTED + 9.1 };
    let decision = admit_turn(vec![first_play, half], second_half, Some(last), COMMITTED + 11.0);
    assert!(
        matches!(decision, TurnAdmission::Continue { .. }),
        "a fragment of the new line was dropped as a repeat of an older one: {decision:?}"
    );
}

#[test]
fn candidate_line_begun_earlier_does_not_split_the_question() {
    let question = turn("What's your name?", -1.0);
    let earlier = candidate("We were talking about the launch.", -20.0);
    assert!(!someone_else_spoke_since(&question, &[earlier, question.clone()]));
    let reply = candidate("Rayan.", -0.5);
    assert!(someone_else_spoke_since(&question, &[question.clone(), reply]));
    let answer = AdmissionTurn { speaker: SpeakerLabel::Ai, ..turn("I'm «your name».", 0.0) };
    assert!(!someone_else_spoke_since(&question, &[question.clone(), answer]));
}

#[test]
fn microphone_turns_beside_system_audio_never_join() {
    let previous = candidate("I worked on", -1.0);
    assert_eq!(joined(&previous, &candidate("the payments team.", 0.5), 2.0), None);
}

#[test]
fn microphone_only_meeting_joins() {
    let only = |text, at| AdmissionTurn { source: AdmissionSource::MicrophoneOnly, ..turn(text, at) };
    assert_eq!(
        joined(&only("Tell me about", -1.0), &only("your last project.", 0.4), 2.0).as_deref(),
        Some("Tell me about your last project.")
    );
}

#[test]
fn word_limit_stops_a_monologue_becoming_one_turn() {
    let long = vec!["word"; CONTINUATION_WORD_LIMIT].join(" ");
    assert_eq!(joined(&turn(&long, -1.0), &turn("And more?", 0.3), 2.0), None);
}

#[test]
fn no_previous_commit_no_join() {
    assert_eq!(continued_text(&turn("Recently?", -1.0), &turn("Right?", 0.3), None, COMMITTED), None);
}

#[test]
fn provider_pause_decides_on_a_lagging_lane() {
    let paused = |text, pause| AdmissionTurn { pause_before_s: Some(pause), ..turn(text, 0.0) };
    assert_eq!(joined(&turn("Why?", -1.0), &paused("Okay. What would you do next time?", 5.4), 12.0), None);
    assert_eq!(
        joined(&turn("So tell me, how", -1.0), &paused("did you handle it?", 0.6), 12.0).as_deref(),
        Some("So tell me, how did you handle it?")
    );
}

#[test]
fn without_provider_clock_late_commits_stay_apart() {
    assert_eq!(joined(&turn("Why?", -1.0), &turn("Okay.", 0.0), 12.0), None);
}

#[test]
fn word_repeated_across_the_seam_is_kept_once() {
    assert_eq!(joined_continuation("Hi. Thanks.", "Thanks for joining."), "Hi. Thanks for joining.");
    assert_eq!(joined_continuation("Thanks.", "Thanks for joining."), "Thanks for joining.");
    assert_eq!(joined_continuation("Recently?", "The Jamuna River?"), "Recently? The Jamuna River?");
    assert_eq!(joined_continuation("Tell me about", "me about yourself."), "Tell me about yourself.");
    assert_eq!(joined_continuation("I said no.", "Really, no."), "I said no. Really, no.");
}

#[test]
fn admit_continues_the_speakers_last_turn() {
    let previous = turn("Recently?", -1.0);
    let last = LastHumanTurn { id: previous.id.clone(), added_at_s: COMMITTED };
    let decision = admit_turn(vec![previous], turn("The Jamuna River?", 0.8), Some(last), COMMITTED + 2.0);
    assert_eq!(
        decision,
        TurnAdmission::Continue { index: 0, text: "Recently? The Jamuna River?".into(), confidence: 0.9 }
    );
}

#[test]
fn admit_does_not_continue_after_someone_else_spoke() {
    let previous = turn("Recently?", -1.0);
    let last = LastHumanTurn { id: previous.id.clone(), added_at_s: COMMITTED };
    let history = vec![previous, candidate("Yes, last week.", -0.5)];
    let decision = admit_turn(history, turn("The Jamuna River?", 0.8), Some(last), COMMITTED + 2.0);
    assert_eq!(decision, TurnAdmission::Append);
}

// ─── Mic bleed ───

#[test]
fn speaker_heard_by_the_mic_is_dropped() {
    let speaker = turn("Can you explain how the caching layer handles invalidation?", 0.0);
    let bleed = candidate("Can you explain how the caching layer handles invalidation", 1.5);
    assert_eq!(admit_turn(vec![speaker], bleed, None, COMMITTED + 2.0), TurnAdmission::DropBleed);
}

#[test]
fn late_system_final_reclaims_the_mic_copy() {
    let bleed = candidate("Explain how the caching layer handles invalidation", 0.0);
    let mut speaker = turn("Can you explain how the caching layer handles invalidation?", 2.0);
    speaker.confidence = 0.95;
    let decision = admit_turn(vec![bleed], speaker, None, COMMITTED + 3.0);
    assert_eq!(
        decision,
        TurnAdmission::Replace {
            index: 0,
            text: "Can you explain how the caching layer handles invalidation?".into(),
            time_s: COMMITTED,
            confidence: 0.95,
        }
    );
}

#[test]
fn disagreement_concurrence_figures_and_order_are_kept() {
    let said = "I think we should delay the launch";
    assert!(!is_mic_bleed(said, 0.0, "I don't think we should delay the launch", 1.0));
    assert!(!is_mic_bleed(said, 0.0, "I think we should delay the launch too", 1.0));
    assert!(!is_mic_bleed("The budget is fine for the launch", 0.0, "The budget is 40 thousand for the launch", 1.0));
    assert!(!is_mic_bleed("we should launch the product before the review", 0.0, "the review should launch before we product the", 1.0));
    assert!(is_mic_bleed(said, 0.0, said, 1.0));
}

#[test]
fn containment_alone_marks_a_partial_copy() {
    // The mic caught most of the question: Jaccard is 0.64, under the 0.65
    // bar, but every word it heard is in the speaker's line, in order.
    let speaker = "Can you explain how the caching layer handles invalidation for us";
    assert!(is_mic_bleed(speaker, 0.0, "explain how the caching layer handles invalidation", 1.0));
    // A fragment too short of the whole is still a different sentence.
    let long = "So tell me about a time you had to handle a difficult stakeholder on a project";
    assert!(!is_mic_bleed(long, 0.0, "a time you had to handle a difficult stakeholder", 1.0));
}

#[test]
fn short_turns_need_the_same_breath() {
    assert!(is_mic_bleed("yeah exactly", 0.0, "yeah exactly", 1.0));
    assert!(!is_mic_bleed("yeah exactly", 0.0, "yeah exactly", 3.0));
}

#[test]
fn outside_the_window_is_never_bleed() {
    let speaker = turn("Can you explain how the caching layer handles invalidation?", 0.0);
    let later = candidate("Can you explain how the caching layer handles invalidation", 9.0);
    assert_eq!(admit_turn(vec![speaker], later, None, COMMITTED + 9.0), TurnAdmission::Append);
}

// ─── Tokenizer parity ───

#[test]
fn bengali_words_stay_whole_across_combining_marks() {
    // "ক্ষমা" has a virama (U+09CD), which Rust's is_alphanumeric rejects and
    // Foundation's alphanumerics accepts.
    assert_eq!(token_sequence("আমি ক্ষমা চাই"), vec!["আমি", "ক্ষমা", "চাই"]);
    assert!(is_word_char('\u{09CD}'));
    assert!(is_word_char('\u{0301}'));
    assert!(!is_word_char(' '));
    assert!(!is_word_char('?'));
}

#[test]
fn spoken_word_count_handles_unspaced_scripts() {
    assert_eq!(spoken_word_count("What is your name?"), 4);
    assert_eq!(spoken_word_count("お名前は何ですか"), 4);
    assert_eq!(spoken_word_count("  "), 0);
}

#[test]
fn mic_copy_of_a_joined_part_is_dropped_outside_the_whole_turns_window() {
    // Live replay, 2026-10-30: "Can you tell me about … stakeholder?" joined
    // with "The project that was running late," 5s later; the mic's echo of the
    // second part arrived 9.5s after the turn began.
    let mut question = turn(
        "Can you tell me about the time you had to handle a difficult stakeholder? The project that was running late,",
        0.07,
    );
    question.latest_fragment = Some("The project that was running late,".into());
    question.latest_fragment_s = Some(COMMITTED + 5.24);
    let echo = candidate("The project that was running late,", 9.51);
    assert_eq!(admit_turn(vec![question.clone()], echo, None, COMMITTED + 9.6), TurnAdmission::DropBleed);

    // The candidate's own answer that follows is untouched.
    let answer = candidate("Sure. Last year our launch slipped by two weeks, and I met the client every morning.", 12.97);
    assert_eq!(admit_turn(vec![question.clone()], answer, None, COMMITTED + 20.6), TurnAdmission::Append);

    // Without the part, the whole turn is all there is to compare against.
    question.latest_fragment = None;
    let echo = candidate("The project that was running late,", 9.51);
    assert_eq!(admit_turn(vec![question], echo, None, COMMITTED + 9.6), TurnAdmission::Append);
}

#[test]
fn a_reply_that_adds_its_own_meaning_is_not_a_copy() {
    let said = "I think we should delay the launch by a week.";
    assert!(adds_own_meaning(said, "I think we should delay the launch too."));
    assert!(adds_own_meaning("Can you hear me okay?", "Yes, I can hear you."));
    assert!(adds_own_meaning("Can you hear me okay?", "Yes. I can hear you."));
    assert!(!adds_own_meaning("Yes, can you hear me okay?", "Yes, can you hear me?"));
    assert!(!adds_own_meaning("Can you hear me okay?", "Can you hear me yes?"));
    assert!(adds_own_meaning(said, "I don't think we should delay the launch by a week."));
    assert!(adds_own_meaning(said, "We should delay the launch by 2 weeks."));
    // The echo and a misheard echo say nothing new.
    assert!(!adds_own_meaning(said, said));
    assert!(!adds_own_meaning(said, "I said we should delay the launch by a week."));
    // An echo fragment may leave out a negation said elsewhere in the line.
    let line = "If you're still not seeing it, pull down to refresh; you'll see it.";
    assert!(!adds_own_meaning(line, "You'll see it."));
}

#[test]
fn a_question_with_one_word_swapped_is_not_a_repeat() {
    for (earlier, incoming) in [
        ("What tools did you use for the backend?", "What tools did you use for the frontend?"),
        ("How would you scale it to ten thousand users?", "How would you scale it to ten million users?"),
        ("Why did you leave your last job?", "Why did you join your last job?"),
        ("Which database did you pick for the orders service?", "Which database did you pick for the billing service?"),
    ] {
        assert!(!is_repeated_capture(earlier, incoming), "{earlier} -> {incoming}");
    }
}

#[test]
fn a_recognition_variant_of_the_same_words_is_still_a_repeat() {
    for (earlier, incoming) in [
        ("What is your plan for the thread pool today?", "What is your plan for the threat pool today?"),
        ("How do you keep the cache warm between requests?", "How do you keep the cash warm between requests?"),
        ("How do you deploy Kubernetes workloads across several regions at once without any downtime for users?", "How do you deploy kuber netes workloads across several regions at once without any downtime for users?"),
        ("Tell me about a time you led a project", "Tell me about the time you led a project"),
        ("Okay, so what tools did you use for the backend?", "What tools did you use for the backend?"),
        ("What tools did you use for the backend?", "What tools did you use for the backend please?"),
    ] {
        assert!(is_repeated_capture(earlier, incoming), "{earlier} -> {incoming}");
    }
}

#[test]
fn two_different_questions_in_a_row_are_both_kept() {
    let first = turn("What tools did you use for the backend?", -4.0);
    let second = turn("What tools did you use for the frontend?", 0.0);
    assert_eq!(admit_turn(vec![first], second, None, COMMITTED), TurnAdmission::Append);
}

#[test]
fn direct_system_audio_replaces_a_partial_mic_echo_already_relabelled_as_speaker() {
    let mic_text = "Hi, what's your name? What are you doing right now? You need to think before you answer.";
    let full = "Hi, what's your name? What are you doing right now? I think you should quit now. You need to think before you answer. Oh my God, do you really think like that?";
    let mut mic = turn(mic_text, 8.3);
    mic.source = AdmissionSource::Microphone;
    mic.speaker_identity_id = None;
    let system = turn(full, 0.0);
    assert_eq!(admit_turn(vec![mic], system, None, COMMITTED + 11.0), TurnAdmission::Replace {
        index: 0, text: full.into(), time_s: COMMITTED, confidence: 0.9,
    });
}

#[test]
fn relabelled_microphone_disagreement_is_not_removed_by_system_capture() {
    let mut mic = turn("I do not agree with this proposal.", 1.0);
    mic.source = AdmissionSource::Microphone;
    let system = turn("I agree with this proposal.", 0.0);
    assert_eq!(admit_turn(vec![mic], system, None, COMMITTED + 3.0), TurnAdmission::Append);
}

#[test]
fn unfinished_sentence_is_recognised() {
    for text in ["Tell me about your experience with", "If you had to choose between speed and correctness,",
                 "So the next thing I wanted to ask is—", "And then we…", "What would you do if...", "So, um,"] {
        assert!(turn_text_is_unfinished(text), "{text:?} should be unfinished");
    }
    for text in ["What's your name?", "Go ahead.", "Wow!", "He said \"yes.\"", "你好。", "", "  ", "?",
                 "I'd love to.", "Kind of.", "Come in.", "I like that.", "What are you talking about?"] {
        assert!(!turn_text_is_unfinished(text), "{text:?} should not be unfinished");
    }
    // Soniox punctuated a fragment it ended at a long pause.
    for text in ["Tell me about your experience with.", "Walk me through the.", "What would you pick between speed and."] {
        assert!(turn_text_is_unfinished(text), "{text:?} should be unfinished");
    }
}

#[test]
fn unfinished_turn_joins_across_a_thinking_pause() {
    let paused = |text, pause| AdmissionTurn { pause_before_s: Some(pause), ..turn(text, 0.0) };
    let previous = turn("Tell me about your experience with", -1.0);
    for pause in [2.0, 2.6, 3.0] {
        assert_eq!(
            joined(&previous, &paused("distributed systems and Kafka.", pause), 6.0).as_deref(),
            Some("Tell me about your experience with distributed systems and Kafka."),
            "pause {pause}"
        );
    }
    assert_eq!(joined(&previous, &paused("distributed systems and Kafka.", 3.4), 6.0), None);
}

#[test]
fn finished_turn_keeps_the_short_join_window() {
    let paused = |text, pause| AdmissionTurn { pause_before_s: Some(pause), ..turn(text, 0.0) };
    assert_eq!(joined(&turn("What's your name?", -1.0), &paused("Where did you work last?", 2.0), 6.0), None);
}

#[test]
fn unfinished_turn_without_provider_clock_joins_a_late_commit() {
    // The rest began 2.2s after the fragment committed and committed itself
    // 4.4s after it: a finished sentence would stay apart (commit gap 4s).
    let previous = turn("Tell me about your experience with", -1.0);
    assert_eq!(
        joined(&previous, &turn("distributed systems and Kafka.", 2.2), 4.4).as_deref(),
        Some("Tell me about your experience with distributed systems and Kafka.")
    );
    assert_eq!(joined(&previous, &turn("distributed systems and Kafka.", 3.5), 5.0), None);
}

#[test]
fn unfinished_turn_does_not_join_another_voice_after_a_long_pause() {
    let previous = turn("Tell me about your experience with", -1.0);
    assert_eq!(joined(&previous, &voice(turn("Sorry, go on.", 0.0), "soniox:2", Some(2.0)), 4.0), None);
}
