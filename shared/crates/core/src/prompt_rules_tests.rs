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
