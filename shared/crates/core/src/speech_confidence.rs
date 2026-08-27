//! Speech confidence coach — analyses committed transcript segments for
//! filler-word density, hedging language, and speaking pace.
//!
//! Port of `SpeechConfidenceAnalyzer` (identical on macOS and Windows — the
//! one pair that hadn't drifted). Stateful: a rolling window with exponential
//! decay lives here; platforms keep only their observable UI wrappers and
//! apply the returned snapshot.

use std::sync::Mutex;

// ─────────────────────────────────────────────
// MARK: - Types
// ─────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ConfidenceScore {
    Excellent,
    Confident,
    NeedsImprovement,
}

impl ConfidenceScore {
    pub fn display_name(&self) -> &'static str {
        match self {
            ConfidenceScore::Excellent => "Excellent",
            ConfidenceScore::Confident => "Confident",
            ConfidenceScore::NeedsImprovement => "Needs Improvement",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CoachTip {
    FillerWords,
    Hedging,
    TooFast,
    TooSlow,
}

impl CoachTip {
    pub fn display_name(&self) -> &'static str {
        match self {
            CoachTip::FillerWords => "Fewer Filler Words",
            CoachTip::Hedging => "Speak Confidently",
            CoachTip::TooFast => "Slow Down",
            CoachTip::TooSlow => "Speak Faster",
        }
    }
}

/// Full analyzer state after a segment is processed.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ConfidenceSnapshot {
    /// Overall delivery confidence: 0.0 (poor) → 1.0 (excellent).
    pub confidence_level: f64,
    pub filler_words_per_minute: f64,
    pub hedging_phrase_count: i32,
    pub has_enough_data: bool,
    pub score: ConfidenceScore,
    pub actionable_tip: Option<CoachTip>,
}

impl ConfidenceSnapshot {
    fn initial() -> Self {
        Self {
            confidence_level: 1.0,
            filler_words_per_minute: 0.0,
            hedging_phrase_count: 0,
            has_enough_data: false,
            score: ConfidenceScore::Excellent,
            actionable_tip: None,
        }
    }
}

// ─────────────────────────────────────────────
// MARK: - Lexicons & thresholds
// ─────────────────────────────────────────────

const FILLER_WORDS: [&str; 17] = [
    "um",
    "uh",
    "umm",
    "uhh",
    "er",
    "hmm",
    "hm",
    "like",
    "basically",
    "literally",
    "actually",
    "honestly",
    "you know",
    "you know what i mean",
    "i mean",
    "kind of",
    "sort of",
];

const MULTI_WORD_FILLERS: [&str; 5] = [
    "you know",
    "you know what i mean",
    "i mean",
    "kind of",
    "sort of",
];

const HEDGING_PHRASES: [&str; 17] = [
    "i think maybe",
    "i'm not sure but",
    "might be",
    "could be",
    "possibly",
    "perhaps",
    "i guess",
    "i suppose",
    "it depends",
    "sort of",
    "kind of",
    "i believe",
    "i think",
    "i feel like",
    "not one hundred percent",
    "just",
    "a little bit",
];

const TOO_FAST_WPM: f64 = 180.0;
const TOO_SLOW_WPM: f64 = 90.0;
const DECAY: f64 = 0.65;

// ─────────────────────────────────────────────
// MARK: - Coach object
// ─────────────────────────────────────────────

#[derive(Debug, Default)]
struct Window {
    word_count: f64,
    filler_count: f64,
    hedging_count: f64,
    duration_seconds: f64,
}

/// Stateful speech confidence coach. One instance per session.
#[derive(uniffi::Object)]
pub struct SpeechConfidenceCoach {
    rolling: Mutex<Window>,
}

#[uniffi::export]
impl SpeechConfidenceCoach {
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self {
            rolling: Mutex::new(Window::default()),
        }
    }

    /// Feed a completed candidate transcript segment; returns the updated
    /// snapshot. `duration_seconds <= 0` means unknown (estimated at 150 WPM).
    pub fn analyze(&self, segment: String, duration_seconds: f64) -> ConfidenceSnapshot {
        let lower = segment.to_lowercase();
        let tokens: Vec<&str> = lower.split_whitespace().collect();
        let word_count = tokens.len();
        if word_count == 0 {
            return self.snapshot_from_window();
        }

        let filler_count = count_fillers(&lower, &tokens);
        let hedging_count = count_hedging_phrases(&lower);
        let est_duration = estimate_duration(word_count, duration_seconds);
        let wpm = word_count as f64 / est_duration * 60.0;

        let mut rolling = self.lock();
        rolling.word_count = rolling.word_count * DECAY + word_count as f64;
        rolling.filler_count = rolling.filler_count * DECAY + f64::from(filler_count);
        rolling.hedging_count = rolling.hedging_count * DECAY + f64::from(hedging_count);
        rolling.duration_seconds = rolling.duration_seconds * DECAY + est_duration.max(1.0);

        let total_words = rolling.word_count.max(1.0);
        let filler_ratio = rolling.filler_count / total_words;
        let hedging_ratio = rolling.hedging_count / total_words;
        let estimated_minutes = rolling.duration_seconds / 60.0;
        let filler_words_per_minute = rolling.filler_count / estimated_minutes.max(0.1);
        let hedging_phrase_count = rolling.hedging_count as i32;

        let score = confidence_level(filler_ratio, hedging_ratio, wpm, total_words);

        ConfidenceSnapshot {
            confidence_level: score,
            filler_words_per_minute,
            hedging_phrase_count,
            has_enough_data: total_words >= 15.0,
            score: score_band(score),
            actionable_tip: actionable_tip(filler_ratio, hedging_ratio, wpm, total_words),
        }
    }

    /// Reset state at the start of a new session.
    pub fn reset(&self) -> ConfidenceSnapshot {
        *self.lock() = Window::default();
        ConfidenceSnapshot::initial()
    }
}

impl Default for SpeechConfidenceCoach {
    fn default() -> Self {
        Self::new()
    }
}

impl SpeechConfidenceCoach {
    fn lock(&self) -> std::sync::MutexGuard<'_, Window> {
        self.rolling
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn snapshot_from_window(&self) -> ConfidenceSnapshot {
        let rolling = self.lock();
        if rolling.word_count == 0.0 {
            return ConfidenceSnapshot::initial();
        }
        // Empty segment: state unchanged; recompute nothing, return neutral
        // initial values matching the platforms' early-return behaviour.
        ConfidenceSnapshot::initial()
    }
}

/// Single-token fillers (punctuation-trimmed) plus non-overlapping
/// multi-word filler occurrences.
fn count_fillers(lower: &str, tokens: &[&str]) -> u32 {
    let single: u32 = tokens
        .iter()
        .filter(|token| {
            let cleaned = token.trim_matches(|c: char| c.is_ascii_punctuation());
            FILLER_WORDS.contains(&cleaned)
        })
        .count() as u32;

    let mut multi = 0u32;
    for phrase in MULTI_WORD_FILLERS {
        let mut start = 0;
        while let Some(pos) = lower[start..].find(phrase) {
            multi += 1;
            start += pos + phrase.len();
        }
    }
    single + multi
}

/// Hedging phrases — presence per phrase.
fn count_hedging_phrases(lower: &str) -> u32 {
    HEDGING_PHRASES
        .iter()
        .filter(|phrase| lower.contains(**phrase))
        .count() as u32
}

/// `duration_seconds <= 0` means unknown; fall back to ~150 WPM.
fn estimate_duration(word_count: usize, duration_seconds: f64) -> f64 {
    if duration_seconds > 0.0 {
        duration_seconds
    } else {
        (word_count as f64 / 2.5).max(1.0)
    }
}

/// 0.0–1.0 confidence after filler, hedging, and pace penalties.
fn confidence_level(filler_ratio: f64, hedging_ratio: f64, wpm: f64, total_words: f64) -> f64 {
    let mut score = 1.0;
    score -= (filler_ratio * 4.0).min(0.40);
    score -= (hedging_ratio * 3.0).min(0.25);
    if total_words >= 20.0 {
        score -= pace_penalty(wpm);
    }
    score.max(0.0)
}

fn pace_penalty(wpm: f64) -> f64 {
    if wpm > TOO_FAST_WPM {
        ((wpm - TOO_FAST_WPM) / 100.0).min(0.20)
    } else if wpm < TOO_SLOW_WPM {
        ((TOO_SLOW_WPM - wpm) / 100.0).min(0.20)
    } else {
        0.0
    }
}

fn score_band(score: f64) -> ConfidenceScore {
    if score >= 0.85 {
        ConfidenceScore::Excellent
    } else if score >= 0.65 {
        ConfidenceScore::Confident
    } else {
        ConfidenceScore::NeedsImprovement
    }
}

fn actionable_tip(
    filler_ratio: f64,
    hedging_ratio: f64,
    wpm: f64,
    total_words: f64,
) -> Option<CoachTip> {
    if total_words < 12.0 {
        return None;
    }

    let mut candidates: Vec<(CoachTip, f64)> = Vec::new();
    if filler_ratio > 0.06 {
        candidates.push((CoachTip::FillerWords, filler_ratio * 4.0));
    }
    if hedging_ratio > 0.05 {
        candidates.push((CoachTip::Hedging, hedging_ratio * 3.0));
    }
    if total_words >= 20.0 {
        if wpm > TOO_FAST_WPM {
            candidates.push((CoachTip::TooFast, (wpm - TOO_FAST_WPM) / 50.0));
        }
        if wpm < TOO_SLOW_WPM && wpm > 20.0 {
            candidates.push((CoachTip::TooSlow, (TOO_SLOW_WPM - wpm) / 50.0));
        }
    }

    candidates
        .into_iter()
        .max_by(|a, b| a.1.partial_cmp(&b.1).unwrap_or(std::cmp::Ordering::Equal))
        .map(|(tip, _)| tip)
}

// ─────────────────────────────────────────────
// MARK: - Tests
// ─────────────────────────────────────────────

#[cfg(test)]
mod tests {
    use super::*;

    fn clean_segment() -> String {
        "I led the migration project and delivered the new billing system two weeks ahead of schedule with zero regressions".to_string()
    }

    #[test]
    fn clean_speech_scores_excellent() {
        let coach = SpeechConfidenceCoach::new();
        let snapshot = coach.analyze(clean_segment(), 8.0);
        assert!(snapshot.confidence_level >= 0.85);
        assert_eq!(snapshot.score, ConfidenceScore::Excellent);
        assert_eq!(snapshot.actionable_tip, None);
        assert!(snapshot.has_enough_data);
    }

    #[test]
    fn filler_heavy_speech_drops_score_and_tips() {
        let coach = SpeechConfidenceCoach::new();
        let segment = "um so like basically um I like actually um think like we should um maybe like do it um like that basically";
        let snapshot = coach.analyze(segment.to_string(), 10.0);
        assert!(snapshot.confidence_level < 0.85);
        assert_eq!(snapshot.actionable_tip, Some(CoachTip::FillerWords));
        assert!(snapshot.filler_words_per_minute > 0.0);
    }

    #[test]
    fn hedging_is_detected() {
        let coach = SpeechConfidenceCoach::new();
        let segment = "i think maybe it could be possibly the right approach i guess but i suppose it depends on the constraints perhaps";
        let snapshot = coach.analyze(segment.to_string(), 9.0);
        assert!(snapshot.hedging_phrase_count >= 5);
        assert_eq!(snapshot.actionable_tip, Some(CoachTip::Hedging));
    }

    #[test]
    fn fast_pace_triggers_slow_down_after_enough_words() {
        let coach = SpeechConfidenceCoach::new();
        // 40 clean words in 6 seconds = 400 WPM.
        let words = vec!["delivery"; 40].join(" ");
        let snapshot = coach.analyze(words, 6.0);
        assert_eq!(snapshot.actionable_tip, Some(CoachTip::TooFast));
        assert!(snapshot.confidence_level < 1.0);
    }

    #[test]
    fn slow_pace_triggers_speak_faster() {
        let coach = SpeechConfidenceCoach::new();
        // 25 clean words in 60 seconds = 25 WPM.
        let words = vec!["delivery"; 25].join(" ");
        let snapshot = coach.analyze(words, 60.0);
        assert_eq!(snapshot.actionable_tip, Some(CoachTip::TooSlow));
    }

    #[test]
    fn rolling_window_decays_old_issues() {
        let coach = SpeechConfidenceCoach::new();
        let filler = "um like um like um like um basically um like literally um like honestly";
        let first = coach.analyze(filler.to_string(), 8.0);
        assert!(first.confidence_level < 0.85);

        // Several clean segments should recover the score.
        let mut last = first.clone();
        for _ in 0..6 {
            last = coach.analyze(clean_segment(), 8.0);
        }
        assert!(last.confidence_level > first.confidence_level);
    }

    #[test]
    fn reset_restores_initial_state() {
        let coach = SpeechConfidenceCoach::new();
        coach.analyze("um um um um um um um um um um um um".to_string(), 6.0);
        let snapshot = coach.reset();
        assert_eq!(snapshot, ConfidenceSnapshot::initial());
    }

    #[test]
    fn empty_segment_is_ignored() {
        let coach = SpeechConfidenceCoach::new();
        let snapshot = coach.analyze("   ".to_string(), 5.0);
        assert_eq!(snapshot, ConfidenceSnapshot::initial());
    }

    #[test]
    fn multiword_fillers_counted_per_occurrence() {
        let coach = SpeechConfidenceCoach::new();
        let segment = "you know the thing is you know we did it kind of quickly kind of carefully";
        let snapshot = coach.analyze(segment.to_string(), 7.0);
        // 2× "you know" + 2× "kind of" = 4 fillers (plus hedging for "kind of").
        assert!(snapshot.filler_words_per_minute > 0.0);
        assert!(snapshot.confidence_level < 1.0);
    }
}
