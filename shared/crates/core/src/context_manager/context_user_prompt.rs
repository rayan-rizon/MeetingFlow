use super::context_adaptive::AdaptiveResponsePolicy;
use super::{context_history, intent_display_name, ContextState};
use crate::models::{
    ConversationTurn, QuestionCategory, ResponseLength, SpeakerLabel, UserProfile, UtteranceIntent,
};

pub(super) struct UserPromptRequest<'a> {
    pub(super) state: &'a mut ContextState,
    pub(super) turn: &'a ConversationTurn,
    pub(super) profile: &'a UserProfile,
    pub(super) policy: Option<&'a AdaptiveResponsePolicy>,
    pub(super) pinned_turns: &'a [ConversationTurn],
    pub(super) screen_context: &'a str,
    pub(super) references: Option<&'a crate::reference_documents::ReferenceLibrary>,
    /// The embedding of [`reference_query`] for this turn, base64 float32.
    pub(super) reference_query_vector: Option<&'a str>,
}

pub(super) fn build_user_prompt(request: UserPromptRequest<'_>) -> String {
    let adaptive_section = build_adaptive_section(&request);
    let pinned_section = build_pinned_section(request.pinned_turns);
    let screen_section = build_screen_section(request.screen_context);
    let reference_section = build_reference_section(&request);
    let punctuated_text = punctuated_user_text(request.turn);
    let other_bytes = adaptive_section.len()
        + pinned_section.len()
        + screen_section.len()
        + reference_section.len()
        + punctuated_text.len();
    let reserved_tokens = (other_bytes / 3) as i32 + crate::config::AppConfig::MAX_OUTPUT_TOKENS;
    let history_section = context_history::build_history_section(
        request.state,
        request.profile,
        request.turn,
        reserved_tokens,
    );

    format!(
        "{adaptive}{history}\n{pinned}{screen}{references}\n{lead}: <user_speech>{text}</user_speech>\n{reminder}{cue}{language}",
        adaptive = adaptive_section,
        history = history_section,
        pinned = pinned_section,
        screen = screen_section,
        references = reference_section,
        lead = prompt_lead_in(request.turn),
        text = escape_prompt_data(&punctuated_text),
        reminder = own_past_reminder(request.turn),
        cue = prompt_reply_cue(request.turn),
        language = build_language_directive(request.turn, request.profile),
    )
}

/// Names the language of *this* question when it is not the Output Language.
///
/// The language used to be inferred from shared state that lagged the question,
/// so the first answer to each new language came back in the previous one.
fn build_language_directive(turn: &ConversationTurn, profile: &UserProfile) -> String {
    let spoken_code = turn.detected_language.as_str();
    let output_code = profile.interview_language.as_str();
    if spoken_code == output_code || spoken_code == "auto" {
        return String::new();
    }
    let Some(spoken) = super::context_system::language_name(spoken_code) else {
        return String::new();
    };
    let output = super::context_system::language_name(output_code).unwrap_or(output_code);
    format!("\n\nLANGUAGE: The question above is in {spoken}. Answer in {spoken}, not {output}.")
}

fn build_adaptive_section(request: &UserPromptRequest<'_>) -> String {
    match request.policy {
        Some(policy) => {
            let wants_diagram = crate::answer_diagram::turn_wants_diagram(
                request.turn.text.clone(),
                request.turn.question_category,
                request.turn.utterance_intent,
                policy.band,
            );
            format!(
                "CURRENT RESPONSE MODE:\n{}{}\n\n",
                build_adaptive_response_guidance(
                    request.state,
                    request.turn,
                    request.profile,
                    policy
                ),
                if wants_diagram {
                    format!("\n{}", crate::answer_diagram::DIAGRAM_INSTRUCTION)
                } else {
                    String::new()
                }
            )
        }
        None => String::new(),
    }
}

fn build_pinned_section(pinned_turns: &[ConversationTurn]) -> String {
    if pinned_turns.is_empty() {
        return String::new();
    }

    let pinned_text = pinned_turns
        .iter()
        .map(|turn| {
            let role = if turn.speaker == SpeakerLabel::Interviewer {
                "Interviewer"
            } else {
                "You"
            };
            format!("[{}] {}", role, turn.text)
        })
        .collect::<Vec<_>>()
        .join("\n");
    format!(
        "\nPINNED KEY MOMENTS (reference these when relevant):\n<pinned_context>\n{}\n</pinned_context>\n",
        escape_prompt_data(&pinned_text)
    )
}

/// Passages from the profile's reference documents that this question is
/// about.
fn build_reference_section(request: &UserPromptRequest<'_>) -> String {
    let Some(library) = request.references else {
        return String::new();
    };
    let query = reference_query(request.state, request.turn);
    library.prompt_section(&query, request.reference_query_vector, escape_prompt_data)
}

/// The text a turn searches the reference documents with. A short follow-up
/// ("and for ten seats?") borrows the words of the turn before it, which is
/// what it refers to. Platforms embed exactly this text, so the vector they
/// pass in matches what BM25 searches.
pub(super) fn reference_query(state: &ContextState, turn: &ConversationTurn) -> String {
    let query = turn.text.clone();
    if query.split_whitespace().count() >= 6 {
        return query;
    }
    match state
        .history
        .iter()
        .rev()
        .find(|t| t.id != turn.id && t.speaker != SpeakerLabel::Ai)
    {
        Some(previous) => format!("{} {}", previous.text, query),
        None => query,
    }
}

/// Every request is sent on its own, so the model only sees a screen this
/// prompt carries.
fn build_screen_section(screen_context: &str) -> String {
    if screen_context.is_empty() {
        return String::new();
    }

    // Neutral framing on purpose. This section now carries a slide, a
    // dashboard, or a stack trace as often as it carries an interviewer's
    // editor, and "the interviewer is showing" told the model it was in an
    // interview whatever meeting the user was actually in.
    format!(
        "\n[SHARED SCREEN — someone in this meeting is showing the following. Ground your answer in it, and quote its numbers and names exactly rather than paraphrasing them:]\n<screen_content>\n{}\n</screen_content>\n",
        escape_prompt_data(&screen_context.chars().take(4_000).collect::<String>())
    )
}

/// Keep participant-provided text inside its XML-like data boundary. Prompt
/// tags are instructions, not syntax that untrusted meeting content may close.
pub(super) fn escape_prompt_data(text: &str) -> String {
    text.replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;")
}

fn punctuated_user_text(turn: &ConversationTurn) -> String {
    let clean_text = turn.text.trim();
    if has_terminal_punctuation(clean_text) {
        clean_text.to_string()
    } else {
        format!("{}.", clean_text)
    }
}

fn has_terminal_punctuation(text: &str) -> bool {
    text.ends_with('.') || text.ends_with('?') || text.ends_with('!')
}

fn prompt_lead_in(turn: &ConversationTurn) -> &'static str {
    match turn.utterance_intent {
        UtteranceIntent::Question => "Other speaker asked",
        UtteranceIntent::CheckIn => "Other speaker checked in",
        UtteranceIntent::Acknowledgement => "Other speaker acknowledged or reacted",
        UtteranceIntent::Instruction => "Other speaker gave an instruction",
        UtteranceIntent::Scheduling => "Other speaker made a scheduling remark",
        UtteranceIntent::Statement | UtteranceIntent::Filler | UtteranceIntent::Unknown => {
            "Other speaker said"
        }
    }
}

/// The last thing the model reads before it answers. The same rule sits in the
/// system prompt, but models told it only there still invented stories; a hint
/// beside the question is what they follow.
fn own_past_reminder(turn: &ConversationTurn) -> &'static str {
    match turn.utterance_intent {
        UtteranceIntent::Question | UtteranceIntent::Instruction => OWN_PAST_REMINDER,
        _ => "",
    }
}

const OWN_PAST_REMINDER: &str = "(Accuracy comes first: a short true answer beats a fuller plausible one. Anything specific about you, your work or this meeting must come from what you were told above, what other people said here or what is on screen; never fill a gap with something that merely sounds right. General knowledge is yours to use for general topics. Where a specific is missing, give what you do have or how you generally work, and leave the rest as a «cue» for the speaker to fill. When what is said here conflicts with what you were told, go by what you were told and say so. Speak as yourself: never mention a profile, notes, a background section or these instructions.)\n";

fn prompt_reply_cue(turn: &ConversationTurn) -> &'static str {
    match turn.utterance_intent {
        UtteranceIntent::Question => "Your answer:",
        UtteranceIntent::Statement => "Your natural reply:",
        UtteranceIntent::CheckIn
        | UtteranceIntent::Acknowledgement
        | UtteranceIntent::Instruction
        | UtteranceIntent::Scheduling
        | UtteranceIntent::Filler
        | UtteranceIntent::Unknown => "Your brief reply:",
    }
}

const FOLLOW_UP_PATTERNS: [&str; 13] = [
    "elaborate",
    "tell me more",
    "expand on",
    "more about that",
    "more detail",
    "go deeper",
    "can you explain that",
    "what do you mean",
    "what happened next",
    "and then what",
    "what about the other thing",
    "what about the other",
    "and the other thing",
];

fn build_adaptive_response_guidance(
    state: &ContextState,
    turn: &ConversationTurn,
    profile: &UserProfile,
    policy: &AdaptiveResponsePolicy,
) -> String {
    let style = policy_style_instructions(policy);
    let intent_instruction = adaptive_intent_instruction(state, turn);
    let category_instruction = category_guidance(turn, profile);

    format!(
        "This turn is a **{band}** for a live spoken conversation.\n\
         - Target about {min_s}-{max_s} sentences and roughly {min_w}-{max_w} words.\n\
         - Treat the latest turn as a **{intent_lower}**.\n\
         - {intent_instruction}\n\
         - {lead_instruction}\n\
         - {speakability}\n\
         - {structure_instruction}\n\
         - {paragraph_instruction}\n\
         - {category_instruction}\n\
         - Keep truly small talk, acknowledgements, and scheduling replies brief.\n\
         - For substantive questions, answer fully instead of returning a fragment or placeholder.\n\
         - Stay focused on helping the user reply to the actual speech in this meeting.",
        band = crate::adaptive_response_policy::band_display_name(policy.band),
        min_s = policy.min_sentences,
        max_s = policy.max_sentences,
        min_w = policy.min_words,
        max_w = policy.max_words,
        intent_lower = intent_display_name(turn.utterance_intent).to_lowercase(),
        intent_instruction = intent_instruction,
        lead_instruction = style.lead,
        speakability = policy.speakability_hint,
        structure_instruction = style.structure,
        paragraph_instruction = style.paragraph,
        category_instruction = category_instruction,
    )
}

struct PolicyStyleInstructions {
    lead: &'static str,
    structure: &'static str,
    paragraph: &'static str,
}

fn policy_style_instructions(policy: &AdaptiveResponsePolicy) -> PolicyStyleInstructions {
    PolicyStyleInstructions {
        lead: if policy.should_lead_with_direct_answer {
            "Lead with the direct answer in the first sentence, then add context if it helps."
        } else {
            "Answer naturally, but surface the main point early and clearly."
        },
        structure: if policy.prefers_bullets {
            "The speech asks for several distinct points: give one direct opening line, then 2–4 short bullets, one point each."
        } else {
            "Keep the answer in prose unless structure would clearly improve clarity."
        },
        // "One compact paragraph" beside a bullet instruction is a contradiction
        // the model resolved as prose every time (qa-eval `rc-04`, 0/6).
        paragraph: if policy.allows_multiple_paragraphs {
            "Use at most two short paragraphs if the answer genuinely shifts ideas."
        } else if policy.prefers_bullets {
            "Keep the opening line and each bullet short."
        } else {
            "Keep it to one compact paragraph."
        },
    }
}

fn adaptive_intent_instruction(state: &ContextState, turn: &ConversationTurn) -> String {
    let lowered = turn.text.to_lowercase();
    let turn_word_count = crate::turn_admission::spoken_word_count(&turn.text);

    if is_brief_question(turn, turn_word_count) {
        return brief_continuation_instruction(state, turn);
    }
    if is_follow_up_question(turn, turn_word_count, &lowered)
        || is_ambiguous_follow_up_question(turn, turn_word_count, &lowered)
    {
        return follow_up_instruction(state);
    }
    if turn.utterance_intent == UtteranceIntent::Instruction
        && !matches!(
            turn.question_category,
            QuestionCategory::Unknown | QuestionCategory::SmallTalk
        )
    {
        return "Fulfil the requested explanation or task directly, with one concrete supporting detail. Do not merely signal readiness.".to_string();
    }
    intent_guidance(turn.utterance_intent)
}

fn is_brief_question(turn: &ConversationTurn, word_count: usize) -> bool {
    word_count <= 2 && matches!(turn.utterance_intent, UtteranceIntent::Question)
}

fn is_follow_up_question(turn: &ConversationTurn, word_count: usize, lowered: &str) -> bool {
    matches!(turn.utterance_intent, UtteranceIntent::Question)
        && word_count <= 16
        && FOLLOW_UP_PATTERNS.iter().any(|p| lowered.contains(p))
}

fn is_ambiguous_follow_up_question(
    turn: &ConversationTurn,
    word_count: usize,
    lowered: &str,
) -> bool {
    matches!(turn.utterance_intent, UtteranceIntent::Question)
        && turn.question_category == QuestionCategory::Unknown
        && word_count <= 8
        && (lowered.contains("other thing")
            || lowered.contains("what about")
            || lowered.contains("and what")
            || lowered == "and?"
            || lowered == "so?")
}

fn brief_continuation_instruction(state: &ContextState, turn: &ConversationTurn) -> String {
    // This text lands in CURRENT RESPONSE MODE — instruction context, above and
    // outside the `<user_speech>` boundary that `escape_prompt_data` protects.
    // Participant speech reaching it unescaped is the one place a meeting guest
    // could address the model directly instead of being quoted to it, so it is
    // escaped here for the same reason the tagged sections are.
    let spoken = escape_prompt_data(&turn.text);
    if let Some(prior) = last_substantive_ai_text(state, 200) {
        return format!(
            "The speaker said '{}' — this is a brief continuation prompt. Add ONE more detail the profile sections or this conversation support to your previous answer about: \"{}\". Keep it to 1-3 sentences. Do NOT explain what you are assuming or expose any reasoning process.",
            spoken,
            escape_prompt_data(&prior)
        );
    }
    format!(
        "The speaker said '{}' — a very brief prompt. If you have context from the conversation, add one more relevant detail naturally. If you truly have no context, ask a single short clarifying question like 'Could you clarify what you'd like me to expand on?'. NEVER explain your assumptions or reasoning process in the response.",
        spoken
    )
}

fn follow_up_instruction(state: &ContextState) -> String {
    let previous = last_substantive_ai_text(state, 350).unwrap_or_default();
    let anchor = follow_up_anchor(&previous);
    format!(
        "The speaker wants you to expand on {}. Stay with the same situation and story — add one or two more details the profile sections or this conversation support, or explain your reasoning further. Do not introduce a new example or story. If the prompt is vague (like 'what about the other thing'), infer the most likely missing piece from the immediately prior answer and continue naturally.",
        anchor
    )
}

fn follow_up_anchor(previous: &str) -> String {
    if previous.is_empty() {
        return "your previous answer".to_string();
    }
    let ellipsis = if previous.chars().count() >= 350 {
        "..."
    } else {
        ""
    };
    // Prior model output is replayed into instruction context too; escape it so a
    // manipulated earlier answer cannot close a tag on the next turn.
    format!(
        "your previous answer — specifically: \"{}{}\"",
        escape_prompt_data(previous),
        ellipsis
    )
}

fn last_substantive_ai_text(state: &ContextState, prefix_chars: usize) -> Option<String> {
    let len = state.history.len();
    if len == 0 {
        return None;
    }
    state.history[..]
        .iter()
        .rfind(|t| {
            matches!(t.speaker, SpeakerLabel::Ai)
                && t.utterance_intent != UtteranceIntent::Acknowledgement
                && t.utterance_intent != UtteranceIntent::CheckIn
                && t.utterance_intent != UtteranceIntent::Scheduling
                && t.utterance_intent != UtteranceIntent::Filler
                && !t.text.trim().is_empty()
        })
        .map(|t| t.text.chars().take(prefix_chars).collect::<String>())
}

fn intent_guidance(intent: UtteranceIntent) -> String {
    match intent {
        UtteranceIntent::Question => {
            "Answer the actual question directly and do not drift into unrelated background.".to_string()
        }
        UtteranceIntent::CheckIn => {
            "Reply with a quick confirmation, correction, or very short clarification.".to_string()
        }
        UtteranceIntent::Acknowledgement => {
            "Respond naturally based on the tone of what was said. \
            CRITICAL: NEVER mirror their exact words back. NEVER give the same acknowledgement twice — every acknowledgement must be UNIQUELY PHRASED with no repeated sentence stems. \
            • SIMPLE acknowledgement (\"Got it\", \"Okay\", \"Sure\", \"Hmm interesting\"): Reply with 1-3 varied words. \
            Rotate through these — pick the one you have NOT used in this conversation: \
            'Sounds good.', 'Got it.', 'Makes sense.', 'Noted.', 'Understood.', 'Appreciate that.', 'Fair enough.', 'Perfect.' \
            • POSITIVE FEEDBACK or warmth (\"That's interesting\", \"Thanks for sharing\", \"Great point\", \
            \"That's exactly what we're looking for\"): Respond with 1-2 warm sentences. \
            You MUST reference ONE SPECIFIC noun, event, or outcome from the immediately prior substantive answer — \
            identify the most important thing you just said and connect to it directly. \
            BANNED PHRASES — never use these: \"Glad that came through\", \"Happy to go deeper\", \"turning point\", \
            \"that really resonated\", \"I appreciate that\", \"Thanks for noticing\". \
            BANNED PATTERNS — never use any sentence structure you already used this session. \
            If you referenced 'the migration' before, reference something else entirely from the answer. \
            Each acknowledgement must feel genuinely different — different topic reference, different phrasing, different sentence structure.".to_string()
        }
        UtteranceIntent::Instruction => {
            "Signal readiness only — do NOT start answering the topic they named. Give a brief, varied response (1 sentence max). FORBIDDEN: Never say 'Fire away' — this phrase is BANNED. Vary your phrasing each time from these options (pick one you haven't used): 'Absolutely — go ahead.', 'Ready when you are.', 'Sure, let's do it.', 'Happy to — ask away.', 'I'm all yours.', 'Of course.', 'Go right ahead.', 'Let's dig in.', 'I'm with you — go for it.' Naturally reference what they just mentioned if possible: e.g., 'Happy to talk through the technical side — go ahead.' Never repeat a phrase you used earlier in the session.".to_string()
        }
        UtteranceIntent::Scheduling => {
            "Confirm the timing, availability, or next step in one short reply.".to_string()
        }
        UtteranceIntent::Statement => {
            "Reply to the point they made, not as if it were an interview question.".to_string()
        }
        UtteranceIntent::Filler | UtteranceIntent::Unknown => {
            "Keep the reply minimal and grounded in the immediate moment. Vary your phrasing — do not repeat the same phrase twice in a conversation. Options: 'Got it.', 'Makes sense.', 'Noted.', 'Understood.', 'Sure thing.'".to_string()
        }
    }
}

fn category_guidance(turn: &ConversationTurn, profile: &UserProfile) -> String {
    match turn.question_category {
        QuestionCategory::Behavioral => behavioral_guidance(turn),
        QuestionCategory::Technical => {
            "If the speaker is asking for explanation, stay concrete and practical. If they ask you to write, implement, solve or design something, do that task yourself: state the approach in plain spoken sentences (data structure, steps, time and space cost) and add a short code snippet only when they ask for code. Never hand it to another team or describe project-management steps.".to_string()
        }
        QuestionCategory::SystemDesign => {
            "If depth is needed, focus on high-level architecture, constraints, and trade-offs. If asked about metrics or success criteria, reference the specific system you just described — not generic career metrics. Use only figures the profile sections or this conversation state.".to_string()
        }
        QuestionCategory::SmallTalk => "Keep it light and short.".to_string(),
        QuestionCategory::Competency | QuestionCategory::CultureFit => competency_guidance(profile),
        QuestionCategory::Situational | QuestionCategory::CaseStudy | QuestionCategory::Roleplay => {
            "Focus on the immediate scenario and the practical reply that fits it.".to_string()
        }
        QuestionCategory::Unknown => {
            "Follow the wording and tone of the latest speech rather than inventing a bigger question.".to_string()
        }
    }
}

fn behavioral_guidance(turn: &ConversationTurn) -> String {
    if matches!(turn.utterance_intent, UtteranceIntent::Question) {
        "If depth is needed, tell a real story from the profile sections with the outcome they state. If they hold no such story, follow HARD RULE 6.".to_string()
    } else {
        "Do not force a behavioral story unless the speaker clearly asked for one.".to_string()
    }
}

fn competency_guidance(profile: &UserProfile) -> String {
    let needs_depth = matches!(
        profile.length,
        ResponseLength::Detailed | ResponseLength::Comprehensive
    );
    if needs_depth {
        "Stay grounded and natural. Include at least one example or outcome the profile sections state, or your general approach if they state none — minimum ~100 words. Do not give a vague one-liner.".to_string()
    } else {
        "Stay grounded and natural rather than sounding rehearsed.".to_string()
    }
}
