//! A drafted interview answer (assumed parts marked «…») against the whole
//! pipeline: the prompt that asks for it, the guard that keeps it modest, and every
//! validator an answer passes on its way to the screen.
use crate::context_manager::{build_system_prompt, ContextManager};
use crate::models::*;
use crate::response_refinement::*;

const RESUME: &str = "Backend engineer at Northstar Commerce. Python, Redis. Led the checkout project with a team of four; failed orders fell from 4% to 1.5%.";
const DRAFT: &str = "On the checkout project, a teammate and I disagreed about «whether to release the change all at once or in steps». I «suggested we try it with a small group first», and «we agreed to roll it out step by step».";
const QUESTION: &str = "Describe a time you disagreed with a teammate and how you handled it.";

fn profile(meeting: MeetingType, resume: &str, extra: &str) -> UserProfile {
    UserProfile { meeting_type: meeting, resume_text: resume.into(), extra_context: extra.into(), ..UserProfile::default() }
}
fn turn(text: &str) -> ConversationTurn {
    let mut t = ConversationTurn::new(SpeakerLabel::Interviewer, text.into(), 1.0);
    t.utterance_intent = UtteranceIntent::Question;
    t.question_category = QuestionCategory::Behavioral;
    t
}
fn user_prompt(p: &UserProfile, question: &str) -> String {
    ContextManager::new().build_prompt_for_turn(turn(question), p, vec![], String::new())
}
fn finalize(answer: &str, question: &str, p: &UserProfile) -> String {
    crate::response_text_processor::finalize_response_text(answer.into(), turn(question), p.clone(), None)
}

// MARK: - The three cases reach the prompt for the right profile states

#[test]
fn the_three_case_rule_is_sent_to_an_interview_profile_with_background_in_both_prompts() {
    for p in [profile(MeetingType::Interview, RESUME, ""), profile(MeetingType::Interview, "", "I like calm teams.")] {
        let system = build_system_prompt(&p);
        let user = user_prompt(&p, QUESTION);
        for text in [&format!("{system}\n{user}")] { // sent once, in the system prompt
            assert!(text.contains("1. The supplied facts contain it: answer from them, unmarked"), "{text}");
            assert!(text.contains("draft a complete, speakable answer anchored in the real background"), "{text}");
            assert!(text.contains("Write each assumed part as finished ordinary speech inside «…»"), "{text}");
            assert!(text.contains("3. Never assumed, whatever the profile holds"), "{text}");
            assert!(text.contains("money including salary expectation"), "{text}");
            assert!(text.contains("no blaming or belittling a colleague, manager, client or employer"), "{text}");
            assert!(text.contains("small, common and recoverable"), "{text}");
            assert!(text.contains("marking only the assumed words, with the sentence's punctuation outside the mark and no mark spanning two sentences"), "{text}");
            assert!(text.contains("Never contradict or upgrade the profile"), "{text}");
            assert!(text.contains("neither claim nor deny it"), "{text}");
            // Earlier fixes stay.
            assert!(text.contains("no claim that the user lacks an example") && text.contains("no offer to say more") && text.contains("no mention of cues, missing details"), "{text}");
        }
        // Side by side in one example, with the invalid forms.
        assert!(system.contains("No background supplied. Valid: The disagreement was about «what you disagreed on»"), "{system}");
        assert!(system.contains("a teammate and I disagreed about «whether to release the change all at once or in steps»"), "{system}");
        assert!(system.contains("Invalid: a mark with a digit, money, date, or a name or tool the profile lacks"), "{system}");
        assert!(system.contains("Invalid: a mark that blames someone"), "{system}");
        assert!(system.contains("Invalid: a mark that swallows the full stop or spans two sentences"), "{system}");
        assert!(system.contains("Invalid: I don't have an example."), "{system}");
    }
}

#[test]
fn an_empty_profile_keeps_todays_label_cue_policy_and_example() {
    let p = profile(MeetingType::Interview, "", "");
    let system = build_system_prompt(&p);
    let user = user_prompt(&p, QUESTION);
    for text in [&format!("{system}\n{user}")] { // sent once, in the system prompt
        assert!(text.contains("put a cue only where the missing fact goes"), "{text}");
        assert!(!text.contains("draft a complete") && !text.contains("assumed part"), "{text}");
    }
    assert!(system.contains("«what you disagreed on»") && system.contains("NO PERSONAL BACKGROUND WAS PROVIDED"));
    assert!(!system.contains("Background supplied"), "{system}");
}

#[test]
fn other_meeting_types_keep_label_cues_even_with_a_resume() {
    // A drafted personal anecdote is rarely wanted on a client call, in a business
    // meeting or in a casual chat; the meeting-type contexts already forbid one.
    for meeting in [MeetingType::SalesCall, MeetingType::CustomerSupport, MeetingType::BusinessMeeting, MeetingType::Casual, MeetingType::Presentation, MeetingType::Brainstorming, MeetingType::Unknown] {
        let p = profile(meeting, RESUME, "");
        let system = build_system_prompt(&p);
        let user = user_prompt(&p, QUESTION);
        for text in [&format!("{system}\n{user}")] { // sent once, in the system prompt
            assert!(text.contains("put a cue only where the missing fact goes"), "{meeting:?}: {text}");
            assert!(!text.contains("draft a complete") && !text.contains("assumed part"), "{meeting:?}: {text}");
        }
        assert!(!system.contains("Background supplied"), "{meeting:?}");
        assert!(system.contains("CUE ANSWER EXAMPLE"), "{meeting:?}");
    }
}

#[test]
fn extraction_chips_never_get_the_drafting_rule() {
    let p = profile(MeetingType::Interview, RESUME, "");
    for task in ["recap", "decision", "action"] {
        let plan = ContextManager::new().build_focused_answer(
            crate::focused_answer::FocusedAnswerInput { task: task.into(), turn: turn("Anything else?"), profile: p.clone(),
                previous_response: "Sounds good.".into(), note: String::new(), note_language: None, answer_language: "en".into() },
            crate::focused_answer::FocusedAnswerContext { pinned_turns: vec![], screen_context: String::new(), references: None, reference_query_vector: None, has_image: false });
        let system = &plan.system_instruction;
        assert!(!system.contains("draft a complete") && !system.contains("CUE ANSWER EXAMPLE") && !system.contains("assumed part"), "{task}: {system}");
    }
}

// MARK: - Policy length

/// The label form is the old policy plus the skills-clause fix and fits the old pin.
/// The three-case form carries the whole rule and its limits and cannot: it is raised
/// deliberately to 2550, then 2700 for the commitment-request case (it was 1987 for one rule; the new one has a drafting case, its
/// four limits and the never-assumed list). The prompt text paid for elsewhere: see
/// `the_with_resume_prompts_grew_by_less_than_the_text_removed_elsewhere`.
#[test]
fn policy_length_pins() {
    // Both grew by the stakes rule (≈590 chars) that now heads the policy, which is
    // sent once instead of twice, so the prompt itself got shorter.
    const LABEL_PIN: usize = 3200; // + own-past rule (≈230) + cue-economy rule (≈160, 2026-11-14)
    const DRAFT_PIN: usize = 3550;
    let label = crate::answer_preferences::missing_details_policy(&profile(MeetingType::Interview, "", ""));
    let draft = crate::answer_preferences::missing_details_policy(&profile(MeetingType::Interview, RESUME, ""));
    assert!(label.chars().count() <= LABEL_PIN, "{}", label.chars().count());
    assert!(draft.chars().count() <= DRAFT_PIN, "{}", draft.chars().count());
    assert!(draft.chars().count() > LABEL_PIN, "the pin was raised for a reason (the rule has three cases and its limits): {}", draft.chars().count());
}

// MARK: - Skills clause wording (the "I haven't described any Kubernetes work" defect)

#[test]
fn the_skills_clause_forbids_talk_about_the_profile_in_both_forms() {
    for p in [profile(MeetingType::Interview, "", ""), profile(MeetingType::Interview, RESUME, "")] {
        let policy = crate::answer_preferences::missing_details_policy(&p);
        assert!(policy.contains("neither claim nor deny it") && policy.contains("closest real experience supplied"), "{policy}");
        assert!(policy.contains("pick it up quickly"), "{policy}");
        assert!(policy.contains("never mentioning what was described, provided, mentioned or listed"), "{policy}");
    }
}

// MARK: - The guard through finalize_response_text

#[test]
fn a_clean_draft_goes_through_finalize_untouched() {
    let p = profile(MeetingType::Interview, RESUME, "");
    assert_eq!(finalize(DRAFT, QUESTION, &p), DRAFT);
}

#[test]
fn a_violating_span_becomes_a_neutral_cue_and_the_rest_of_the_answer_stays() {
    let p = profile(MeetingType::Interview, RESUME, "");
    let bad = "On the checkout project, a teammate and I disagreed about «whether to release in two weeks or in steps». I «moved the pipeline to Jenkins», and «we agreed to roll it out step by step».";
    assert_eq!(
        finalize(bad, QUESTION, &p),
        // The first mark is named for what it replaces ("disagreed about"). The second
        // sentence has a bad mark that cannot be named, and the answer stands without it.
        "On the checkout project, a teammate and I disagreed about «what it was about»."
    );
}

#[test]
fn nothing_changes_for_an_empty_profile_or_a_meeting_that_is_not_an_interview() {
    let empty = profile(MeetingType::Interview, "", "");
    let story = "The disagreement was about «what you disagreed on». My view was «your view». I handled it by «what you did», and it ended with «how it ended».";
    assert_eq!(finalize(story, QUESTION, &empty), story);
    let call = profile(MeetingType::SalesCall, RESUME, "");
    let odd = "I «moved the pipeline to Jenkins in 2 weeks».";
    assert_eq!(finalize(odd, QUESTION, &call), odd);
}

#[test]
fn checkable_fact_questions_keep_their_label_cue_with_a_resume() {
    let p = profile(MeetingType::Interview, RESUME, "");
    for (q, a) in [
        ("What are your salary expectations?", "My expectation is «your salary expectation»."),
        ("What's your notice period?", "My notice period is «your notice period»."),
        ("Do you hold any certifications?", "I hold «your certification, if any»."),
    ] {
        assert_eq!(finalize(a, q, &p), a, "{q}");
    }
    // A salary figure inside a mark is still caught; one outside is the existing fact check's.
    assert_eq!(finalize("My expectation is «around $90k».", "What are your salary expectations?", &p), "My expectation is «your version».");
}

// MARK: - Every validator an answer passes on its way to the screen

#[test]
fn no_validator_rejects_strips_or_mangles_a_drafted_answer() {
    use crate::response_quality::validate_response_quality;
    let p = profile(MeetingType::Interview, RESUME, "");
    let t = turn(QUESTION);
    let policy = crate::resolve_adaptive_policy(t.clone(), p.clone(), "en".into());

    // Text-level: sanitizer (placeholder / source-talk), invalid-output, finalize, fit.
    assert_eq!(crate::response_sanitizer::sanitize_response_output(DRAFT.into()), DRAFT);
    assert!(!crate::response_text_processor::is_invalid_generated_output(DRAFT.into()));
    assert_eq!(finalize(DRAFT, QUESTION, &p), DRAFT);
    let fitted = crate::response_text_processor::fit_response_to_policy(DRAFT.into(), t.clone(), p.clone(), policy.clone());
    assert!(fitted.contains("«whether to release the change all at once or in steps»") && fitted.contains("«we agreed to roll it out step by step»"), "{fitted}");
    assert_eq!(crate::response_text_processor::truncate_to_last_complete_sentence(DRAFT.into()), DRAFT);
    assert!(!crate::response_relevance::has_text_integrity_issues(DRAFT));
    assert!(!crate::response_relevance::is_likely_generic_off_topic(DRAFT, QUESTION, Some("en".into())));
    assert!(!crate::response_quality::quality_is_likely_cut_off(DRAFT.into(), 4, false, false, false));

    // Quality score (depth, naturalness, relevance, truncation) and grounding.
    let quality = validate_response_quality(DRAFT.into(), QUESTION.into(), policy.min_words as i32, policy.max_words as i32, policy.band, policy.is_brief, false, Some("en".into()), None, 0.85);
    assert!(!quality.requires_replacement(), "{quality:?}");
    assert_eq!(crate::response_quality::grounding_penalty(DRAFT.into(), RESUME.into()), 0.0);

    // Profile-fact gate: the draft states no figure of its own, so it is no conflict.
    assert!(!crate::response_quality::has_profile_fact_conflict(DRAFT.into(), QUESTION.into(), RESUME.into(), String::new()));

    // Refinement: nothing to retry, and the verdict delivers it (the clients skip the
    // depth check for text containing «, so needs_more_depth is false).
    let rt = RefinementTurn { question: QUESTION.into(), expected_language: Some("en".into()), meeting_type: p.meeting_type, utterance_intent: t.utterance_intent, question_category: t.question_category, band: policy.band, min_words: policy.min_words };
    let answer = RefinementAnswer { text: DRAFT.into(), quality, needs_more_depth: false, has_profile_fact_conflict: false, shown_to_user: false };
    assert_eq!(plan_refinement(answer.clone(), rt.clone(), true), RefinementPlan::Proceed);
    assert_eq!(refinement_verdict(answer, rt), RefinementVerdict::Deliver);
}

#[test]
fn an_unmarked_invented_claim_is_still_a_profile_fact_conflict() {
    // The guard only looks inside marks; outside them the existing check stands.
    let outside = "On the checkout project we cut failed orders by 60%. I «suggested we try it with a small group first».";
    assert!(crate::response_quality::has_profile_fact_conflict(outside.into(), QUESTION.into(), RESUME.into(), String::new()));
    let p = profile(MeetingType::Interview, RESUME, "");
    assert_eq!(finalize(outside, QUESTION, &p), outside, "the guard does not rewrite outside the marks");
}

// MARK: - fill_in_cues

#[test]
fn the_report_lists_blanks_and_leaves_drafted_clauses_out() {
    let cues = crate::answer_preferences::fill_in_cues(vec![
        DRAFT.into(),
        "My notice period is «your notice period». I hold «your certification, if any».".into(),
        "The disagreement was about «what you disagreed on». I «your version».".into(),
    ]);
    assert_eq!(cues, vec!["your notice period", "your certification, if any", "what you disagreed on", "your version"]);
}

// MARK: - Live fixtures: the model writes the full stop INSIDE the mark

const LIVE_A: &str = "While analyzing the spring product launch, «I initially focused too much on the overall email results and did not break them down enough to see which parts of the campaign were performing differently. I went back to the analysis and separated the results into clearer comparisons. That taught me to check the level of detail needed before drawing conclusions.»";
const LIVE_B: &str = "My biggest weakness is «sometimes spending too much time refining an analysis before sharing the main takeaway». In my work on the weekly sales dashboard and the spring product launch email analysis, «I have been working on balancing careful detail with clear, timely communication». «I now focus first on the main question and the level of detail needed to answer it.»";
const LIVE_C: &str = "I make a point of working through differences in a respectful, practical way. «My manager and I had different views about how much detail to include in an analysis.» «I asked what information would be most useful, then shared my reasoning and worked with my manager to agree on a clear approach.» «your version»";

fn tell_cut_off(text: &str) -> Vec<String> {
    let mut found = Vec::new();
    for signal in [4, 6, 8, 12, 24] {
        if crate::response_quality::quality_is_likely_cut_off(text.into(), signal, false, false, false) { found.push(format!("cut_off@{signal}")); }
    }
    found
}

#[test]
fn a_closing_mark_is_transparent_to_every_sentence_end_check() {
    for (name, text) in [("A", LIVE_A), ("B", LIVE_B)] {
        assert!(tell_cut_off(text).is_empty(), "{name}: {:?}", tell_cut_off(text));
        assert!(crate::response_refinement::is_complete_short_answer(text), "{name}");
        assert_eq!(crate::response_text_processor::truncate_to_last_complete_sentence(text.into()), text, "{name}");
        assert_eq!(crate::response_refinement::trim_shown_answer(text.into(), 20, 6).as_deref(), Some(text), "{name}");
        let turn = RefinementTurn { question: QUESTION.into(), expected_language: Some("en".into()), meeting_type: MeetingType::Interview, utterance_intent: UtteranceIntent::Question, question_category: QuestionCategory::Behavioral, band: crate::response_quality::ResponseBand::Standard, min_words: 60 };
        assert_eq!(crate::response_refinement::finish_shown_answer(text.into(), turn.clone()), text, "{name}");
        let quality = crate::response_quality::validate_response_quality(text.into(), QUESTION.into(), 60, 120, crate::response_quality::ResponseBand::Standard, false, false, Some("en".into()), None, 0.85);
        for shown in [false, true] {
            let answer = RefinementAnswer { text: text.into(), quality: quality.clone(), needs_more_depth: false, has_profile_fact_conflict: false, shown_to_user: shown };
            assert_eq!(refinement_verdict(answer, turn.clone()), RefinementVerdict::Deliver, "{name} shown={shown}");
        }
    }
}

const MARKETING: &str = "Marketing analyst. Built the weekly sales dashboard and the spring product launch email analysis. Excel, SQL.";

fn marketing() -> UserProfile { profile(MeetingType::Interview, MARKETING, "") }

/// The platforms call finalize and then judge the result; so does this.
fn judged(text: &str, question: &str) -> (String, RefinementVerdict) {
    use crate::response_quality::{validate_response_quality, ResponseBand};
    let p = marketing();
    let t = turn(question);
    let finalized = finalize(text, question, &p);
    let policy = crate::resolve_adaptive_policy(t.clone(), p.clone(), "en".into());
    let quality = validate_response_quality(finalized.clone(), question.into(), policy.min_words as i32, policy.max_words as i32, policy.band, policy.is_brief, false, Some("en".into()), None, 0.85);
    let rt = RefinementTurn { question: question.into(), expected_language: Some("en".into()), meeting_type: MeetingType::Interview, utterance_intent: UtteranceIntent::Question, question_category: QuestionCategory::Behavioral, band: ResponseBand::Standard, min_words: policy.min_words };
    let answer = RefinementAnswer { text: finalized.clone(), quality, needs_more_depth: false, has_profile_fact_conflict: false, shown_to_user: false };
    (finalized, refinement_verdict(answer, rt))
}

#[test]
fn the_live_answers_survive_the_pipeline_whole_with_the_stop_outside_the_marks() {
    for (name, text, q) in [("A", LIVE_A, "Tell me about a time you made a mistake."), ("B", LIVE_B, "What is your biggest weakness?"), ("C", LIVE_C, "Tell me about a disagreement with your manager.")] {
        let (finalized, verdict) = judged(text, q);
        assert_eq!(verdict, RefinementVerdict::Deliver, "{name}: {finalized}");
        assert!(tell_cut_off(&finalized).is_empty(), "{name}: {finalized}");
        assert!(!finalized.contains("«your version»") || name == "C", "{name}: a good mark was rejected: {finalized}");
        assert!(!finalized.contains(".»"), "{name}: {finalized}");
        assert!(!crate::assumed_parts::has_unbalanced_marks(&finalized), "{name}");
        // Every sentence of A, B and C is still there, word for word.
        for sentence in text.split(['.', '»']).map(|s| s.trim_matches(|c: char| c == '«' || c.is_whitespace())).filter(|s| s.split_whitespace().count() > 6) {
            assert!(finalized.contains(sentence), "{name}: lost {sentence:?} in {finalized}");
        }
    }
}

#[test]
fn a_good_sentence_opened_by_an_ordinary_word_is_never_rejected() {
    // False positives would delete a good sentence: none of these openers is a name.
    for opener in ["Ultimately we agreed on a short summary first", "Together we chose to share the main takeaway first", "After that I asked what detail would help most", "Afterwards I checked the numbers once more", "Instead I proposed a small pilot", "Overall it made our weekly review clearer"] {
        let text = format!("My manager and I had different views on the level of detail in an analysis. «{opener}.» «I now check the level of detail first».");
        let (finalized, _) = judged(&text, "Tell me about a disagreement with your manager.");
        assert!(finalized.contains(&format!("«{opener}»")), "{opener}: {finalized}");
    }
}

#[test]
fn a_lone_rejected_sentence_is_removed_not_left_as_an_unspeakable_label() {
    let text = "My manager and I had different views about how much detail an analysis needs. «I asked what would be most useful, then shared my reasoning.» «We settled it within 3 weeks.»";
    let (finalized, verdict) = judged(text, "Tell me about a disagreement with your manager.");
    assert_eq!(finalized, "My manager and I had different views about how much detail an analysis needs. «I asked what would be most useful, then shared my reasoning».");
    assert_eq!(verdict, RefinementVerdict::Deliver);
    assert!(!finalized.contains("«your version»"));
}

#[test]
fn truncation_never_cuts_inside_a_mark() {
    let t = crate::response_text_processor::truncate_to_last_complete_sentence;
    // Cut text with an unclosed mark: back to the last sentence end outside any mark.
    assert_eq!(t("I started simple. «I then split the results by segment. That taught".into()), "I started simple.");
    assert_eq!(t("«I split the results. I compared them».".into()), "«I split the results. I compared them».");
    assert_eq!(t("I compared them. «I then compared them again".into()), "I compared them.");
    assert_eq!(t("«only a mark that never closes and has no stop".into()), "only a mark that never closes and has no stop");
    // A text that already ends ".»" is whole.
    assert_eq!(t(LIVE_A.into()), LIVE_A);
}

#[test]
fn an_unclosed_mark_is_a_cut_off_and_a_finished_one_is_not() {
    assert!(!tell_cut_off(LIVE_C).contains(&"cut_off@4".to_string()), "C ends in a complete mark with no stop");
    let cut = "While analyzing the spring product launch, «I initially focused too much on the overall email results and did not break them down enough to see which";
    assert!(!tell_cut_off(cut).is_empty());
}

#[test]
fn compaction_keeps_marks_whole() {
    let policy = crate::resolve_adaptive_policy(turn(QUESTION), marketing(), "en".into());
    let long = format!("{LIVE_A} {LIVE_B} {LIVE_B} {LIVE_B}");
    let fitted = crate::response_text_processor::fit_response_to_policy(long, turn(QUESTION), marketing(), policy);
    assert!(!crate::assumed_parts::has_unbalanced_marks(&fitted), "{fitted}");
    assert!(crate::assumed_parts::ends_on_sentence_end(&fitted), "{fitted}");
}
