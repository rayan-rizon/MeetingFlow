//! Turns noisy speech-recognition hypotheses into an append-only draft for
//! display.
//!
//! Shared by macOS (`TranscriptDraftStabilizer.swift`) and Windows
//! (`TranscriptDraftStabilizer.cs`). Recognizers revise their raw result
//! freely; the transcript reveals a word only after several consecutive
//! hypotheses agree on it, and the last word stays guarded because it is the
//! one most likely to be incomplete.
//!
//! Words are compared without surrounding punctuation, case or Latin accents.
//! The displayed word is the newest hypothesis's spelling, so a later
//! recognizer pass that adds punctuation or capitalisation shows it.

use std::sync::Mutex;

use unicode_normalization::UnicodeNormalization;

use crate::foundation_text::trim_punctuation;

#[derive(Debug, Clone, PartialEq)]
struct Word {
    display: String,
    comparison: String,
}

/// Lowercased, Latin accents removed ("Résumé" and "resume" agree). Other
/// scripts keep their marks: a Bengali vowel sign changes the word.
fn comparison_form(word: &str) -> String {
    word.to_lowercase()
        .nfd()
        .filter(|c| !('\u{0300}'..='\u{036F}').contains(c))
        .nfc()
        .collect()
}

fn words_in(text: &str) -> Vec<Word> {
    text.split_whitespace()
        .filter_map(|raw| {
            let comparison = comparison_form(trim_punctuation(raw));
            (!comparison.is_empty()).then(|| Word { display: raw.to_string(), comparison })
        })
        .collect()
}

fn starts_with(words: &[Word], prefix: &[Word]) -> bool {
    words.len() >= prefix.len() && words.iter().zip(prefix).all(|(a, b)| a.comparison == b.comparison)
}

/// The most words at the end of `stable` that open `incoming`.
fn longest_overlap(stable: &[Word], incoming: &[Word]) -> usize {
    let maximum = stable.len().min(incoming.len());
    (1..=maximum)
        .rev()
        .find(|&count| {
            stable[stable.len() - count..]
                .iter()
                .zip(&incoming[..count])
                .all(|(a, b)| a.comparison == b.comparison)
        })
        .unwrap_or(0)
}

/// The words every hypothesis agrees on from the start, spelled as the newest
/// one spells them.
fn common_prefix(hypotheses: &[Vec<Word>]) -> Vec<Word> {
    let (Some(shortest), Some(newest)) = (hypotheses.iter().map(Vec::len).min(), hypotheses.last()) else {
        return Vec::new();
    };
    (0..shortest)
        .take_while(|&index| hypotheses.iter().all(|h| h[index].comparison == newest[index].comparison))
        .map(|index| newest[index].clone())
        .collect()
}

#[derive(Debug, Default)]
struct DraftState {
    recent: Vec<Vec<Word>>,
    stable: Vec<Word>,
}

impl DraftState {
    fn text(&self) -> String {
        self.stable.iter().map(|w| w.display.as_str()).collect::<Vec<_>>().join(" ")
    }
}

/// One lane's display draft.
#[derive(uniffi::Object)]
pub struct TranscriptDraftLedger {
    agreement_count: usize,
    guarded_trailing_words: usize,
    state: Mutex<DraftState>,
}

#[uniffi::export]
impl TranscriptDraftLedger {
    /// `agreement_count` consecutive hypotheses (at least 2) must agree before
    /// a word shows; the last `guarded_trailing_words` of them never show early.
    #[uniffi::constructor]
    pub fn new(agreement_count: u32, guarded_trailing_words: u32) -> std::sync::Arc<Self> {
        std::sync::Arc::new(Self {
            agreement_count: agreement_count.max(2) as usize,
            guarded_trailing_words: guarded_trailing_words as usize,
            state: Mutex::new(DraftState::default()),
        })
    }

    /// The draft shown so far.
    pub fn text(&self) -> String {
        self.lock().text()
    }

    /// Accepts the newest full hypothesis and returns the append-only text
    /// that is safe to show.
    pub fn ingest(&self, hypothesis: String) -> String {
        let mut state = self.lock();
        let mut words = words_in(&hypothesis);
        if words.is_empty() {
            return state.text();
        }

        // A rolling audio window drops a different set of opening words on
        // every pass. Align it to the accepted draft before comparing recent
        // hypotheses; comparing raw prefixes never reaches agreement once the
        // window moves. Only an exact overlap of two or more words bridges it,
        // and new words still need consensus.
        if !state.stable.is_empty() && !starts_with(&words, &state.stable) {
            let overlap = longest_overlap(&state.stable, &words);
            if overlap >= 2 {
                words = state.stable.iter().cloned().chain(words.into_iter().skip(overlap)).collect();
            }
        }

        state.recent.push(words);
        if state.recent.len() > self.agreement_count {
            let excess = state.recent.len() - self.agreement_count;
            state.recent.drain(..excess);
        }
        if state.recent.len() < self.agreement_count {
            return state.text();
        }

        let agreed = common_prefix(&state.recent);
        let safe_count = agreed.len().saturating_sub(self.guarded_trailing_words);
        let promotable = &agreed[..safe_count];
        if promotable.is_empty() {
            return state.text();
        }

        if state.stable.is_empty() {
            state.stable = promotable.to_vec();
        } else if starts_with(promotable, &state.stable) {
            let known = state.stable.len();
            state.stable.extend_from_slice(&promotable[known..]);
        } else {
            // Once the window moves forward, a hypothesis can begin in the
            // middle of the shown draft. Join only across a verified overlap of
            // two or more words, so the draft never splices fragments.
            let overlap = longest_overlap(&state.stable, promotable);
            if overlap >= 2 {
                state.stable.extend_from_slice(&promotable[overlap..]);
            }
        }
        state.text()
    }

    /// Start over: a new turn.
    pub fn reset(&self) {
        *self.lock() = DraftState::default();
    }
}

impl TranscriptDraftLedger {
    fn lock(&self) -> std::sync::MutexGuard<'_, DraftState> {
        self.state.lock().unwrap_or_else(std::sync::PoisonError::into_inner)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn feed(ledger: &TranscriptDraftLedger, hypotheses: &[&str]) -> String {
        hypotheses.iter().map(|h| ledger.ingest((*h).to_string())).last().unwrap_or_default()
    }

    #[test]
    fn words_show_only_after_three_hypotheses_agree_and_the_last_stays_guarded() {
        let ledger = TranscriptDraftLedger::new(3, 1);
        assert_eq!(feed(&ledger, &["tell me", "tell me about"]), "");
        assert_eq!(ledger.ingest("tell me about your".into()), "tell");
        // Agreed: "tell me about" (the oldest of the three is the shortest); one word stays guarded.
        assert_eq!(ledger.ingest("tell me about your project".into()), "tell me");
    }

    #[test]
    fn the_shown_draft_never_takes_words_back() {
        let ledger = TranscriptDraftLedger::new(2, 0);
        feed(&ledger, &["we shipped it", "we shipped it"]);
        assert_eq!(ledger.text(), "we shipped it");
        // A revision that disagrees is not shown, and nothing is removed.
        assert_eq!(feed(&ledger, &["we skipped it", "we skipped it"]), "we shipped it");
    }

    #[test]
    fn agreement_ignores_case_edge_punctuation_and_latin_accents() {
        let ledger = TranscriptDraftLedger::new(2, 0);
        assert_eq!(feed(&ledger, &["Send the resume", "send the Résumé."]), "send the Résumé.");
    }

    #[test]
    fn the_newest_spelling_is_shown() {
        let ledger = TranscriptDraftLedger::new(2, 0);
        assert_eq!(feed(&ledger, &["okay so", "Okay, so"]), "Okay, so");
    }

    #[test]
    fn a_moving_window_is_bridged_by_a_two_word_overlap_only() {
        let ledger = TranscriptDraftLedger::new(2, 0);
        feed(&ledger, &["one two three four", "one two three four"]);
        // The window dropped "one two"; "three four" bridges it.
        assert_eq!(feed(&ledger, &["three four five six", "three four five six"]), "one two three four five six");
        // A single shared word does not.
        assert_eq!(feed(&ledger, &["six seven", "six seven"]), "one two three four five six");
    }

    #[test]
    fn punctuation_only_hypotheses_and_reset() {
        let ledger = TranscriptDraftLedger::new(2, 0);
        assert_eq!(ledger.ingest("…".into()), "");
        feed(&ledger, &["hello there", "hello there"]);
        ledger.reset();
        assert_eq!(ledger.text(), "");
    }

    #[test]
    fn bengali_marks_still_tell_words_apart() {
        assert_ne!(comparison_form("কি"), comparison_form("কী"));
        assert_eq!(comparison_form("Café"), "cafe");
    }
}
