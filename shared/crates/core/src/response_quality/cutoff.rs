use super::constants::{NUMBERED_LIST_PREFIX, TRAILING_CONNECTOR_WORDS};
use super::text::{is_sentence_terminator, trim_punctuation, trim_ws_nl, word_count, words};

/// `hasUnbalancedDelimiters`
pub fn has_unbalanced_delimiters(text: &str) -> bool {
    if count_token(text, "**") % 2 != 0 {
        return true;
    }
    if count_token(text, "`") % 2 != 0 {
        return true;
    }
    let count = |ch: char| text.chars().filter(|&c| c == ch).count();
    if count('[') > count(']') {
        return true;
    }
    if count('(') > count(')') {
        return true;
    }
    if count('{') > count('}') {
        return true;
    }
    // A mark that never closed was cut mid-clause.
    crate::assumed_parts::has_unbalanced_marks(text)
}

/// Swift `count(of:in:)` = components(separatedBy:).count - 1.
fn count_token(text: &str, token: &str) -> usize {
    if token.is_empty() {
        return 0;
    }
    text.matches(token).count()
}

enum FenceStatus {
    Unclosed,
    ClosedAtEnd,
    Other,
}

fn fence_status(text: &str) -> FenceStatus {
    let mut open = None;
    let mut lines = text.trim_end().lines().map(str::trim_start).peekable();
    while let Some(line) = lines.next() {
        let Some((marker, suffix)) = fence_line(line) else { continue };
        let Some(expected) = open else {
            open = Some(marker);
            continue;
        };
        if marker.starts_with(expected) && suffix.trim().is_empty() {
            if lines.peek().is_none() {
                return FenceStatus::ClosedAtEnd;
            }
            open = None;
        }
    }
    if open.is_some() { FenceStatus::Unclosed } else { FenceStatus::Other }
}

fn fence_line(line: &str) -> Option<(&str, &str)> {
    let marker @ (b'`' | b'~') = *line.as_bytes().first()? else { return None };
    let width = line.bytes().take_while(|&byte| byte == marker).count();
    (width >= 3).then(|| line.split_at(width))
}

/// `isLikelyCutOff`
pub fn is_likely_cut_off(response_text: &str, policy: CutOffPolicy) -> bool {
    CutOffEvaluation::new(response_text, policy)
        .map(|evaluation| evaluation.is_cut_off())
        .unwrap_or(false)
}

#[derive(Clone, Copy)]
pub struct CutOffPolicy {
    pub minimum_words_for_signal: i32,
    pub is_brief: bool,
    pub is_role_play: bool,
    pub has_policy: bool,
}

struct CutOffEvaluation<'a> {
    text: &'a str,
    words: Vec<&'a str>,
    word_count: i32,
    last_character: char,
    policy: CutOffPolicy,
}

impl<'a> CutOffEvaluation<'a> {
    fn new(response_text: &'a str, policy: CutOffPolicy) -> Option<Self> {
        let text = trim_ws_nl(response_text);
        if text.is_empty() {
            return None;
        }

        let words = words(text);
        let word_count = word_count(text) as i32;
        // A closing mark is punctuation like a closing quote: ".»" ends on ".".
        let last_character = crate::assumed_parts::strip_trailing_closers(text)
            .chars()
            .last()
            .or_else(|| text.chars().last())?;

        Some(Self {
            text,
            words,
            word_count,
            last_character,
            policy,
        })
    }

    fn is_cut_off(&self) -> bool {
        match fence_status(self.text) {
            FenceStatus::Unclosed => return true,
            FenceStatus::ClosedAtEnd => return self.text.starts_with("ERROR:"),
            FenceStatus::Other => {}
        }
        if self.is_error_or_short() {
            return self.text.starts_with("ERROR:");
        }
        if self.has_definite_cutoff_marker() {
            return true;
        }
        if self.has_definite_completion_marker() {
            return false;
        }
        self.has_incomplete_tail()
    }

    fn is_error_or_short(&self) -> bool {
        self.text.starts_with("ERROR:") || self.word_count < self.policy.minimum_words_for_signal
    }

    fn has_definite_cutoff_marker(&self) -> bool {
        has_unbalanced_delimiters(self.text)
            || has_suspicious_ending(self.last_character)
            || self.ends_on_connector_word()
    }

    /// A trailing "and" / "the" means the text stopped mid-phrase. The same
    /// words end complete sentences ("...5,900 each.", "I'll handle it.", "...is
    /// what this is."), so a closing full stop clears the signal.
    fn ends_on_connector_word(&self) -> bool {
        !is_sentence_terminator(self.last_character)
            && TRAILING_CONNECTOR_WORDS.contains(trailing_word(&self.words).as_str())
    }

    fn has_definite_completion_marker(&self) -> bool {
        has_hard_stop(self.last_character) || has_completed_list(self.text)
    }

    fn has_incomplete_tail(&self) -> bool {
        let has_sentence_ending = has_sentence_ending(self.text);
        if has_trailing_fragment_after_sentence_end(self.text) {
            return true;
        }
        if !has_sentence_ending && self.word_count >= self.policy.minimum_words_for_signal + 8 {
            return true;
        }
        if allows_brief_unpunctuated_ending(
            self.policy.has_policy,
            self.policy.is_brief,
            self.policy.is_role_play,
            self.word_count,
        ) {
            return false;
        }
        self.last_character.is_alphabetic() && !has_sentence_ending
    }
}

fn has_suspicious_ending(character: char) -> bool {
    [',', ':', ';', '-', '(', '[', '{', '`', '/', '\\'].contains(&character)
}

fn has_hard_stop(character: char) -> bool {
    is_sentence_terminator(character)
        || [')', ']', '}', '"', '\'', '」', '』', '）', '”'].contains(&character)
}

fn trailing_word(words: &[&str]) -> String {
    words
        .last()
        .map(|w| trim_punctuation(&w.to_lowercase()).to_string())
        .unwrap_or_default()
}

fn has_sentence_ending(text: &str) -> bool {
    text.chars().any(is_sentence_terminator)
}

fn has_completed_list(text: &str) -> bool {
    text.split('\n')
        .map(|l| l.trim_matches(|c: char| c == ' ' || c == '\t'))
        .filter(|line| {
            line.starts_with("- ") || line.starts_with("* ") || NUMBERED_LIST_PREFIX.is_match(line)
        })
        .count()
        >= 2
}

fn has_trailing_fragment_after_sentence_end(text: &str) -> bool {
    let Some(last_idx) = text
        .char_indices()
        .rev()
        .find(|&(_, c)| is_sentence_terminator(c))
        .map(|(i, c)| i + c.len_utf8())
    else {
        return false;
    };

    // Closers after the stop (".»", ".\"") belong to the sentence, and a finished
    // mark after it is a clause, not a fragment.
    word_count(trim_ws_nl(&crate::assumed_parts::unfinished_tail(&text[last_idx..]))) >= 2
}

fn allows_brief_unpunctuated_ending(
    has_policy: bool,
    is_brief: bool,
    is_role_play: bool,
    word_count: i32,
) -> bool {
    has_policy && (is_brief || is_role_play) && word_count <= 12
}

/// `checkTruncationArtifact` — computes minWordsForSignal from policy.minWords
/// and returns the 0.45 penalty when `isLikelyCutOff`.
pub fn check_truncation_artifact(
    text: &str,
    min_words: i32,
    is_brief: bool,
    is_role_play: bool,
) -> f32 {
    let min_words_for_signal = (min_words / 3).clamp(4, 24);
    let policy = CutOffPolicy {
        minimum_words_for_signal: min_words_for_signal,
        is_brief,
        is_role_play,
        has_policy: true,
    };
    if is_likely_cut_off(text, policy) {
        0.45
    } else {
        0.0
    }
}
