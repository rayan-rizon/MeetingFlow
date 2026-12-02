//! Assumed parts of a drafted answer, and the guard that keeps them modest.
//!
//! In an interview, when the profile has background but not the personal example
//! a question asks for, the model drafts a complete answer anchored in the real
//! background and writes every assumed part as ordinary speech inside «…» (see
//! `answer_preferences::missing_details_policy`). The user reads the marks as "this
//! was assumed: say your own version".
//!
//! The prompt forbids digits, money, and names the profile lacks inside a mark,
//! but prompt compliance is 70-97% depending on the model. [`guard_assumed_parts`]
//! is the deterministic backstop. A violating mark is turned back into a neutral
//! label cue («your version») and nothing else in the answer changes: that costs
//! the user one sentence part they must say in their own words, where dropping
//! the answer would leave them with nothing and keeping it would read an invented
//! figure or name aloud to an interviewer. Text outside the marks is not touched
//! here: it stays under the existing profile-fact checks.

use crate::models::{MeetingType, UserProfile};
use once_cell::sync::Lazy;
use regex::Regex;
use std::collections::HashSet;

/// Shown in place of a mark that broke a limit.
pub(crate) const NEUTRAL_CUE: &str = "«your version»";

/// Drafting is an interview behaviour, and only where there is a background to
/// anchor it. A client call or a casual chat gets no invented anecdote, and an
/// empty profile keeps its question-shaped label cues.
pub(crate) fn assumed_parts_allowed(profile: &UserProfile) -> bool {
    profile.meeting_type == MeetingType::Interview
        && !(profile.resume_text.trim().is_empty() && profile.extra_context.trim().is_empty())
}

/// First words of a label cue («your notice period») in the languages the app
/// answers in. A label is a blank to fill in, not an assumption.
const YOUR_WORDS: &[&str] = &[
    "your", "votre", "vos", "tes", "tu", "tus", "su", "sus", "dein", "deine", "deinen",
    "ihr", "ihre", "ihren", "seu", "sua", "seus", "suas", "tuo", "tua", "jouw", "uw", "din", "ditt",
    "dit", "twój", "twoja", "twoje", "ваш", "ваша", "ваше", "ваши", "твой", "твоя", "आपका", "आपकी",
    "आपके", "तुम्हारा", "আপনার", "তোমার", "你的", "您的", "あなたの", "당신의", "ihre", "senin",
    "sizin", "sinun", "teidän",
];

pub(crate) fn is_label_cue(span: &str) -> bool {
    let first = span.split_whitespace().next().unwrap_or("");
    let first = first.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase();
    YOUR_WORDS.contains(&first.as_str())
        || ["你的", "您的", "あなたの", "당신의"].iter().any(|p| span.trim().starts_with(p))
}

/// A mark long enough to be a drafted clause, not a short blank. The meeting
/// report lists blanks to fill in; a finished sentence part is not one.
pub(crate) fn is_drafted_span(span: &str) -> bool {
    !is_label_cue(span) && span.split_whitespace().count() >= 5
}

// MARK: - Sentence ends around marks
//
// A model writes the full stop of a marked sentence INSIDE the mark («I went back
// and compared them.»), and a mark may hold several sentences. A closing » is
// punctuation like a closing quote: it never decides whether a text is finished,
// and no cut may land inside a mark. Every sentence-end, cut-off and truncation
// decision in the core goes through these.

/// Characters that end a sentence (all scripts the app answers in).
pub(crate) fn is_terminator(c: char) -> bool {
    matches!(c, '.' | '!' | '?' | '。' | '！' | '？' | '．' | '।' | '॥' | '؟' | '۔')
}

/// Closing punctuation that may follow a sentence's stop: a closing mark, quote or bracket.
pub(crate) fn is_closer(c: char) -> bool {
    matches!(c, '»' | '”' | '’' | '"' | '\'' | ')' | ']' | '}' | '」' | '』' | '）')
}

/// `text` without trailing whitespace and closers (so ".»" and ".\"" both end on ".").
pub(crate) fn strip_trailing_closers(text: &str) -> &str {
    text.trim_end_matches(|c: char| c.is_whitespace() || is_closer(c))
}

/// Whether the text ends a sentence, ignoring any closing mark, quote or bracket.
pub(crate) fn ends_on_sentence_end(text: &str) -> bool {
    strip_trailing_closers(text).chars().next_back().is_some_and(is_terminator)
}

/// Byte offsets just after each sentence end that lies outside every mark (the stop
/// and any closers after it, but not a following space). A stop inside a mark counts
/// only when the mark closes right after it.
pub(crate) fn safe_sentence_ends(text: &str) -> Vec<usize> {
    let mut ends = Vec::new();
    let mut depth = 0usize;
    let mut after_stop = false;
    for (i, c) in text.char_indices() {
        let next = i + c.len_utf8();
        match c {
            '«' => { depth += 1; after_stop = false; }
            '»' => {
                depth = depth.saturating_sub(1);
                if after_stop && depth == 0 { ends.push(next); }
            }
            c if is_terminator(c) => {
                after_stop = true;
                if depth == 0 { ends.push(next); }
            }
            c if is_closer(c) => {
                if after_stop && depth == 0 {
                    if let Some(last) = ends.last_mut() { *last = next; }
                }
            }
            c if c.is_whitespace() => {}
            _ => after_stop = false,
        }
    }
    ends.dedup();
    ends
}

/// Whether `text` has a « without its », or the reverse.
pub(crate) fn has_unbalanced_marks(text: &str) -> bool {
    let mut depth = 0i32;
    for c in text.chars() {
        match c {
            '«' => depth += 1,
            '»' => { depth -= 1; if depth < 0 { return true; } }
            _ => {}
        }
    }
    depth != 0
}

/// The text after its last sentence end, with whole marks and closers removed: what is left is
/// plain words that never got a stop. A trailing complete mark is a finished clause.
pub(crate) fn unfinished_tail(tail: &str) -> String {
    let mut plain = String::new();
    let mut depth = 0usize;
    for c in tail.chars() {
        match c {
            '«' => depth += 1,
            '»' if depth > 0 => depth -= 1,
            _ if depth == 0 && !is_closer(c) => plain.push(c),
            _ => {}
        }
    }
    plain
}

/// The mark contents of `text`, in order, after nesting is flattened.
#[cfg(test)]
pub(crate) fn spans(text: &str) -> Vec<String> {
    split_marks(&flatten_marks(text)).into_iter().filter_map(|(marked, s)| marked.then_some(s)).collect()
}

/// Make the marks well formed: a nested «a «b» c» keeps only its outer pair, a
/// stray » is dropped, and an unclosed « is dropped (the display regex needs both
/// ends, so an unclosed mark would show as plain text with a stray bracket).
pub(crate) fn flatten_marks(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    let mut depth = 0usize;
    let mut open_at: Option<usize> = None;
    for c in text.chars() {
        match c {
            '«' => {
                depth += 1;
                if depth == 1 {
                    open_at = Some(out.len());
                    out.push(c);
                }
            }
            '»' if depth > 0 => {
                depth -= 1;
                if depth == 0 {
                    out.push(c);
                    open_at = None;
                }
            }
            '»' => {}
            _ => out.push(c),
        }
    }
    if let Some(at) = open_at {
        out.remove(at);
    }
    out
}

/// `(is_mark, text)` pieces of a flattened text; mark pieces exclude the guillemets.
fn split_marks(flat: &str) -> Vec<(bool, String)> {
    let mut pieces = Vec::new();
    let mut rest = flat;
    while let Some(start) = rest.find('«') {
        let after = &rest[start + '«'.len_utf8()..];
        let Some(end) = after.find('»') else { break };
        pieces.push((false, rest[..start].to_string()));
        pieces.push((true, after[..end].to_string()));
        rest = &after[end + '»'.len_utf8()..];
    }
    pieces.push((false, rest.to_string()));
    pieces
}

static NUMBER_WORD_QUANTITY: Lazy<Regex> = Lazy::new(|| {
    // "one" is left out on purpose: "one day I…" and "one of the…" are speech, not a figure.
    Regex::new(r"(?i)\b(?:two|three|four|five|six|seven|eight|nine|ten|eleven|twelve|fifteen|twenty|thirty|forty|fifty|hundred|thousand|million|dozen)\s+(?:percent|per cent|seconds?|minutes?|hours?|days?|weeks?|months?|quarters?|years?|dollars?|euros?|pounds?)\b").unwrap()
});

const CURRENCY_AND_PERCENT: &[char] = &['%', '‰', '$', '£', '€', '¥', '₹', '৳', '₩', '₽', '₺'];

fn profile_words(profile: &UserProfile) -> HashSet<String> {
    // The job description is deliberately absent: it describes the employer, and a
    // tool or name that only it mentions is not something the user has done.
    [&profile.resume_text, &profile.extra_context, &profile.company_name, &profile.role, &profile.industry]
        .iter()
        .flat_map(|text| text.split(|c: char| !crate::response_quality::is_word_char(c)))
        .filter(|w| !w.is_empty())
        .map(str::to_lowercase)
        .collect()
}

/// Acronyms and CamelCase product names (SQL, GitHub), which are names even at
/// the start of a sentence.
fn looks_like_product(token: &str) -> bool {
    let letters: Vec<char> = token.chars().filter(|c| c.is_alphabetic()).collect();
    letters.len() >= 2 && letters.iter().filter(|c| c.is_uppercase()).count() >= 2
}

/// The rule that rejected a mark.
#[derive(Debug, Clone, PartialEq, Eq)]
pub(crate) enum Violation {
    Digit,
    CurrencyOrPercent,
    SpelledQuantity,
    /// A capitalised word in the middle of a sentence, or an acronym / CamelCase
    /// word anywhere, that the profile does not contain.
    Name(String),
}

/// What counts as a name is deliberately narrow, because a false positive deletes a
/// good sentence the user would have said. A capitalised word is a name only in the
/// middle of a sentence, or when it is an acronym or CamelCase product (SQL, GitHub).
/// A capitalised first word of a sentence ("We", "After", "Ultimately") is never one,
/// in any language: that costs a plain name that opens a sentence ("Jenkins was slow"),
/// which the prompt forbids and the outside-the-marks fact checks do not see either.
/// German capitalises every noun, so it has no name check at all.
fn invented_name(span: &str, starts_sentence: bool, known: &HashSet<String>, language: &str) -> Option<String> {
    if language == "de" {
        return None;
    }
    let mut at_start = starts_sentence;
    for raw in span.split_whitespace() {
        let token = raw.trim_matches(|c: char| !c.is_alphanumeric());
        let was_start = at_start;
        at_start = raw.ends_with(['.', '!', '?', '。', '।']);
        let Some(first) = token.chars().next() else { continue };
        if !(first.is_alphabetic() && first.is_uppercase()) || token == "I" || raw.starts_with("I'") || raw.starts_with("I\u{2019}") {
            continue;
        }
        let word = token.trim_end_matches("'s").trim_end_matches("\u{2019}s").to_lowercase();
        if known.contains(&word) {
            continue;
        }
        if looks_like_product(token) || !was_start {
            return Some(token.to_string());
        }
    }
    None
}

fn violation(span: &str, starts_sentence: bool, known: &HashSet<String>, language: &str) -> Option<Violation> {
    if is_label_cue(span) {
        return None;
    }
    if span.chars().any(char::is_numeric) {
        return Some(Violation::Digit);
    }
    if span.chars().any(|c| CURRENCY_AND_PERCENT.contains(&c)) {
        return Some(Violation::CurrencyOrPercent);
    }
    if language == "en" && NUMBER_WORD_QUANTITY.is_match(span) {
        return Some(Violation::SpelledQuantity);
    }
    invented_name(span, starts_sentence, known, language).map(Violation::Name)
}

fn is_abbreviation(word: &str) -> bool {
    matches!(word.trim_matches(|c: char| !c.is_alphabetic() && c != '.').to_lowercase().as_str(), "e.g" | "i.e" | "vs" | "mr" | "mrs" | "dr" | "st" | "no")
}

/// Marks as small as the sentence: the stop of a marked sentence goes outside its
/// mark («…analysis».), and a mark that holds several sentences becomes one mark per
/// sentence. The words are untouched; this only moves punctuation, so the highlight
/// shows what to swap and a bad sentence can be dealt with on its own.
pub(crate) fn tidy_marks(flat: &str) -> String {
    let mut out = String::with_capacity(flat.len() + 8);
    for (marked, piece) in split_marks(flat) {
        if !marked {
            out.push_str(&piece);
            continue;
        }
        // Cut the content into sentences at "stop + space + capital/uncased letter".
        let chars: Vec<(usize, char)> = piece.char_indices().collect();
        let mut sentences: Vec<&str> = Vec::new();
        let mut from = 0usize;
        for (k, &(i, c)) in chars.iter().enumerate() {
            if !is_terminator(c) { continue; }
            let end = i + c.len_utf8();
            let Some(&(_, space)) = chars.get(k + 1) else { continue };
            if !space.is_whitespace() { continue; }
            let rest = piece[end..].trim_start();
            let next_ok = rest.chars().next().is_some_and(|n| n.is_alphabetic() && (n.is_uppercase() || !n.is_lowercase()));
            let word_before = piece[from..i].split_whitespace().last().unwrap_or("");
            if next_ok && !is_abbreviation(word_before) {
                sentences.push(&piece[from..end]);
                from = end;
            }
        }
        sentences.push(&piece[from..]);
        for (index, sentence) in sentences.into_iter().enumerate() {
            let sentence = sentence.trim();
            let body = sentence.trim_end_matches(is_terminator).trim_end();
            let stop = &sentence[body.len()..];
            if body.is_empty() { continue; }
            if index > 0 { out.push(' '); }
            out.push('«');
            out.push_str(body);
            out.push('»');
            out.push_str(stop);
                    }
    }
    out
}

/// A label for the mark when the words just before it say what it stands for.
fn named_label(before: &str) -> Option<&'static str> {
    let b = before.trim_end().trim_end_matches(',').to_lowercase();
    let ends = |suffixes: &[&str]| suffixes.iter().any(|s| b.ends_with(s));
    if ends(&[" about", " regarding", " over"]) { Some("«what it was about»") }
    else if ends(&[" ended with", " ended up", " resulted in", " result was", " outcome was", "in the end"]) { Some("«how it ended»") }
    else if ends(&[" learned", " learned that", " learned to", " lesson was", " taught me"]) { Some("«what you learned»") }
    else if ends(&["view was", "approach was", "opinion was"]) { Some("«your view»") }
    else { None }
}

/// Keep a drafted answer to what its marks may hold. A mark that breaks a limit never
/// stays: when it is a whole sentence the sentence is removed (a lone label cannot be
/// said aloud); when it is part of a sentence it becomes a label named for what it
/// replaces if the words before it say that; otherwise the sentence is removed if the
/// answer still stands without it (at least 8 words left), and only then does the mark
/// become the neutral label «your version». Marks are first tidied (stop outside, one
/// sentence per mark). `language` is that of the answer ("en", "de"…); caseless scripts
/// are checked for digits and currency only. Each rejection logs its rule at debug level.
pub(crate) fn guard_assumed_parts(text: &str, profile: &UserProfile, language: &str) -> String {
    if !text.contains('«') && !text.contains('»') {
        return text.to_string();
    }
    let flat = tidy_marks(&flatten_marks(text));
    let known = profile_words(profile);
    let language = language.split(['-', '_']).next().unwrap_or("en").to_lowercase();

    // Sentences, each with the whitespace after it.
    let mut bounds = safe_sentence_ends(&flat);
    if bounds.last().is_none_or(|&e| !flat[e..].trim().is_empty()) {
        bounds.push(flat.len());
    }
    enum Plan { Keep(String), Replace { drop_whole: bool, fallback: String } }
    let mut plans = Vec::new();
    let mut from = 0usize;
    for end in bounds {
        let mut end = end;
        while flat[end..].starts_with(char::is_whitespace) { end += flat[end..].chars().next().map_or(1, char::len_utf8); }
        let sentence = &flat[from..end];
        from = end;
        let pieces = split_marks(sentence);
        let marks = pieces.iter().filter(|(m, _)| *m).count();
        let mut rejected = false;
        let mut named = String::new();
        let mut fallback = String::new();
        let mut all_named = true;
        let mut before = String::new();
        for (marked, piece) in &pieces {
            if !marked {
                named.push_str(piece); fallback.push_str(piece); before.push_str(piece);
                continue;
            }
            let verdict = violation(piece, before.trim().is_empty(), &known, &language);
            match verdict {
                Some(rule) => {
                    log::debug!("assumed part rejected: {rule:?} ({} chars)", piece.chars().count());
                    rejected = true;
                    fallback.push_str(NEUTRAL_CUE);
                    match named_label(&before) {
                        Some(label) => named.push_str(label),
                        None => { all_named = false; named.push_str(NEUTRAL_CUE); }
                    }
                }
                None => { named.push_str(&format!("«{piece}»")); fallback.push_str(&format!("«{piece}»")); }
            }
            before.push_str(&format!("«{piece}»"));
        }
        if !rejected {
            plans.push(Plan::Keep(sentence.to_string()));
            continue;
        }
        let whole = marks == 1 && split_marks(sentence.trim()).first().is_some_and(|(m, p)| !m && p.trim().is_empty())
            && sentence.trim().trim_end_matches(is_terminator).ends_with('»');
        if whole {
            plans.push(Plan::Replace { drop_whole: true, fallback });
        } else if all_named {
            plans.push(Plan::Keep(named));
        } else {
            plans.push(Plan::Replace { drop_whole: true, fallback });
        }
    }
    // Sentences that stay, to tell whether the answer stands without the removals.
    let standing_words: usize = plans.iter().map(|p| match p {
        Plan::Keep(s) => s.split_whitespace().count(),
        Plan::Replace { .. } => 0,
    }).sum();
    let can_drop = standing_words >= 8;
    let mut out = String::with_capacity(flat.len());
    for plan in plans {
        match plan {
            Plan::Keep(s) => out.push_str(&s),
            Plan::Replace { drop_whole, fallback, .. } => {
                if !(drop_whole && can_drop) { out.push_str(&fallback); }
            }
        }
    }
    out.trim_end().to_string()
}

// MARK: - Marks that address the user
//
// A label cue sits inside a first-person sentence at the spot where the user speaks
// the fact («your name»). A mark that is a sentence of its own, or that opens a
// sentence as its subject, and reads as an instruction to the user («Your previous
// employer was …», «Your specific challenge» would help…) speaks to the user instead
// of to the other person. This runs in every meeting type.

/// Whether a mark reads as a note addressed to the user: it opens with a capitalised
/// "Your"/"You", or it trails off in an ellipsis.
fn addresses_the_user(span: &str) -> bool {
    if span.contains('\u{2026}') {
        return true;
    }
    let first = span.split_whitespace().next().unwrap_or("");
    let word = first.split(['\'', '\u{2019}']).next().unwrap_or("").trim_matches(|c: char| !c.is_alphanumeric());
    word == "Your" || word == "You"
}

/// The first-person sentence for a label mark that opens a sentence, built from the head word
/// of the label (the words after "your", up to a clause word). `rest` is what followed the mark
/// in the original sentence: a "before X" / "after X" phrase in it is kept as the opener
/// ("Before Riverside, I worked at «your previous workplace»."). Only a slot with a known
/// spoken frame is rebuilt; anything else is left to the caller to drop.
fn spoken_frame(span: &str, rest: &str) -> Option<String> {
    const STOP: &[&str] = &["was", "is", "are", "were", "would", "will", "before", "after", "at", "in", "on", "for", "with", "from", "to", "of", "that"];
    let words: Vec<&str> = span.split_whitespace().collect();
    let word = |w: &str| w.trim_matches(|c: char| !c.is_alphanumeric()).to_lowercase();
    if words.first().map(|w| word(w)).as_deref() != Some("your") {
        return None;
    }
    let np: Vec<String> = words[1..].iter().map(|w| word(w)).take_while(|w| !w.is_empty() && !STOP.contains(&w.as_str())).collect();
    let head = np.last()?;
    let label = format!("\u{ab}your {}\u{bb}", np.join(" "));
    let sentence = match head.as_str() {
        "workplace" | "employer" | "company" | "organization" | "organisation" => format!("I worked at {label}"),
        "school" | "university" | "college" => format!("I studied at {label}"),
        "role" | "title" | "position" | "job" => format!("I worked as {label}"),
        "name" => format!("My name is {label}"),
        _ => return None,
    };
    // What followed the mark may only be "was/is before|after X"; anything else is not ours to keep.
    let rest = rest.trim().trim_end_matches(is_terminator).trim();
    let rest = rest.strip_prefix("was ").or_else(|| rest.strip_prefix("is ")).unwrap_or(rest).trim();
    let lower = rest.to_lowercase();
    for opener in ["before", "after"] {
        if let Some(anchor) = lower.strip_prefix(&format!("{opener} ")) {
            let anchor = rest[rest.len() - anchor.len()..].trim();
            if anchor.is_empty() { return None; }
            let cap = opener[..1].to_uppercase() + &opener[1..];
            return Some(format!("{cap} {anchor}, {sentence}"));
        }
    }
    if !rest.is_empty() { return None; }
    if np.iter().any(|w| matches!(w.as_str(), "previous" | "former" | "prior" | "last")) {
        return Some(format!("Before that, {sentence}"));
    }
    Some(sentence)
}

/// A drafted mark that carries a label addressed to the user ("I am leaving for your reason
/// for changing jobs") is shrunk to the label alone: the words before it become plain text.
/// The rule is by exclusion, because the user's own facts are open-ended:
/// - the mark does not itself start with "your" (that is a plain label);
/// - a first-person word is in the mark before "your", or within the 3 unmarked words just before the mark;
/// - "your" follows a governing word that makes it a fact of the speaker's own (at, in, for, from,
///   as, under, is, was, by), so "I admire your honesty" stays;
/// - the label (to the end of the mark, or a comma / "and" / "but" / "so" / "because") has at least
///   one noun and names nothing of the other side: team, company, organisation, business, work,
///   product, customers, clients, mission, goals, priorities, challenges, needs, culture, values,
///   question, time (this includes "your team ... your marketing work");
/// - the mark before the label is not about joining or helping them (join, help, contribute,
///   bring, support, learn, grow, add).
/// Anything else stays byte-identical.
fn shrink_first_person_labels(flat: &str) -> String {
    const FIRST: &[&str] = &["i", "i've", "i'd", "i'm", "i\u{2019}ve", "i\u{2019}d", "i\u{2019}m", "my", "we", "our", "we've", "we'd"];
    const GOVERN: &[&str] = &["at", "in", "for", "from", "as", "under", "is", "was", "by"];
    const THEIRS: &[&str] = &[
        "team", "teams", "company", "organisation", "organization", "business", "work", "product", "products",
        "customers", "clients", "mission", "goals", "priorities", "challenges", "needs", "culture", "values",
        "question", "questions", "time",
    ];
    const JOINING: &[&str] = &["join", "joining", "help", "helping", "contribute", "contributing", "bring", "support", "supporting", "learn", "learning", "grow", "growing", "add"];
    const BOUNDARY: &[&str] = &["and", "but", "so", "because"];
    let norm = |w: &str| w.trim_matches(|c: char| !c.is_alphanumeric() && c != '\'' && c != '\u{2019}').to_lowercase();
    let mut out = String::with_capacity(flat.len());
    for (marked, piece) in split_marks(flat) {
        if !marked {
            out.push_str(&piece);
            continue;
        }
        let words: Vec<&str> = piece.split_whitespace().collect();
        let keep = || format!("\u{ab}{piece}\u{bb}");
        let Some(at) = words.iter().position(|w| norm(w) == "your") else { out.push_str(&keep()); continue };
        let before_mark: Vec<String> = out.split_whitespace().rev().take(3).map(|w| norm(w)).collect();
        let first_person = words[..at].iter().any(|w| FIRST.contains(&norm(w).as_str())) || before_mark.iter().any(|w| FIRST.contains(&w.as_str()));
        if at == 0
            || !first_person
            || !GOVERN.contains(&norm(words[at - 1]).as_str())
            || words[..at].iter().any(|w| JOINING.contains(&norm(w).as_str()))
        {
            out.push_str(&keep());
            continue;
        }
        let mut end = at + 1;
        while end < words.len() && !words[end].ends_with(',') && !BOUNDARY.contains(&norm(words[end]).as_str()) {
            end += 1;
        }
        // `end` is one past the last label word (a word with a comma is included, then trimmed).
        let last = if end < words.len() && words[end].ends_with(',') { end + 1 } else { end };
        let label: Vec<&str> = words[at..last].iter().map(|w| w.trim_end_matches(|c: char| c == ',' || is_terminator(c))).collect();
        if label.len() < 2 || label.iter().any(|w| THEIRS.contains(&norm(w).as_str())) {
            out.push_str(&keep());
            continue;
        }
        out.push_str(&words[..at].join(" "));
        out.push_str(&format!(" \u{ab}{}\u{bb}", label.join(" ")));
        let tail = words[last..].join(" ");
        let comma = if words[last - 1].ends_with(',') { "," } else { "" };
        out.push_str(comma);
        if !tail.is_empty() { out.push(' '); out.push_str(&tail); }
    }
    out
}

/// Repairs marks that address the user instead of speaking as the user. A mark that is
/// a whole sentence and names a slot becomes a first-person sentence around a lower-case
/// label; otherwise its sentence is dropped when a whole answer remains, and the text is
/// left alone when it does not. Ordinary label cues and drafted assumptions are untouched,
/// and text that needs no repair is returned exactly as given.
pub(crate) fn repair_addressed_marks(text: &str) -> String {
    if !text.contains('\u{ab}') {
        return text.to_string();
    }
    // Read "..." as an ellipsis inside a mark before the stops are moved outside it.
    let flat: String = split_marks(&flatten_marks(text))
        .into_iter()
        .map(|(marked, piece)| if marked { format!("\u{ab}{}\u{bb}", piece.replace("...", "\u{2026}")) } else { piece })
        .collect();
    let tidied = tidy_marks(&flat);
    let flat = shrink_first_person_labels(&tidied);
    let mut bounds = safe_sentence_ends(&flat);
    if bounds.last().is_none_or(|&e| !flat[e..].trim().is_empty()) {
        bounds.push(flat.len());
    }
    // (sentence, replaceable): a dropped sentence is None.
    let mut kept: Vec<(String, Option<Option<String>>)> = Vec::new();
    let mut from = 0usize;
    for mut end in bounds {
        while flat[end..].starts_with(char::is_whitespace) { end += flat[end..].chars().next().map_or(1, char::len_utf8); }
        let sentence = &flat[from..end];
        from = end;
        let pieces = split_marks(sentence);
        let leading = pieces.len() >= 2 && !pieces[0].0 && pieces[0].1.trim().is_empty() && pieces[1].0 && (addresses_the_user(&pieces[1].1) || is_label_cue(&pieces[1].1));
        if !leading {
            kept.push((sentence.to_string(), None));
            continue;
        }
        let rest: String = pieces[2..].iter().map(|(_, p)| p.as_str()).collect();
        let frame = spoken_frame(&pieces[1].1, &rest);
        kept.push((sentence.to_string(), Some(frame.map(|f| {
            let stop: String = rest.trim().chars().rev().find(|c| is_terminator(*c)).into_iter().collect();
            let gap = &sentence[sentence.trim_end().len()..];
            format!("{f}{}{gap}", if stop.is_empty() { "." } else { stop.as_str() })
        }))));
    }
    if kept.iter().all(|(_, repair)| repair.is_none()) {
        return if flat != tidied { flat } else { text.to_string() };
    }
    let mut out = String::with_capacity(flat.len());
    for (sentence, repair) in &kept {
        match repair {
            None => out.push_str(sentence),
            Some(Some(rebuilt)) => out.push_str(rebuilt),
            Some(None) => {}
        }
    }
    let out = out.trim().to_string();
    let whole = out.split_whitespace().count() >= 3 && ends_on_sentence_end(&out) && !has_unbalanced_marks(&out);
    if whole { out } else { text.to_string() }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn background() -> UserProfile {
        UserProfile {
            resume_text: "Backend engineer at Northstar Commerce. Python, Redis. Led the checkout project with a team of four; failed orders fell from 4% to 1.5%.".into(),
            ..UserProfile::default()
        }
    }
    fn guard(text: &str) -> String {
        guard_assumed_parts(text, &background(), "en")
    }
    const BASE: &str = "I worked with Python on the checkout project every single week. ";

    #[test]
    fn a_mark_that_addresses_the_user_is_rebuilt_or_dropped() {
        let rebuilt = repair_addressed_marks("I've worked at Brightleaf Foods for four years. «Your previous employer before Brightleaf Foods was …».");
        assert_eq!(rebuilt, "I've worked at Brightleaf Foods for four years. Before that, I worked at «your previous employer».");
        let dots = repair_addressed_marks("I've worked there for four years. «Your previous employer was ...»");
        assert_eq!(dots, "I've worked there for four years. Before that, I worked at «your previous employer».");
        let subject = repair_addressed_marks("I have analyzed campaign performance for a launch. «Your specific challenge» would help me say whether that is relevant.");
        assert_eq!(subject, "I have analyzed campaign performance for a launch.");
        // No slot and nothing else to say: left alone.
        let alone = "«Your specific challenge» would help me say.";
        assert_eq!(repair_addressed_marks(alone), alone);
    }

    #[test]
    fn a_label_inside_a_first_person_mark_gets_its_own_mark() {
        let live = "I've worked at Brightleaf Foods for four years. «Before that, I worked at your previous employer».";
        assert_eq!(repair_addressed_marks(live), "I've worked at Brightleaf Foods for four years. Before that, I worked at «your previous employer».");
        let middle = "«I studied at your university, and I liked it».";
        assert_eq!(repair_addressed_marks(middle), "I studied at «your university», and I liked it.");
        for text in [
            "«I would like to bring that analytical experience to your team and learn more about the challenges your marketing work is focused on».",
            "My name is «your name».",
            "My salary expectation is «your salary expectation».",
            "I'd expect «your salary expectation», depending on the role's scope.",
            "At Brightleaf Foods, I «disagreed with a teammate about how to approach an analysis».",
        ] {
            assert_eq!(repair_addressed_marks(text), text);
        }
    }

    #[test]
    fn a_label_that_opens_a_sentence_is_rebuilt_as_first_person_speech() {
        assert_eq!(repair_addressed_marks("«your previous workplace» before Riverside."), "Before Riverside, I worked at «your previous workplace».");
        let natural = "«your previous workplace» was before Riverside General. My nursing experience since then has been on the surgical ward.";
        assert_eq!(repair_addressed_marks(natural), "Before Riverside General, I worked at «your previous workplace». My nursing experience since then has been on the surgical ward.");
        assert_eq!(repair_addressed_marks("«your name» is on the badge. I work on the ward."), "I work on the ward.");
    }

    #[test]
    fn a_label_fused_into_a_drafted_mark_gets_its_own_mark() {
        let live = "I am «leaving for your reason for changing jobs». My work on the ward has included training new nurses, and «I am looking for your next step or opportunity».";
        assert_eq!(
            repair_addressed_marks(live),
            "I am leaving for «your reason for changing jobs». My work on the ward has included training new nurses, and I am looking for «your next step or opportunity»."
        );
        for text in [
            "«I would like to bring that analytical experience to your team and learn more about the challenges your marketing work is focused on».",
            "«the way your team uses marketing data to guide decisions appeals to me».",
            "I «admire your honesty about the role».",
            "I would love to «work at your company».",
        ] {
            assert_eq!(repair_addressed_marks(text), text);
        }
    }

    #[test]
    fn ordinary_cues_and_drafted_assumptions_are_not_repaired() {
        for text in [
            "My name is «your name». I studied at «where you studied».",
            "At Brightleaf Foods, I «disagreed with a teammate about how to approach an analysis». «I listened to their view, explained my reasoning, and we agreed on a way to move forward».",
            "No marks here at all.",
        ] {
            assert_eq!(repair_addressed_marks(text), text);
        }
    }

    #[test]
    fn drafting_needs_an_interview_and_a_background() {
        assert!(assumed_parts_allowed(&background()));
        assert!(!assumed_parts_allowed(&UserProfile::default()));
        let notes = UserProfile { extra_context: "Prefers async work.".into(), ..UserProfile::default() };
        assert!(assumed_parts_allowed(&notes));
        let client = UserProfile { meeting_type: MeetingType::SalesCall, ..background() };
        assert!(!assumed_parts_allowed(&client));
    }

    #[test]
    fn a_clean_drafted_answer_is_untouched() {
        let answer = "On the checkout project, a teammate and I disagreed about «whether to release the change all at once or in steps». I «suggested we try it with a small group first», and «we agreed to roll it out step by step».";
        assert_eq!(guard(answer), answer);
    }

    #[test]
    fn a_stop_inside_a_mark_moves_outside_and_a_long_mark_becomes_one_mark_per_sentence() {
        assert_eq!(guard("I «went back and compared them.»"), "I «went back and compared them».");
        assert_eq!(
            guard("Early on, «I looked at the overall results. I then split them by segment. That taught me to check the detail.»"),
            "Early on, «I looked at the overall results». «I then split them by segment». «That taught me to check the detail»."
        );
        // 3.5 and "e.g. " are not sentence ends.
        assert_eq!(tidy_marks("It was «about 3.5 times, e.g. Monday.»"), "It was «about 3.5 times, e.g. Monday».");
    }

    #[test]
    fn a_bad_mark_that_is_part_of_a_sentence_drops_that_sentence_when_the_answer_stands() {
        let out = guard(&format!("{BASE}I «cut the delay by 20 minutes», and «we agreed on a safer rollout»."));
        assert_eq!(out, BASE.trim());
    }

    #[test]
    fn a_bad_mark_that_is_a_whole_sentence_is_removed_not_left_as_a_lone_label() {
        let out = guard(&format!("{BASE}«We saved about $5k a month.» I «kept it simple»."));
        assert_eq!(out, format!("{BASE}I «kept it simple»."));
    }

    #[test]
    fn the_neutral_label_is_the_last_resort() {
        assert_eq!(guard("I «moved the build to Jenkins»."), "I «your version».");
        assert_eq!(guard("«We saved $5k.»"), "«your version».");
    }

    #[test]
    fn a_label_is_named_for_what_it_replaces_when_the_words_before_it_say_so() {
        let out = guard(&format!("{BASE}We disagreed about «whether to ship by Friday 12 June». It ended with «a safer rollout for 3 teams»."));
        assert_eq!(out, format!("{BASE}We disagreed about «what it was about». It ended with «how it ended»."));
    }

    #[test]
    fn money_percent_and_spelled_out_quantities_are_violations() {
        for span in ["we saved $5k", "it improved by two percent", "we saved 12%", "it took two weeks", "€3 per order", "it took about three days"] {
            assert_eq!(violation(span, false, &HashSet::new(), "en").is_some(), true, "{span}");
        }
        // Not figures: idioms with "one", and spoken counts of nothing in particular.
        for span in ["one day I raised it", "one of the options", "we looked at it first"] {
            assert_eq!(violation(span, false, &HashSet::new(), "en"), None, "{span}");
        }
    }

    #[test]
    fn only_a_reliable_name_is_a_name() {
        let known = profile_words(&background());
        let v = |s: &str, start: bool| violation(s, start, &known, "en");
        // Mid-sentence capital and acronym/CamelCase products the profile lacks.
        assert_eq!(v("moved the build to Jenkins", false), Some(Violation::Name("Jenkins".into())));
        assert_eq!(v("asked Maria to review it", false), Some(Violation::Name("Maria".into())));
        assert_eq!(v("SQL helped us", true), Some(Violation::Name("SQL".into())));
        assert_eq!(v("tracked it in GitHub", false), Some(Violation::Name("GitHub".into())));
        // From the profile.
        assert_eq!(v("wrote a script in Python", false), None);
        assert_eq!(v("at Northstar Commerce", false), None);
        // Sentence openers are never names, whatever the word.
        for opener in ["We agreed", "After that I asked", "Together we chose", "Ultimately it went well", "Afterwards I checked", "Following that, I wrote it up", "Overall it helped", "Instead I proposed a pilot"] {
            assert_eq!(v(opener, true), None, "{opener}");
        }
    }

    #[test]
    fn label_cues_are_never_judged() {
        let a = "I studied at «your university» for «your 4 years».";
        assert_eq!(guard(a), a);
    }

    #[test]
    fn non_latin_marks_check_digits_but_have_no_capitals_to_check() {
        let clean = "আমি «একটি ছোট দলের সাথে আগে চেষ্টা করার প্রস্তাব দিয়েছিলাম» এবং আমরা একমত হয়েছিলাম।";
        assert_eq!(guard(clean), clean);
        assert_eq!(guard("আমি «৫ জনের দল নিয়ে কাজ করেছি»।"), "আমি «your version»।");
        let cjk = "我«建议先小范围试一下»。";
        assert_eq!(guard(cjk), cjk);
        assert_eq!(guard("我«把时间缩短了30分钟»。"), "我«your version»。");
    }

    #[test]
    fn german_capitals_are_not_names() {
        let a = "Ich «habe vorgeschlagen, zuerst mit einer kleinen Gruppe zu starten».";
        assert_eq!(guard_assumed_parts(a, &background(), "de"), a);
        assert_eq!(guard_assumed_parts(a, &background(), "de-DE"), a);
    }

    #[test]
    fn nested_and_unclosed_marks_are_made_well_formed() {
        assert_eq!(flatten_marks("I «suggested «a small group» first» ok"), "I «suggested a small group first» ok");
        assert_eq!(flatten_marks("I «suggested a small group first ok"), "I suggested a small group first ok");
        assert_eq!(flatten_marks("I suggested» a small group"), "I suggested a small group");
        assert_eq!(guard("I «suggested «a pilot with 3 people» first»."), "I «your version».");
        assert_eq!(guard("I «suggested a pilot with 3 people first. We agreed."), "I suggested a pilot with 3 people first. We agreed.");
        assert_eq!(spans("a «b «c» d» e «f»"), vec!["b c d", "f"]);
    }

    #[test]
    fn drafted_spans_are_told_from_blanks() {
        assert!(is_drafted_span("suggested we try it with a small group first"));
        assert!(!is_drafted_span("your part in the project and how it ended"));
        assert!(!is_drafted_span("what you did"));
        assert!(!is_drafted_span("votre rôle dans le projet de caisse"));
    }

    #[test]
    fn text_without_marks_is_returned_as_is() {
        assert_eq!(guard("I led the checkout project with Python."), "I led the checkout project with Python.");
    }

    #[test]
    fn a_closing_mark_is_a_closing_quote_to_the_sentence_helpers() {
        assert!(ends_on_sentence_end("It went well.»"));
        assert!(ends_on_sentence_end("He said \"fine.\""));
        assert!(!ends_on_sentence_end("It went «well»"));
        let t = "A. «B. C.» D";
        assert_eq!(safe_sentence_ends(t).iter().map(|&e| &t[..e]).collect::<Vec<_>>(), vec!["A.", "A. «B. C.»"]);
        assert!(has_unbalanced_marks("a «b") && has_unbalanced_marks("a» b") && !has_unbalanced_marks("a «b» c"));
        assert!(unfinished_tail("» «your version»").trim().is_empty());
        assert_eq!(unfinished_tail(" and then «x» we left").split_whitespace().count(), 4);
    }
}
