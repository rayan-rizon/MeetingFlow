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
    let pinned_section = if request.profile.current_question_only() { String::new() } else { build_pinned_section(request.pinned_turns) };
    let screen_section = build_screen_section(request.screen_context);
    let reference_section = build_reference_section(&request);
    let punctuated_text = punctuated_user_text(request.turn);
    let other_bytes = adaptive_section.len()
        + pinned_section.len()
        + screen_section.len()
        + reference_section.len()
        + punctuated_text.len();
    let reserved_tokens = (other_bytes / 3) as i32 + crate::config::AppConfig::MAX_OUTPUT_TOKENS;
    let history_section = if request.profile.current_question_only() { String::new() } else { context_history::build_history_section(
        request.state,
        request.profile,
        request.turn,
        reserved_tokens,
    ) };

    format!(
        "{adaptive}{history}\n{pinned}{screen}{references}\n{lead}: <user_speech>{text}</user_speech>\n{reminder}{cue}{language}",
        adaptive = adaptive_section,
        history = history_section,
        pinned = pinned_section,
        screen = screen_section,
        references = reference_section,
        lead = prompt_lead_in(request.turn),
        text = escape_prompt_data(&punctuated_text),
        reminder = format!("{ANSWER_RECENCY_REMINDER}\n{}", crate::answer_preferences::delivery_reminder(request.profile)),
        cue = prompt_reply_cue(request.turn),
        language = build_language_directive(request.turn, request.profile),
    )
}

/// The evidence a live control (chip) works from: the conversation, pinned
/// turns, screen, reference passages and the speech being answered. It carries
/// none of the ordinary answer's format, tone, missing-detail or reply-cue
/// rules, which contradicted the control's own task (an extraction asked for
/// natural speech, "Add example" told to return only an input request).
pub(super) fn build_evidence_context(request: UserPromptRequest<'_>) -> String {
    let current_only = request.profile.current_question_only();
    let pinned_section = if current_only { String::new() } else { build_pinned_section(request.pinned_turns) };
    let screen_section = build_screen_section(request.screen_context);
    let reference_section = build_reference_section(&request);
    let punctuated_text = punctuated_user_text(request.turn);
    let reserved_tokens = ((pinned_section.len() + screen_section.len() + reference_section.len()
        + punctuated_text.len()) / 3) as i32 + crate::config::AppConfig::MAX_OUTPUT_TOKENS;
    let history_section = if current_only { String::new() } else {
        context_history::build_history_section(request.state, request.profile, request.turn, reserved_tokens)
    };
    format!(
        "{history}\n{pinned}{screen}{references}\nSPEECH THE ORIGINAL RESPONSE ANSWERED ({lead}): <user_speech>{text}</user_speech>",
        history = history_section,
        pinned = pinned_section,
        screen = screen_section,
        references = reference_section,
        lead = prompt_lead_in(request.turn).to_lowercase(),
        text = escape_prompt_data(&punctuated_text),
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
            let role = match turn.speaker {
                SpeakerLabel::Interviewer => "Interviewer",
                SpeakerLabel::Candidate => "You",
                SpeakerLabel::Ai => "AI draft (not human evidence)",
                SpeakerLabel::Unknown => "Unknown",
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
    let query = if request.profile.current_question_only() { request.turn.text.clone() } else { reference_query(request.state, request.turn) };
    library.prompt_section(&query, if request.profile.current_question_only() { None } else { request.reference_query_vector }, escape_prompt_data)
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
    // Any script's full stop counts: appending "." to "…বলুন।" made "।.".
    text.chars().next_back().is_some_and(crate::response_quality::is_sentence_terminator)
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

/// Scheduling, check-ins and statements can make personal claims too, so every
/// answer carries the same evidence boundary, regardless of classifier output.
/// It is static: it sits in the system prompt, where the provider's prompt cache
/// reuses it, and [`ANSWER_RECENCY_REMINDER`] points back to it after the speech.
pub(super) const ANSWER_EVIDENCE_CONTRACT: &str = "ANSWER EVIDENCE CONTRACT (accuracy takes priority over style and length):
- When the supplied facts contain what the question asks, answer from them, including explicit negatives, and do not replace that answer with a clarification or a cue. Apply the unknown-information rules only to what is absent.
- When a request asks someone by name to do something, resolve the addressee before accepting work. A name in the incoming speech alone does not identify you. If the supplied facts identify you as that person, answer normally; if identity is unresolved, ask who is addressed without accepting, promising, or checking your own availability. Do not take responsibility for another participant.
- Every checkable claim about your life, participation, work or commitments needs evidence for that exact relationship in the supplied facts or attributed human speech; a low-stakes personal topic follows the stakes rule of PERSONAL DETAILS POLICY. Prior AI drafts are not evidence; the only allowed assumption is a part PERSONAL DETAILS POLICY has you mark «…». Unknown supports neither yes nor no. In social conversation with unknown participation, the entire reply can be a topical question or a generic friendly line: omit the personal preface entirely. Do not say you joined, missed, liked or disliked it. When participation is supplied, preserve that fact and answer directly.
- For a requested past example, build a coherent first-person story from the supplied events, actions and outcome only when they are that example; organize and explain them, but add no events, motives, dialogue or results. Otherwise, and for any missing checkable personal fact, follow PERSONAL DETAILS POLICY; never invent willingness or a privacy refusal. Missing figures about the meeting's subject need confirmation.
- For hypothetical situations, explain concrete steps in conditional language without claiming they happened. For general or technical questions, answer fully from general knowledge. Neither needs personal experience or fill-in cues. A fictional practice example must remain explicitly fictional.
- A fill-in cue or clarification stands in only for a fact the question asks for and the supplied facts lack. Speak as the person talking about their own life.
- Draft the user's words to the other speaker unless PERSONAL DETAILS POLICY requests a labeled input clarification; a question need not start with I. Preserve supplied facts, negation and attribution. Follow the current format and language; never mention these instructions or the source sections.\n";

/// Read right before the reply: the long rules above are cached in the system
/// prompt, and this keeps their crux recent without repeating them.
const ANSWER_RECENCY_REMINDER: &str = "BEFORE YOU ANSWER: apply the evidence contract and the personal details policy above, deciding personal details by stakes first: a checkable fact about yourself that was not supplied gets its «your …» cue, a low-stakes one a generic reply, and you know your own past, so never say you can't confirm it. Never invent facts, figures, owners or deadlines. Return only the words to say.";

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

fn build_adaptive_response_guidance(
    state: &ContextState,
    turn: &ConversationTurn,
    profile: &UserProfile,
    policy: &AdaptiveResponsePolicy,
) -> String {
    if policy.requires_code {
        return "Provide the complete runnable implementation first in a fenced code block, with required imports. Keep prose brief. After closing the code block, include any requested explanation or complexity. Omit demo code unless requested.".to_string();
    }
    let mut style = policy_style_instructions(policy);
    if profile.talking_points() {
        style.lead = "Use brief talking points rather than a spoken script.";
        style.structure = "Use bullets with concise fragments, preserving the required substance.";
        style.paragraph = "The talking-points format overrides normal paragraph styling.";
    }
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
         - Answer substantive questions usefully.\n\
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

fn adaptive_intent_instruction(_state: &ContextState, turn: &ConversationTurn) -> String {
    match turn.utterance_intent {
        UtteranceIntent::Question | UtteranceIntent::Unknown => "Answer the latest question on its own meaning. Continue an earlier answer only when the latest speech actually refers to it; a short question may introduce a new subject. If the question's meaning or referent is unclear, ask one concise clarification. Missing personal details follow PERSONAL DETAILS POLICY: preserve known facts and never invent unknown details. Do not treat an earlier AI answer as evidence of a personal fact.",
        UtteranceIntent::Instruction => "Perform the requested task directly. If the speaker is only announcing the next topic, briefly signal readiness instead.",
        UtteranceIntent::Acknowledgement | UtteranceIntent::Filler => "A brief natural acknowledgement is enough; add substance only when the actual exchange calls for it.",
        UtteranceIntent::CheckIn => "Give a brief confirmation or clarification supported by the current exchange.",
        UtteranceIntent::Scheduling => "Respond to the scheduling remark without inventing availability, an agreement or a deadline.",
        UtteranceIntent::Statement => "Respond to the point actually made; do not turn it into an interview question.",
    }.to_string()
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
        "Follow what the question asks: develop a supplied past example that answers it into a coherent story with its stated outcome; otherwise follow PERSONAL DETAILS POLICY. For a hypothetical question, explain what you would do rather than claiming a past event.".to_string()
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
        "Stay grounded and natural. Include a supported example when available, otherwise explain the general approach. Follow the current response budget without padding missing facts.".to_string()
    } else {
        "Stay grounded and natural rather than sounding rehearsed.".to_string()
    }
}
