//! Turn admission: what happens to a finished transcript turn before it
//! enters the conversation history.
//!
//! One call, [`admit_turn`], decides whether an incoming turn is
//!
//! - the same speech committed a second time (dropped),
//! - the rest of the speaker's previous turn (joined onto it),
//! - one utterance captured twice, by the mic and by system audio
//!   (dropped, or the earlier mic copy re-attributed to the speaker), or
//! - a turn of its own (appended).
//!
//! The macOS implementation in `ConversationContextManager.swift` is the
//! reference: this module is a faithful port of it, including its tokenizer.
//! The platform keeps the history, voice numbering, names and pruning, and
//! applies the decision; after a [`TurnAdmission::Continue`] it re-classifies
//! the joined text, because the joined turn may be a question its first
//! fragment was not.

use crate::models::{QuestionCategory, SpeakerLabel, UtteranceIntent};
use crate::question_classifier::classify_intent;
use crate::foundation_text::{character_count, is_word_char};
use std::collections::HashSet;

/// Where a turn's audio came from. Mirrors Swift `TranscriptSource`.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AdmissionSource {
    Microphone,
    SystemAudio,
    MicrophoneOnly,
    Generated,
}

/// The part of a turn admission reads. Times are seconds on one clock shared
/// by every turn and `now` in a call (macOS passes the reference-date
/// interval, so comparisons are exactly the ones `Date` makes).
#[derive(Debug, Clone, uniffi::Record)]
pub struct AdmissionTurn {
    pub id: String,
    pub speaker: SpeakerLabel,
    pub text: String,
    pub time_s: f64,
    pub confidence: f32,
    pub source: AdmissionSource,
    pub speaker_identity_id: Option<String>,
    /// Silence before this speech on the provider's audio clock, when the
    /// lane reports it.
    pub pause_before_s: Option<f64>,
    /// The speech most recently joined onto this turn, and when it began. A
    /// joined turn keeps its first part's time, so the mic's copy of a later
    /// part is matched against that part, not the whole.
    pub latest_fragment: Option<String>,
    pub latest_fragment_s: Option<f64>,
}

/// The speaker's most recently added human turn and when it was added.
#[derive(Debug, Clone, uniffi::Record)]
pub struct LastHumanTurn {
    pub id: String,
    pub added_at_s: f64,
}

/// What to do with an incoming turn. Indexes point into the history passed
/// to [`admit_turn`].
#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum TurnAdmission {
    /// A turn of its own: insert it by audio time.
    Append,
    /// The speaker's last line again (a lane replaying audio, or the room's
    /// echo): drop it, its answer is already on screen.
    DropRepeat,
    /// The mic's copy of what the speaker said: drop it.
    DropBleed,
    /// The rest of the turn at `index`: replace that turn's text and
    /// confidence, keep its id, speaker, time and voice, take the incoming
    /// language, and re-classify the joined text.
    Continue { index: u32, text: String, confidence: f32 },
    /// The turn at `index` was the mic's copy of this speech: remove it and
    /// insert the incoming turn under the earlier turn's id with these fields.
    Replace { index: u32, text: String, time_s: f64, confidence: f32 },
}

// ─────────────────────────────────────────────
// MARK: - Policy constants (Swift `ConversationContextManager`)
// ─────────────────────────────────────────────

/// Mic and system finals of one utterance can arrive this far apart.
pub const CROSS_SPEAKER_DEDUP_WINDOW_S: f64 = 8.0;
/// A pause on the provider clock this short joins speech onto the last turn.
pub const CONTINUATION_PAUSE_S: f64 = 1.5;
/// A turn left mid-sentence ("Tell me about your experience with") is joined
/// across a thinking pause this long. Engines end a turn at 0.5–1.8s of
/// silence, so without it the AI read the fragment as a question of its own.
pub const UNFINISHED_CONTINUATION_PAUSE_S: f64 = 3.0;
/// Without a provider clock: onset this close to the previous commit…
pub const CONTINUATION_WINDOW_S: f64 = 1.5;
/// …and the commits themselves this close together.
pub const CONTINUATION_COMMIT_GAP_S: f64 = 4.0;
/// A sentence this close after a voice flip is the same breath.
pub const VOICE_CHANGE_JOIN_PAUSE_S: f64 = 1.0;
/// A reply this short from another voice stands alone.
pub const VOICE_CHANGE_REPLY_WORDS: usize = 3;
/// The same speech committed again within this window is a repeat.
pub const REPEATED_CAPTURE_WINDOW_S: f64 = 15.0;
/// Silence on the provider's clock after which the same words are someone
/// saying them again, not the same audio delivered twice. A real repeat ("Can
/// you say that again?") follows a pause; a duplicated capture follows none.
pub const NEW_UTTERANCE_PAUSE_S: f64 = 2.0;
/// Keeps one long monologue from becoming a single unreadable bubble.
pub const CONTINUATION_WORD_LIMIT: usize = 120;

const CROSS_SPEAKER_SIMILARITY_THRESHOLD: f64 = 0.65;
const CROSS_SPEAKER_CONTAINMENT_THRESHOLD: f64 = 0.60;
const SEQUENCE_SIMILARITY_THRESHOLD: f64 = 0.60;
const REPEATED_CAPTURE_THRESHOLD: f64 = 0.85;
const REPEATED_CAPTURE_MIN_TOKENS: usize = 4;
/// A word replaced by another still counts as the same audio recognised twice
/// when the two share at least this much of their letters ("thread" and
/// "threat"). Below it the speaker asked something else ("backend" and
/// "frontend").
const REPEATED_CAPTURE_WORD_VARIANT_SIMILARITY: f64 = 0.5;
/// Words that only decorate a question. Recognition adds or drops them freely,
/// so replacing one of them never makes a different question.
const REPEATED_CAPTURE_GAP_FILLERS: [&str; 20] = [
    "a", "an", "the", "um", "uh", "er", "hmm", "so", "okay", "ok", "well", "and", "but", "now",
    "then", "yeah", "right", "like", "just", "please",
];
const SHORT_TURN_TOKEN_COUNT: usize = 4;
const SHORT_TURN_DEDUP_WINDOW_S: f64 = 1.5;

const NEGATION_TOKENS: [&str; 20] = [
    "not", "no", "never", "dont", "doesnt", "didnt", "cant", "cannot", "wont", "shouldnt",
    "wouldnt", "isnt", "arent", "wasnt", "werent", "nothing", "nobody", "neither", "nor",
    "without",
];

/// Words a speaker adds when agreeing with what was just said.
const CONCURRENCE_MARKERS: [&str; 8] = [
    "too", "also", "likewise", "agreed", "same", "seconded", "ditto", "similarly",
];

/// Words that open an answer. Echo repeats what was said, so a line opening
/// with one the other person never used is someone replying to them.
const REPLY_OPENERS: [&str; 10] = [
    "yes", "yeah", "yep", "yup", "no", "nope", "sure", "correct", "absolutely", "definitely",
];

// ─────────────────────────────────────────────
// MARK: - Admission
// ─────────────────────────────────────────────

/// Decide what an incoming turn is. `last_same_speaker` is the incoming
/// speaker's most recently added human turn, `now_s` the time of this call.
#[uniffi::export]
pub fn admit_turn(
    history: Vec<AdmissionTurn>,
    incoming: AdmissionTurn,
    last_same_speaker: Option<LastHumanTurn>,
    now_s: f64,
) -> TurnAdmission {
    // Capture provenance survives speaker relabelling. A direct system final
    // replaces its earlier mic echo even when both are labelled interviewer.
    if let Some(decision) = resolve_relabelled_mic_copy(&history, &incoming) {
        return decision;
    }
    // Before the continuation check, which would join the repeat onto the
    // line it repeats. Asked again after someone answered, it is a new turn.
    if repeats_speakers_last_line(&history, &incoming) {
        return TurnAdmission::DropRepeat;
    }

    if let Some(last) = last_same_speaker {
        if let Some(index) = history.iter().rposition(|turn| turn.id == last.id) {
            let previous = &history[index];
            if !someone_else_spoke_since(previous, &history) {
                if let Some((text, confidence)) =
                    continued_text(previous, &incoming, Some(last.added_at_s), now_s)
                {
                    return TurnAdmission::Continue { index: index as u32, text, confidence };
                }
            }
        }
    }

    resolve_cross_speaker(&history, &incoming)
}

fn resolve_relabelled_mic_copy(history: &[AdmissionTurn], incoming: &AdmissionTurn) -> Option<TurnAdmission> {
    if incoming.speaker != SpeakerLabel::Interviewer {
        return None;
    }
    let (index, earlier) = history.iter().enumerate().rev().find(|(_, earlier)| {
        earlier.speaker == SpeakerLabel::Interviewer && is_relabelled_capture_copy(earlier, incoming)
    })?;
    Some(match incoming.source {
        AdmissionSource::SystemAudio => TurnAdmission::Replace {
            index: index as u32,
            text: incoming.text.clone(),
            time_s: incoming.time_s,
            confidence: earlier.confidence.max(incoming.confidence),
        },
        _ => TurnAdmission::DropBleed,
    })
}

fn is_relabelled_capture_copy(earlier: &AdmissionTurn, incoming: &AdmissionTurn) -> bool {
    let (system, mic) = match (earlier.source, incoming.source) {
        (AdmissionSource::Microphone, AdmissionSource::SystemAudio) => (incoming, earlier),
        (AdmissionSource::SystemAudio, AdmissionSource::Microphone) => (earlier, incoming),
        _ => return false,
    };
    (system.time_s - mic.time_s).abs() <= REPEATED_CAPTURE_WINDOW_S
        && is_repeated_capture(&system.text, &mic.text)
        && !adds_own_meaning(&system.text, &mic.text)
}

/// The incoming line repeats the speaker's LATEST line. An older line it also
/// resembles does not count: a provider that splits a replayed sentence in two
/// delivers the second half after the first half of the new play, and matching
/// it against the first play's older line dropped it (2026-11-10 replay).
fn repeats_speakers_last_line(history: &[AdmissionTurn], incoming: &AdmissionTurn) -> bool {
    if incoming.speaker != SpeakerLabel::Interviewer
        || !incoming.pause_before_s.map_or(true, |pause| pause < NEW_UTTERANCE_PAUSE_S)
    {
        return false;
    }
    let Some(latest) = history
        .iter()
        .filter(|turn| turn.speaker == SpeakerLabel::Interviewer)
        .max_by(|a, b| a.time_s.total_cmp(&b.time_s))
    else {
        return false;
    };
    (latest.time_s - incoming.time_s).abs() <= REPEATED_CAPTURE_WINDOW_S
        && !history.iter().any(|turn| {
            turn.speaker == SpeakerLabel::Candidate
                && turn.time_s > latest.time_s
                && turn.time_s < incoming.time_s
        })
        && is_repeated_capture(&latest.text, &incoming.text)
}

fn resolve_cross_speaker(history: &[AdmissionTurn], turn: &AdmissionTurn) -> TurnAdmission {
    if !is_human(turn.speaker) {
        return TurnAdmission::Append;
    }
    let found = history.iter().enumerate().rev().find(|(_, existing)| {
        is_human(existing.speaker) && existing.speaker != turn.speaker && is_copy_of(existing, turn)
    });
    let Some((index, existing)) = found else {
        return TurnAdmission::Append;
    };

    match (existing.speaker, turn.speaker) {
        (SpeakerLabel::Interviewer, SpeakerLabel::Candidate) => TurnAdmission::DropBleed,
        (SpeakerLabel::Candidate, SpeakerLabel::Interviewer) => TurnAdmission::Replace {
            index: index as u32,
            text: if character_count(&turn.text) >= character_count(&existing.text) {
                turn.text.clone()
            } else {
                existing.text.clone()
            },
            time_s: existing.time_s.min(turn.time_s),
            confidence: existing.confidence.max(turn.confidence),
        },
        _ => TurnAdmission::Append,
    }
}

/// `turn` is the other capture of `existing`, or of the part last joined onto it.
fn is_copy_of(existing: &AdmissionTurn, turn: &AdmissionTurn) -> bool {
    let copies = |text: &str, time_s: f64| {
        (time_s - turn.time_s).abs() <= CROSS_SPEAKER_DEDUP_WINDOW_S
            && is_mic_bleed(text, time_s, &turn.text, turn.time_s)
    };
    copies(&existing.text, existing.time_s)
        || matches!((&existing.latest_fragment, existing.latest_fragment_s),
            (Some(text), Some(time_s)) if copies(text, time_s))
}

fn is_human(speaker: SpeakerLabel) -> bool {
    matches!(speaker, SpeakerLabel::Candidate | SpeakerLabel::Interviewer)
}

/// Another person began speaking after `turn` began: what follows it answers
/// them, not it. The transcript asks this to draw continuing words inside the
/// turn's bubble.
#[uniffi::export]
pub fn someone_else_spoke_since_turn(turn: AdmissionTurn, history: Vec<AdmissionTurn>) -> bool {
    someone_else_spoke_since(&turn, &history)
}

pub fn someone_else_spoke_since(turn: &AdmissionTurn, history: &[AdmissionTurn]) -> bool {
    history.iter().any(|other| {
        other.speaker != turn.speaker && other.speaker != SpeakerLabel::Ai && other.time_s > turn.time_s
    })
}

// ─────────────────────────────────────────────
// MARK: - Continuation
// ─────────────────────────────────────────────

/// The text and confidence of a turn after speech was joined onto it.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct TurnContinuation {
    pub text: String,
    pub confidence: f32,
}

/// [`continued_text`] across the FFI.
#[uniffi::export]
pub fn continue_turn(
    previous: AdmissionTurn,
    incoming: AdmissionTurn,
    previous_added_at_s: Option<f64>,
    now_s: f64,
) -> Option<TurnContinuation> {
    continued_text(&previous, &incoming, previous_added_at_s, now_s)
        .map(|(text, confidence)| TurnContinuation { text, confidence })
}

/// How long after a commit the transcript keeps drawing new speech inside the
/// committed turn's bubble.
#[uniffi::export]
pub fn turn_continuation_window_s() -> f64 {
    CONTINUATION_WINDOW_S
}

/// The most words one continued turn may hold.
#[uniffi::export]
pub fn turn_continuation_word_limit() -> u32 {
    CONTINUATION_WORD_LIMIT as u32
}

/// The joined text and confidence when `incoming` continues `previous`, or
/// None when it is a turn of its own. Only the streamed lanes qualify: a
/// `Microphone` turn may still be reclaimed wholesale as speaker bleed, which
/// would carry anything merged into it off with it.
pub fn continued_text(
    previous: &AdmissionTurn,
    incoming: &AdmissionTurn,
    previous_added_at_s: Option<f64>,
    now_s: f64,
) -> Option<(String, f32)> {
    let previous_added_at_s = previous_added_at_s?;
    if previous.speaker != incoming.speaker
        || !is_human(previous.speaker)
        || previous.source != incoming.source
        || !matches!(incoming.source, AdmissionSource::SystemAudio | AdmissionSource::MicrophoneOnly)
    {
        return None;
    }
    if previous.speaker_identity_id != incoming.speaker_identity_id {
        let pause = incoming.pause_before_s?;
        if pause > VOICE_CHANGE_JOIN_PAUSE_S || is_short_reply(&incoming.text) {
            return None;
        }
    }
    let unfinished = turn_text_is_unfinished(&previous.text);
    match incoming.pause_before_s {
        Some(pause) => {
            let limit = if unfinished { UNFINISHED_CONTINUATION_PAUSE_S } else { CONTINUATION_PAUSE_S };
            if pause > limit {
                return None;
            }
        }
        // Without a provider clock the onset is measured from the commit,
        // which a slow engine reports late. An unfinished sentence is not
        // judged by when the rest commits: a long rest commits late.
        None if unfinished => {
            if incoming.time_s - previous_added_at_s > UNFINISHED_CONTINUATION_PAUSE_S {
                return None;
            }
        }
        None => {
            if incoming.time_s - previous_added_at_s > CONTINUATION_WINDOW_S
                || now_s - previous_added_at_s > CONTINUATION_COMMIT_GAP_S
            {
                return None;
            }
        }
    }
    let addition = incoming.text.trim();
    if addition.is_empty()
        || spoken_word_count(&previous.text) + spoken_word_count(addition) > CONTINUATION_WORD_LIMIT
    {
        return None;
    }
    Some((
        joined_continuation(&previous.text, addition),
        previous.confidence.min(incoming.confidence),
    ))
}

/// Whether a turn stops mid-sentence: its last words end without a full
/// stop, question mark or exclamation, or trail off ("…", ",", "—"). Such a
/// turn is waited on and joined across a thinking pause; a finished sentence
/// is not. Text with no words is not unfinished.
///
/// A full stop after a word a sentence cannot end on ("Tell me about your
/// experience with.") is unfinished too: Soniox punctuates a fragment it ended
/// at a long pause (2026-11-02 live replay). A question mark is trusted.
#[uniffi::export]
pub fn turn_text_is_unfinished(text: &str) -> bool {
    let trimmed = text.trim().trim_end_matches(['"', '\'', '”', '’', ')', ']']);
    if !trimmed.chars().any(is_word_char) {
        return false;
    }
    if trimmed.ends_with("...") || trimmed.ends_with('…') {
        return true;
    }
    if trimmed.ends_with('.') {
        let last = trimmed
            .trim_end_matches('.')
            .rsplit(|c: char| c.is_whitespace())
            .next()
            .unwrap_or("")
            .to_lowercase();
        return DANGLING_LAST_WORDS.contains(&last.as_str());
    }
    !trimmed.ends_with(['?', '!', '。', '？', '！', '؟'])
}

/// English words a finished sentence does not end on. Kept short: "to", "of",
/// "in", "on" and "that" finish everyday sentences ("I'd love to.", "Kind of.",
/// "Come in.", "I like that.").
const DANGLING_LAST_WORDS: [&str; 21] = [
    "a", "an", "the", "and", "or", "but", "because", "if", "than", "with", "about", "from",
    "between", "into", "through", "my", "your", "our", "their", "his", "its",
];

/// "Yes, sure." from another voice answers the line before it; it does not
/// continue it.
fn is_short_reply(text: &str) -> bool {
    spoken_word_count(text) <= VOICE_CHANGE_REPLY_WORDS
        && classify_intent(text, QuestionCategory::Unknown) != UtteranceIntent::Question
}

/// `earlier` + `addition`, without words repeated across the seam: "Hi.
/// Thanks." then "Thanks for joining." reads "Hi. Thanks for joining."
#[uniffi::export]
pub fn joined_continuation(earlier: &str, addition: &str) -> String {
    let mut head: Vec<&str> = earlier.split_whitespace().collect();
    let tail: Vec<&str> = addition.split_whitespace().collect();
    fn key(word: &str) -> String {
        word.to_lowercase().chars().filter(|c| is_word_char(*c)).collect()
    }
    let longest = 3.min(head.len()).min(tail.len());
    for count in (1..=longest).rev() {
        let repeated: Vec<String> = head[head.len() - count..].iter().map(|w| key(w)).collect();
        let leading: Vec<String> = tail[..count].iter().map(|w| key(w)).collect();
        if !repeated.iter().any(String::is_empty) && repeated == leading {
            head.truncate(head.len() - count);
            break;
        }
    }
    head.extend(tail);
    head.join(" ")
}

// ─────────────────────────────────────────────
// MARK: - Repeat and bleed detection
// ─────────────────────────────────────────────

/// A new line that is, in order, almost wholly inside an earlier one: the
/// same audio transcribed twice, not a new sentence.
#[uniffi::export]
pub fn is_repeated_capture(existing: &str, incoming: &str) -> bool {
    // This doc comment is part of the UniFFI checksum the C# bindings pin, so
    // it stays as it was: a word swapped for a different one is a different
    // question, however much of the rest matches (`swaps_a_word`).
    let earlier = token_sequence(existing);
    let repeated = token_sequence(incoming);
    if repeated.len() < REPEATED_CAPTURE_MIN_TOKENS
        || polarity_differs(existing, incoming)
        || adds_new_figure(existing, incoming)
    {
        return false;
    }
    longest_common_subsequence(&earlier, &repeated) as f64 / repeated.len() as f64
        >= REPEATED_CAPTURE_THRESHOLD
        && !swaps_a_word(&earlier, &repeated)
}

/// Walks the best alignment of the two lines and reports whether any stretch
/// between matching words was replaced by different words on both sides. Words
/// only added or only dropped (a trailing "please", a leading "okay, so") are
/// recognition noise and do not count.
fn swaps_a_word(earlier: &[String], repeated: &[String]) -> bool {
    let (n, m) = (earlier.len(), repeated.len());
    let mut suffix = vec![vec![0usize; m + 1]; n + 1];
    for i in (0..n).rev() {
        for j in (0..m).rev() {
            suffix[i][j] = if earlier[i] == repeated[j] {
                suffix[i + 1][j + 1] + 1
            } else {
                suffix[i + 1][j].max(suffix[i][j + 1])
            };
        }
    }
    let (mut i, mut j) = (0, 0);
    let (mut dropped, mut added): (Vec<&str>, Vec<&str>) = (Vec::new(), Vec::new());
    while i < n && j < m {
        if earlier[i] == repeated[j] {
            if replaces_a_word(&dropped, &added) {
                return true;
            }
            dropped.clear();
            added.clear();
            i += 1;
            j += 1;
        } else if suffix[i + 1][j] >= suffix[i][j + 1] {
            dropped.push(earlier[i].as_str());
            i += 1;
        } else {
            added.push(repeated[j].as_str());
            j += 1;
        }
    }
    dropped.extend(earlier[i..].iter().map(String::as_str));
    added.extend(repeated[j..].iter().map(String::as_str));
    replaces_a_word(&dropped, &added)
}

/// The words between two matches differ on both sides, and not merely in
/// spelling: "thread"/"threat" and "kubernetes"/"kuber netes" are one word
/// recognised two ways, "backend"/"frontend" are two.
fn replaces_a_word(dropped: &[&str], added: &[&str]) -> bool {
    let content = |words: &[&str]| -> String {
        words.iter().filter(|word| !REPEATED_CAPTURE_GAP_FILLERS.contains(*word)).copied().collect()
    };
    let (dropped, added) = (content(dropped), content(added));
    !dropped.is_empty()
        && !added.is_empty()
        && letter_similarity(&dropped, &added) < REPEATED_CAPTURE_WORD_VARIANT_SIMILARITY
}

/// One minus the edit distance over the longer length: 1 for equal text.
fn letter_similarity(lhs: &str, rhs: &str) -> f64 {
    let (lhs, rhs): (Vec<char>, Vec<char>) = (lhs.chars().collect(), rhs.chars().collect());
    let longest = lhs.len().max(rhs.len());
    if longest == 0 {
        return 1.0;
    }
    let mut previous: Vec<usize> = (0..=rhs.len()).collect();
    for (i, left) in lhs.iter().enumerate() {
        let mut current = vec![i + 1];
        for (j, right) in rhs.iter().enumerate() {
            let substitute = previous[j] + usize::from(left != right);
            current.push(substitute.min(previous[j + 1] + 1).min(current[j] + 1));
        }
        previous = current;
    }
    1.0 - previous[rhs.len()] as f64 / longest as f64
}

/// Is this pair one utterance captured twice (mic + system audio), rather
/// than two people who happened to say similar things? Overlap is necessary
/// but not sufficient: polarity, a new figure, a concurrence marker or a
/// different word order each mark a real second speaker.
#[uniffi::export]
pub fn is_mic_bleed(existing_text: &str, existing_time_s: f64, incoming_text: &str, incoming_time_s: f64) -> bool {
    let overlaps = text_similarity(existing_text, incoming_text) >= CROSS_SPEAKER_SIMILARITY_THRESHOLD
        || has_one_sided_containment(existing_text, incoming_text);
    if !overlaps
        || polarity_differs(existing_text, incoming_text)
        || adds_new_figure(existing_text, incoming_text)
        || adds_concurrence_marker(existing_text, incoming_text)
        || opens_with_reply(existing_text, incoming_text)
        || sequence_similarity(existing_text, incoming_text) < SEQUENCE_SIMILARITY_THRESHOLD
    {
        return false;
    }
    // Two people saying "yeah, exactly" in the same breath is real bleed;
    // saying it seconds apart is two people agreeing.
    if normalized_tokens(incoming_text).len() < SHORT_TURN_TOKEN_COUNT {
        return (existing_time_s - incoming_time_s).abs() <= SHORT_TURN_DEDUP_WINDOW_S;
    }
    true
}

/// `incoming` reuses `existing`'s words but adds meaning of its own, so it is
/// a second person speaking, never a copy: a negation `existing` lacks ("I
/// don't think…"), a figure, or a concurrence marker ("…delay the launch
/// too"). One-directional on purpose: echo and bleed reproduce the words, often
/// only part of them, so an echo fragment may *drop* a negation said elsewhere
/// in the line but never adds one.
#[uniffi::export]
pub fn adds_own_meaning(existing: &str, incoming: &str) -> bool {
    !negations(incoming).is_subset(&negations(existing))
        || adds_new_figure(existing, incoming)
        || adds_concurrence_marker(existing, incoming)
        || opens_with_reply(existing, incoming)
}

fn text_similarity(lhs: &str, rhs: &str) -> f64 {
    let left = normalized_tokens(lhs);
    let right = normalized_tokens(rhs);
    let union = left.union(&right).count();
    if union == 0 {
        return 0.0;
    }
    left.intersection(&right).count() as f64 / union as f64
}

fn has_one_sided_containment(lhs: &str, rhs: &str) -> bool {
    let left = normalized_tokens(lhs);
    let right = normalized_tokens(rhs);
    let (shorter, longer) = if left.len() <= right.len() { (left, right) } else { (right, left) };
    if shorter.len() < 3 {
        return false;
    }
    shorter.intersection(&longer).count() as f64 / shorter.len() as f64
        >= CROSS_SPEAKER_CONTAINMENT_THRESHOLD
}

fn polarity_differs(lhs: &str, rhs: &str) -> bool {
    negations(lhs) != negations(rhs)
}

fn negations(text: &str) -> HashSet<String> {
    // Apostrophes go before splitting, or "don't" becomes "don" + "t" and
    // every contracted negation slips past the guard.
    let flattened: String =
        text.chars().filter(|c| !matches!(c, '\'' | '\u{2019}' | '\u{02BC}')).collect();
    token_sequence(&flattened)
        .into_iter()
        .filter(|token| NEGATION_TOKENS.contains(&token.as_str()))
        .collect()
}

fn adds_concurrence_marker(existing: &str, incoming: &str) -> bool {
    let known = normalized_tokens(existing);
    normalized_tokens(incoming)
        .iter()
        .any(|token| CONCURRENCE_MARKERS.contains(&token.as_str()) && !known.contains(token))
}

fn opens_with_reply(existing: &str, incoming: &str) -> bool {
    let Some(first) = incoming.split_whitespace().next() else {
        return false;
    };
    let opener = first.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase();
    REPLY_OPENERS.contains(&opener.as_str()) && !normalized_tokens(existing).contains(&opener)
}

fn adds_new_figure(existing: &str, incoming: &str) -> bool {
    let known = figure_tokens(existing);
    figure_tokens(incoming).difference(&known).next().is_some()
}

fn figure_tokens(text: &str) -> HashSet<String> {
    normalized_tokens(text).into_iter().filter(|token| token.chars().any(char::is_numeric)).collect()
}

/// Longest-common-subsequence ratio over the token sequence, which unlike a
/// set intersection is sensitive to order.
fn sequence_similarity(lhs: &str, rhs: &str) -> f64 {
    let left = token_sequence(lhs);
    let right = token_sequence(rhs);
    if left.is_empty() || right.is_empty() {
        return 0.0;
    }
    longest_common_subsequence(&left, &right) as f64 / left.len().max(right.len()) as f64
}

fn longest_common_subsequence(left: &[String], right: &[String]) -> usize {
    if left.is_empty() || right.is_empty() {
        return 0;
    }
    let mut previous = vec![0usize; right.len() + 1];
    let mut current = vec![0usize; right.len() + 1];
    for l in 1..=left.len() {
        for r in 1..=right.len() {
            current[r] = if left[l - 1] == right[r - 1] {
                previous[r - 1] + 1
            } else {
                previous[r].max(current[r - 1])
            };
        }
        std::mem::swap(&mut previous, &mut current);
    }
    previous[right.len()]
}

// ─────────────────────────────────────────────
// MARK: - Tokenizer (Foundation parity)
// ─────────────────────────────────────────────

/// Lowercased words, split exactly where Swift splits on
/// `CharacterSet.alphanumerics.inverted`.
fn token_sequence(text: &str) -> Vec<String> {
    text.to_lowercase()
        .split(|c: char| !is_word_char(c))
        .filter(|token| !token.is_empty())
        .map(str::to_string)
        .collect()
}

fn normalized_tokens(text: &str) -> HashSet<String> {
    token_sequence(text).into_iter().collect()
}

// ─────────────────────────────────────────────
// MARK: - Word count (Swift `SpokenWordCount`)
// ─────────────────────────────────────────────

/// Average characters per word in scripts written without spaces.
const CHARACTERS_PER_UNSPACED_WORD: usize = 2;

/// Words in `text`, counting scripts written without spaces (Han, kana, Thai…)
/// at about two characters to a word.
pub fn spoken_word_count(text: &str) -> usize {
    text.split_whitespace()
        .map(|token| {
            let unspaced = token.chars().filter(|c| is_unspaced_script(*c)).count();
            if unspaced == 0 {
                return 1;
            }
            let has_other_letters = token.chars().any(|c| !is_unspaced_script(c) && is_word_char(c));
            usize::from(has_other_letters)
                + (unspaced + CHARACTERS_PER_UNSPACED_WORD - 1) / CHARACTERS_PER_UNSPACED_WORD
        })
        .sum()
}

fn is_unspaced_script(c: char) -> bool {
    matches!(c as u32,
        0x3040..=0x30FF       // Hiragana, Katakana
        | 0x31F0..=0x31FF     // Katakana phonetic extensions
        | 0x3400..=0x4DBF     // CJK extension A
        | 0x4E00..=0x9FFF     // CJK unified ideographs
        | 0xF900..=0xFAFF     // CJK compatibility ideographs
        | 0xFF66..=0xFF9F     // Halfwidth katakana
        | 0x20000..=0x2A6DF   // CJK extension B
        | 0x0E00..=0x0E7F     // Thai
        | 0x0E80..=0x0EFF     // Lao
        | 0x1000..=0x109F     // Myanmar
        | 0x1780..=0x17FF)    // Khmer
}

#[cfg(test)]
#[path = "turn_admission_tests.rs"]
mod tests;
