//! The answer prompt states each rule once, decides personal details by stakes
//! for every tone and profile, and keeps its static rules where the provider's
//! prompt cache can reuse them. No provider calls.
use crate::context_manager::{build_system_prompt, ContextManager};
use crate::models::*;

const RESUME: &str = "Product manager, 6 years at Harbor Software. Owned the invoicing product. Launched a self-serve billing page.";

fn profiles() -> Vec<UserProfile> {
    let empty = UserProfile { meeting_type: MeetingType::Interview, ..UserProfile::default() };
    let resume = UserProfile { meeting_type: MeetingType::Interview, role: "Product Manager".into(), resume_text: RESUME.into(), ..UserProfile::default() };
    let client = UserProfile { meeting_type: MeetingType::CustomerSupport, role: "Account Manager".into(), extra_context: "Standard plan is 49 dollars per user per month.".into(), ..UserProfile::default() };
    let meeting = UserProfile { meeting_type: MeetingType::BusinessMeeting, role: "Team Lead".into(), ..UserProfile::default() };
    vec![empty, resume, client, meeting]
}

fn answer(profile: &UserProfile, text: &str) -> (String, String) {
    let mut turn = ConversationTurn::new(SpeakerLabel::Interviewer, text.into(), 1.0);
    turn.utterance_intent = UtteranceIntent::Question;
    let context = ContextManager::new();
    (context.build_system_instruction(profile), context.build_prompt_for_turn(turn, profile, vec![], String::new()))
}

const WEEKEND: &str = "What's your plan for this weekend?";

#[test]
fn an_answer_carries_the_personal_details_policy_once() {
    for profile in profiles() {
        let (system, user) = answer(&profile, WEEKEND);
        let policy = crate::answer_preferences::missing_details_policy(&profile);
        assert_eq!(format!("{system}{user}").matches(policy.as_str()).count(), 1, "{:?}", profile.meeting_type);
    }
}

#[test]
fn static_answer_rules_sit_in_the_cacheable_system_prompt() {
    for profile in profiles() {
        let (system, user) = answer(&profile, WEEKEND);
        assert!(system.contains("ANSWER EVIDENCE CONTRACT"));
        let policy = crate::answer_preferences::missing_details_policy(&profile);
        assert!(system.contains(policy.as_str()));
        assert!(!user.contains("ANSWER EVIDENCE CONTRACT"));
        assert!(!user.contains(policy.as_str()));
    }
}

#[test]
fn the_answer_still_ends_with_a_short_reminder_and_the_voice() {
    for profile in profiles() {
        let (_, user) = answer(&profile, WEEKEND);
        let speech = user.find("<user_speech>").unwrap();
        let reminder = user.find("BEFORE YOU ANSWER").expect("recency reminder");
        let voice = user.find("PLAIN SPEECH").expect("voice reminder");
        assert!(speech < reminder && speech < voice);
        assert!(user[reminder..].len() < 1_200, "the tail stays short: {}", &user[reminder..]);
    }
}

#[test]
fn stakes_decide_first_in_both_forms_of_the_policy() {
    let empty = &profiles()[0];
    let resume = &profiles()[1];
    for profile in [empty, resume] {
        let policy = crate::answer_preferences::missing_details_policy(profile);
        let head: String = policy.chars().take(400).collect();
        assert!(head.contains("Decide by stakes first"), "{policy}");
        assert!(head.contains("no cue"), "{policy}");
    }
}

#[test]
fn low_stakes_guidance_is_the_same_for_every_tone() {
    let mut counts = Vec::new();
    for tone in [ResponseTone::Balanced, ResponseTone::Formal, ResponseTone::Casual, ResponseTone::Technical, ResponseTone::Executive] {
        let profile = UserProfile { tone, meeting_type: MeetingType::Interview, ..UserProfile::default() };
        let (system, user) = answer(&profile, WEEKEND);
        let all = format!("{system}{user}");
        assert!(all.contains("Decide by stakes first"), "{tone:?}");
        counts.push((tone, all.matches("low-stakes").count() + all.matches("Low-stakes").count()));
    }
    assert!(counts.windows(2).all(|w| w[0].1 == w[1].1), "{counts:?}");
}

#[test]
fn no_example_presents_a_cue_for_a_low_stakes_topic_as_valid() {
    let system = build_system_prompt(&profiles()[0]);
    assert!(!system.contains("Valid: I enjoy «your hobbies»"), "{system}");
}

#[test]
fn a_statement_about_what_a_named_person_will_do_is_not_a_request_to_the_user() {
    for profile in profiles() {
        let (system, _) = answer(&profile, "Agreed, let's delay it. Sam will update the roadmap by Friday.");
        assert!(system.contains("A statement of what a named person will do"), "{system}");
        // A request put to someone by name still gets resolved before accepting.
        assert!(system.contains("asks someone by name to do something"), "{system}");
    }
}

#[test]
fn chips_that_never_need_a_personal_fact_carry_no_fill_in_scaffolds() {
    let profile = &profiles()[0];
    for task in ["shorter", "clarify", "moretechnical", "discovery", "handleobjection", "nextstep"] {
        let system = crate::context_manager::build_focused_system_prompt(profile, task);
        assert!(!system.contains("CUE ANSWER EXAMPLE"), "{task}");
        assert!(!system.contains("EVIDENCE EXAMPLES"), "{task}");
        assert!(system.contains("PERSONAL DETAILS POLICY:"), "{task}");
    }
    for task in ["giveexample", "strongerresult", "note"] {
        assert!(crate::context_manager::build_focused_system_prompt(profile, task).contains("CUE ANSWER EXAMPLE"), "{task}");
    }
}

#[test]
fn chips_keep_their_own_task_rules_without_the_answer_contract() {
    for task in ["shorter", "giveexample", "recap"] {
        let system = crate::context_manager::build_focused_system_prompt(&profiles()[1], task);
        assert!(!system.contains("ANSWER EVIDENCE CONTRACT"), "{task}");
    }
}

/// Live battery 2026-11-13: a reminder naming "availability or a commitment" turned
/// "What are your salary expectations?" and "When could you start?" into "I can't
/// confirm…" instead of a fill-in cue. The reminder names the cue, not the commitment rule.
#[test]
fn the_recency_reminder_points_a_missing_personal_fact_to_its_cue() {
    let (_, user) = answer(&profiles()[0], "What are your salary expectations?");
    let reminder = &user[user.find("BEFORE YOU ANSWER").unwrap()..];
    assert!(reminder.contains("«your …» cue"), "{reminder}");
    assert!(!reminder.contains("availability or a commitment"), "{reminder}");
}

/// Live battery 2026-11-13: "Have you worked with Kafka?" got "I cannot confirm
/// whether I have worked with Kafka", and a chip said it had no information about the
/// user's own project. The user always knows their own past; one rule says so for
/// every answer and chip, in both forms of the policy.
#[test]
fn the_user_never_doubts_their_own_past() {
    for profile in [&profiles()[0], &profiles()[1]] {
        let policy = crate::answer_preferences::missing_details_policy(profile);
        assert!(policy.contains("The user knows their own past"), "{policy}");
        let chip = crate::context_manager::build_focused_system_prompt(profile, "moretechnical");
        assert!(chip.contains("The user knows their own past"), "chip");
    }
}

/// Live battery 2026-11-13: "Can you send me the notes after this?" got "Could you
/// confirm who should send the notes?", copied from the named-request example.
#[test]
fn a_request_without_a_name_is_put_to_the_user() {
    let system = build_system_prompt(&profiles()[3]);
    assert!(system.contains("A request without a name"), "{system}");
}

/// Live battery 2026-11-13: "Have you used Terraform?" still got "I can't confirm my
/// Terraform experience yet" with the own-past rule only in the policy. The rule's crux
/// is repeated in the last-read reminder.
#[test]
fn the_recency_reminder_says_the_user_knows_their_own_past() {
    let (_, user) = answer(&profiles()[1], "Have you used Terraform?");
    let reminder = &user[user.find("BEFORE YOU ANSWER").unwrap()..];
    assert!(reminder.contains("you know your own past"), "{reminder}");
}

// ── Cue economy (2026-11-14) ─────────────────────────────────────────────────────
// Live: "Tell me about a project you're proud of" with an empty profile came back as a
// form to fill in, 3 to 5 cues in 10 of 10 answers across five tones ("The project I'm
// proudest of is «…». My role was «…». The result was «…»."). The prompt itself taught
// the form: its example had a cue per sentence and "each part the question asks for gets
// its own sentence and cue". A speaker cannot fill five slots while talking.

fn cue_count(text: &str) -> usize {
    text.matches('«').count()
}

/// The valid cue-answer examples in the system prompt (not the marked-draft one, which
/// is a different form), each cut at the end of its answer.
fn label_examples(system: &str) -> Vec<String> {
    let start = system.find("CUE ANSWER EXAMPLE").expect("example present");
    let section = &system[start..];
    let end = section.find("Supplied facts that answer").unwrap_or(section.len());
    let section = &section[..end];
    let section = section.split("Background supplied").next().unwrap();
    section
        .split("Valid:")
        .skip(1)
        .map(|piece| {
            let cut = ["Invalid:", "\n", "Another speech", "Illustrations", "Each part", "A cue goes"]
                .iter()
                .filter_map(|m| piece.find(m))
                .min()
                .unwrap_or(piece.len());
            piece[..cut].to_string()
        })
        .collect()
}

#[test]
fn a_cue_example_never_has_more_than_two_cues() {
    for profile in profiles() {
        let (system, _) = answer(&profile, WEEKEND);
        let examples = label_examples(&system);
        assert!(!examples.is_empty(), "{:?}", profile.meeting_type);
        for example in examples {
            assert!(cue_count(&example) <= 2, "{:?}: {example}", profile.meeting_type);
        }
    }
}

#[test]
fn the_prompt_does_not_ask_for_a_cue_per_part_of_the_question() {
    for profile in profiles() {
        let (system, user) = answer(&profile, WEEKEND);
        let all = format!("{system}{user}");
        for old in ["gets its own sentence and its own cue", "gets its own sentence and cue", "gets its own finished sentence and cue"] {
            assert!(!all.contains(old), "{old}");
        }
    }
    let policy = crate::answer_preferences::missing_details_policy(&profiles()[0]);
    assert!(policy.contains("no more than two cues"), "{policy}");
    assert!(policy.contains("neither a sentence nor a cue"), "{policy}");
}

#[test]
fn words_around_a_cue_may_state_a_stance_but_never_an_event() {
    let policy = crate::answer_preferences::missing_details_policy(&profiles()[0]);
    assert!(policy.contains("a stance"), "{policy}");
    assert!(policy.contains("no event, action taken"), "{policy}");
}

#[test]
fn a_free_time_answer_is_shown_as_never_a_cue() {
    let (system, _) = answer(&profiles()[0], WEEKEND);
    assert!(system.contains("Invalid: I have «your free time"), "{system}");
}

/// The change replaces wording, it does not add rules: the answer prompt must not grow
/// beyond 1.5% (about 40 tokens, all in the cached system prompt). Sizes before the change
/// (bytes), same question: system 13214/13163/11786/12994, user 2329 (+110 allowed for the recency line below).
#[test]
fn the_cue_economy_change_does_not_make_the_prompt_larger() {
    let before = [13214usize, 13163, 11786, 12994];
    for (profile, limit) in profiles().into_iter().zip(before) {
        let (system, user) = answer(&profile, "Tell me about a project you're proud of.");
        assert!(system.len() <= limit + limit * 3 / 200, "{:?} system {} > {limit}", profile.meeting_type, system.len());
        assert!(user.len() <= 2329 + 110, "{:?} user {}", profile.meeting_type, user.len());
    }
}

/// Live battery 2026-11-14 (after the policy and example were rewritten): still 4 to 5
/// cues in 112 of 112 open-question answers. The mode block told the model "Target
/// about 3-5 sentences" for a question with nothing to say about the user, so it filled
/// the target with a cue per sentence. The last-read line says the target is a ceiling.
#[test]
fn the_length_target_is_a_ceiling_when_most_of_the_answer_would_be_missing_facts() {
    for profile in profiles() {
        let (_, user) = answer(&profile, "Tell me about a project you're proud of.");
        let mode = &user[..user.find("Other speaker asked").unwrap()];
        assert!(mode.contains("ceiling, not a quota"), "{:?}: {mode}", profile.meeting_type);
        assert!(mode.contains("no more than two"), "{:?}: {mode}", profile.meeting_type);
    }
}

/// Live final battery 2026-11-15: "Stronger result" led with the missing result as a
/// fragment of its own ("«Your outcome for the business»."). The task now says a cue is a
/// slot inside a spoken sentence and wraps only the missing fact.
#[test]
fn the_stronger_result_task_puts_a_missing_result_inside_a_spoken_sentence() {
    let task = crate::focused_answer::focused_task_instruction("strongerresult".into());
    assert!(task.contains("inside a full spoken sentence"), "{task}");
    assert!(task.contains("never alone"), "{task}");
}

/// Live chip battery 2026-11-15: "Shorter" turned a cue answer into the interviewer's own
/// words ("Tell me about «your disagreement»…"), and "More technical" on a personal story
/// with no technical fact put the task's own words in cues ("«the mechanism or
/// implementation choice»"). Both controls say what they must not become.
#[test]
fn shorter_never_becomes_a_question_or_someone_elses_words() {
    let task = crate::focused_answer::focused_task_instruction("shorter".into());
    assert!(task.contains("never turn it into a question"), "{task}");
}

#[test]
fn more_technical_keeps_a_personal_story_that_has_no_technical_fact_and_never_cues_the_task() {
    let task = crate::focused_answer::focused_task_instruction("moretechnical".into());
    assert!(task.contains("personal story"), "{task}");
    assert!(task.contains("never a cue that names this task"), "{task}");
}

/// Live chip battery 2026-11-15: "Shorter" turned a general stance ("I value work that solves
/// a real problem") into a claim about the user's own project ("…because it solved a real
/// problem"), and "Give example" answered a question about the user's own past with a
/// hypothetical ("if a project involves…"). Each control now says what it may not do.
#[test]
fn shorter_never_turns_a_general_statement_into_a_claim_about_the_users_own_work() {
    let task = crate::focused_answer::focused_task_instruction("shorter".into());
    assert!(task.contains("general statement"), "{task}");
}

#[test]
fn give_example_never_replaces_the_users_own_past_with_a_hypothetical() {
    let task = crate::focused_answer::focused_task_instruction("giveexample".into());
    assert!(task.contains("never replace"), "{task}");
    assert!(task.contains("hypothetical"), "{task}");
}

/// Live answer-box battery 2026-11-15: "say it in Spanish" was answered in English once in
/// two runs, because the answer language line (set to English) sits after the note. A
/// language the user names in their own note wins over the answer-language setting.
#[test]
fn a_language_named_in_a_note_wins_over_the_answer_language() {
    let task = crate::focused_answer::focused_task_instruction("note".into());
    assert!(task.contains("names a language"), "{task}");
}

/// Chip battery 2026-11-15: "Shorter" returned [[KEEP]] on answers of two or more sentences
/// (5 of 20), so tapping it did nothing. Shorter shortens; only a one-sentence answer is kept.
#[test]
fn shorter_only_keeps_a_single_short_sentence() {
    let task = crate::focused_answer::focused_task_instruction("shorter".into());
    assert!(task.contains("Two or more sentences are always shortened"), "{task}");
}

#[test]
fn a_rejected_result_says_it_could_not_do_it_safely_not_that_there_was_nothing_to_add() {
    assert_eq!(crate::output_contract::focused_keep_notice("unsupported".into()), "Couldn't do that safely — kept your answer");
}
