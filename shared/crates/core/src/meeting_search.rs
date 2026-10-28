//! Search across every past meeting — titles, notes and what was said.
//!
//! Each meeting is split into passages (its title, each recap line, each
//! transcript turn). Passages are ranked with BM25 and a meeting scores as its
//! best passage plus a small share of the rest, so one exact hit in a long
//! transcript is not drowned out by a meeting that mentions the word in passing
//! many times. The query's last word also matches as a prefix, so results keep
//! up while the user is still typing.
//!
//! Everything stays on the device: the platforms decrypt their stored meetings
//! and hand the text in; nothing is persisted here.

use std::collections::{HashMap, HashSet};
use std::sync::RwLock;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum MeetingSearchField {
    Title,
    Notes,
    Transcript,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MeetingSearchPassage {
    pub field: MeetingSearchField,
    pub text: String,
    /// Who said it, for transcript turns.
    pub speaker: Option<String>,
    /// Seconds from the start of the meeting, for transcript turns.
    pub offset_seconds: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MeetingSearchDocument {
    pub meeting_id: String,
    pub passages: Vec<MeetingSearchPassage>,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MeetingSearchHit {
    pub meeting_id: String,
    pub score: f64,
    pub field: MeetingSearchField,
    /// The best passage, cut around the first match, with "…" where cut.
    pub snippet: String,
    pub speaker: Option<String>,
    pub offset_seconds: Option<f64>,
    /// How many passages in this meeting matched.
    pub match_count: u32,
}

const K1: f64 = 1.2;
const B: f64 = 0.75;
const SNIPPET_CHARS: usize = 140;

fn field_weight(field: MeetingSearchField) -> f64 {
    match field {
        MeetingSearchField::Title => 3.0,
        MeetingSearchField::Notes => 1.6,
        MeetingSearchField::Transcript => 1.0,
    }
}

/// Lowercased words, accents folded for the common Latin cases so "resume"
/// finds "résumé". Scripts without case (Bengali, CJK) pass through as runs.
fn tokenize(text: &str) -> Vec<String> {
    text.split(|c: char| !(c.is_alphanumeric() || c == '\''))
        .map(|w| fold(w.trim_matches('\'')))
        .filter(|w| !w.is_empty())
        .collect()
}

fn fold(word: &str) -> String {
    word.to_lowercase()
        .chars()
        .map(|c| match c {
            'á' | 'à' | 'â' | 'ä' | 'ã' | 'å' => 'a',
            'é' | 'è' | 'ê' | 'ë' => 'e',
            'í' | 'ì' | 'î' | 'ï' => 'i',
            'ó' | 'ò' | 'ô' | 'ö' | 'õ' => 'o',
            'ú' | 'ù' | 'û' | 'ü' => 'u',
            'ç' => 'c',
            'ñ' => 'n',
            other => other,
        })
        .collect()
}

struct Passage {
    meeting: usize,
    field: MeetingSearchField,
    text: String,
    speaker: Option<String>,
    offset_seconds: Option<f64>,
    terms: HashMap<String, u32>,
    len: u32,
}

#[derive(Default)]
struct Index {
    meetings: Vec<Option<String>>,
    by_id: HashMap<String, usize>,
    passages: Vec<Option<Passage>>,
    /// term → passage indices containing it.
    postings: HashMap<String, Vec<usize>>,
    live_passages: usize,
    total_len: u64,
}

impl Index {
    fn remove(&mut self, meeting_id: &str) {
        let Some(slot) = self.by_id.remove(meeting_id) else { return };
        self.meetings[slot] = None;
        for p in self.passages.iter_mut() {
            if p.as_ref().is_some_and(|p| p.meeting == slot) {
                let old = p.take().expect("checked");
                self.live_passages -= 1;
                self.total_len -= u64::from(old.len);
            }
        }
        // Postings keep dead indices; search skips them. Rebuild once they pile up.
        if self.passages.len() > 64 && self.live_passages * 2 < self.passages.len() {
            self.compact();
        }
    }

    fn compact(&mut self) {
        let old = std::mem::take(&mut self.passages);
        self.postings.clear();
        for p in old.into_iter().flatten() {
            let idx = self.passages.len();
            for term in p.terms.keys() {
                self.postings.entry(term.clone()).or_default().push(idx);
            }
            self.passages.push(Some(p));
        }
    }

    fn insert(&mut self, doc: MeetingSearchDocument) {
        self.remove(&doc.meeting_id);
        let slot = self.meetings.len();
        self.meetings.push(Some(doc.meeting_id.clone()));
        self.by_id.insert(doc.meeting_id, slot);
        for passage in doc.passages {
            let tokens = tokenize(&passage.text);
            if tokens.is_empty() {
                continue;
            }
            let mut terms: HashMap<String, u32> = HashMap::new();
            for t in &tokens {
                *terms.entry(t.clone()).or_default() += 1;
            }
            let idx = self.passages.len();
            for term in terms.keys() {
                self.postings.entry(term.clone()).or_default().push(idx);
            }
            self.live_passages += 1;
            self.total_len += tokens.len() as u64;
            self.passages.push(Some(Passage {
                meeting: slot,
                field: passage.field,
                text: passage.text,
                speaker: passage.speaker,
                offset_seconds: passage.offset_seconds,
                len: tokens.len() as u32,
                terms,
            }));
        }
    }

    /// Index terms a query word stands for: itself, or every indexed word it
    /// begins when it is the word still being typed.
    fn expand(&self, word: &str, prefix: bool) -> Vec<String> {
        if !prefix || word.chars().count() < 2 {
            return vec![word.to_string()];
        }
        self.postings.keys().filter(|k| k.starts_with(word)).cloned().collect()
    }

    fn search(&self, query: &str, limit: usize) -> Vec<MeetingSearchHit> {
        let words = tokenize(query);
        if words.is_empty() || self.live_passages == 0 {
            return Vec::new();
        }
        let typing = !query.ends_with(char::is_whitespace);
        let avg_len = self.total_len as f64 / self.live_passages as f64;
        let n = self.live_passages as f64;

        // passage → (score, words matched)
        let mut scored: HashMap<usize, (f64, HashSet<usize>)> = HashMap::new();
        for (wi, word) in words.iter().enumerate() {
            let last = wi == words.len() - 1;
            for term in self.expand(word, typing && last) {
                let Some(list) = self.postings.get(&term) else { continue };
                let live: Vec<&Passage> = list.iter().filter_map(|i| self.passages[*i].as_ref()).collect();
                if live.is_empty() {
                    continue;
                }
                let df = live.len() as f64;
                let idf = ((n - df + 0.5) / (df + 0.5) + 1.0).ln();
                // A prefix completion counts a little less than the exact word.
                let exactness = if term == *word { 1.0 } else { 0.8 };
                for i in list {
                    let Some(p) = self.passages[*i].as_ref() else { continue };
                    let tf = f64::from(*p.terms.get(&term).unwrap_or(&0));
                    let norm = K1 * (1.0 - B + B * f64::from(p.len) / avg_len);
                    let s = idf * tf * (K1 + 1.0) / (tf + norm) * field_weight(p.field) * exactness;
                    let entry = scored.entry(*i).or_insert((0.0, HashSet::new()));
                    entry.0 += s;
                    entry.1.insert(wi);
                }
            }
        }

        // Every query word must appear somewhere in the meeting.
        let mut per_meeting: HashMap<usize, Vec<(usize, f64, usize)>> = HashMap::new();
        for (i, (score, matched)) in &scored {
            let p = self.passages[*i].as_ref().expect("scored passages are live");
            per_meeting.entry(p.meeting).or_default().push((*i, *score, matched.len()));
        }
        let mut hits: Vec<MeetingSearchHit> = Vec::new();
        for (meeting, mut list) in per_meeting {
            let covered: HashSet<usize> = list
                .iter()
                .flat_map(|(i, _, _)| scored[i].1.iter().copied())
                .collect();
            if covered.len() < words.len() {
                continue;
            }
            // Passages that hold more of the query rank first, then by score.
            list.sort_by(|a, b| b.2.cmp(&a.2).then(b.1.total_cmp(&a.1)));
            let (best_idx, best_score, _) = list[0];
            let rest: f64 = list.iter().skip(1).map(|(_, s, _)| s).sum();
            let coverage_bonus = 1.0 + 0.25 * (list[0].2 as f64 - 1.0);
            let score = best_score * coverage_bonus + 0.15 * rest;
            let best = self.passages[best_idx].as_ref().expect("live");
            let Some(id) = self.meetings[meeting].clone() else { continue };
            hits.push(MeetingSearchHit {
                meeting_id: id,
                score,
                field: best.field,
                snippet: snippet(&best.text, &words),
                speaker: best.speaker.clone(),
                offset_seconds: best.offset_seconds,
                match_count: list.len() as u32,
            });
        }
        hits.sort_by(|a, b| b.score.total_cmp(&a.score).then(a.meeting_id.cmp(&b.meeting_id)));
        hits.truncate(limit);
        hits
    }
}

/// The passage cut to a window around the first query word.
fn snippet(text: &str, words: &[String]) -> String {
    let chars: Vec<char> = text.chars().collect();
    if chars.len() <= SNIPPET_CHARS {
        return text.trim().to_string();
    }
    let folded: Vec<char> = chars.iter().map(|c| fold(&c.to_string()).chars().next().unwrap_or(*c)).collect();
    let haystack: String = folded.iter().collect();
    let first = words
        .iter()
        .filter_map(|w| haystack.find(w.as_str()).map(|byte| haystack[..byte].chars().count()))
        .min()
        .unwrap_or(0);
    let start = first.saturating_sub(SNIPPET_CHARS / 3);
    let start = (0..=start).rev().find(|&i| i == 0 || chars[i - 1].is_whitespace()).unwrap_or(start);
    let end = (start + SNIPPET_CHARS).min(chars.len());
    let end = (end..chars.len()).find(|&i| chars[i].is_whitespace()).unwrap_or(chars.len()).min(end + 20);
    let mut out: String = chars[start..end].iter().collect::<String>().trim().to_string();
    if start > 0 {
        out = format!("…{out}");
    }
    if end < chars.len() {
        out.push('…');
    }
    out
}

/// An in-memory index over the user's meetings.
#[derive(uniffi::Object, Default)]
pub struct MeetingSearchIndex {
    inner: RwLock<Index>,
}

#[uniffi::export]
impl MeetingSearchIndex {
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self::default()
    }

    /// Add a meeting, replacing any earlier copy with the same id.
    pub fn upsert(&self, document: MeetingSearchDocument) {
        self.inner.write().expect("search lock").insert(document);
    }

    pub fn remove(&self, meeting_id: String) {
        self.inner.write().expect("search lock").remove(&meeting_id);
    }

    pub fn contains(&self, meeting_id: String) -> bool {
        self.inner.read().expect("search lock").by_id.contains_key(&meeting_id)
    }

    pub fn meeting_count(&self) -> u32 {
        self.inner.read().expect("search lock").by_id.len() as u32
    }

    pub fn clear(&self) {
        *self.inner.write().expect("search lock") = Index::default();
    }

    /// Meetings that contain every word of `query`, best first.
    pub fn search(&self, query: String, limit: u32) -> Vec<MeetingSearchHit> {
        self.inner.read().expect("search lock").search(&query, limit as usize)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn turn(text: &str, speaker: &str, at: f64) -> MeetingSearchPassage {
        MeetingSearchPassage {
            field: MeetingSearchField::Transcript,
            text: text.into(),
            speaker: Some(speaker.into()),
            offset_seconds: Some(at),
        }
    }

    fn title(text: &str) -> MeetingSearchPassage {
        MeetingSearchPassage { field: MeetingSearchField::Title, text: text.into(), speaker: None, offset_seconds: None }
    }

    fn sample() -> MeetingSearchIndex {
        let idx = MeetingSearchIndex::new();
        idx.upsert(MeetingSearchDocument {
            meeting_id: "a".into(),
            passages: vec![
                title("Pricing review with Acme"),
                turn("We agreed the enterprise tier stays at forty dollars per seat.", "Speaker", 30.0),
                turn("Let's talk about the onboarding flow next week.", "You", 90.0),
            ],
        });
        idx.upsert(MeetingSearchDocument {
            meeting_id: "b".into(),
            passages: vec![
                title("System design interview"),
                turn("How would you shard the database for a résumé search service?", "Speaker", 12.0),
            ],
        });
        idx.upsert(MeetingSearchDocument {
            meeting_id: "c".into(),
            passages: vec![
                title("Weekly sync"),
                turn("Pricing came up briefly.", "Speaker", 5.0),
                MeetingSearchPassage {
                    field: MeetingSearchField::Notes,
                    text: "Decision: keep the onboarding checklist".into(),
                    speaker: None,
                    offset_seconds: None,
                },
            ],
        });
        idx
    }

    #[test]
    fn finds_spoken_words_with_speaker_and_time() {
        let hits = sample().search("shard database ".into(), 10);
        assert_eq!(hits.len(), 1);
        assert_eq!(hits[0].meeting_id, "b");
        assert_eq!(hits[0].field, MeetingSearchField::Transcript);
        assert_eq!(hits[0].speaker.as_deref(), Some("Speaker"));
        assert_eq!(hits[0].offset_seconds, Some(12.0));
    }

    #[test]
    fn title_match_outranks_passing_mention() {
        let hits = sample().search("pricing ".into(), 10);
        assert_eq!(hits.iter().map(|h| h.meeting_id.as_str()).collect::<Vec<_>>(), vec!["a", "c"]);
    }

    #[test]
    fn every_word_must_match_somewhere_in_the_meeting() {
        let hits = sample().search("pricing onboarding ".into(), 10);
        let ids: Vec<_> = hits.iter().map(|h| h.meeting_id.as_str()).collect();
        assert!(ids.contains(&"a") && ids.contains(&"c"));
        assert!(sample().search("pricing shard ".into(), 10).is_empty());
    }

    #[test]
    fn last_word_matches_as_prefix_while_typing() {
        let hits = sample().search("enterp".into(), 10);
        assert_eq!(hits[0].meeting_id, "a");
        assert!(sample().search("enterp ".into(), 10).is_empty());
    }

    #[test]
    fn accents_fold() {
        assert_eq!(sample().search("resume ".into(), 10)[0].meeting_id, "b");
    }

    #[test]
    fn upsert_replaces_and_remove_forgets() {
        let idx = sample();
        idx.upsert(MeetingSearchDocument { meeting_id: "b".into(), passages: vec![title("Renamed")] });
        assert!(idx.search("shard ".into(), 10).is_empty());
        assert_eq!(idx.search("renamed ".into(), 10)[0].meeting_id, "b");
        idx.remove("b".into());
        assert!(idx.search("renamed ".into(), 10).is_empty());
        assert_eq!(idx.meeting_count(), 2);
        assert!(!idx.contains("b".into()));
    }

    #[test]
    fn many_removals_compact_without_losing_live_meetings() {
        let idx = MeetingSearchIndex::new();
        for i in 0..100 {
            idx.upsert(MeetingSearchDocument { meeting_id: format!("m{i}"), passages: vec![title(&format!("topic{i} common"))] });
        }
        for i in 0..90 {
            idx.remove(format!("m{i}"));
        }
        assert_eq!(idx.search("common ".into(), 100).len(), 10);
        assert_eq!(idx.search("topic95 ".into(), 10)[0].meeting_id, "m95");
    }

    #[test]
    fn snippet_cuts_around_the_match() {
        let long = format!("{} the budget was approved {}", "filler ".repeat(40), "more ".repeat(40));
        let s = snippet(&long, &["budget".into()]);
        assert!(s.starts_with('…') && s.ends_with('…'));
        assert!(s.contains("budget was approved"));
        assert!(s.chars().count() <= SNIPPET_CHARS + 25);
    }

    #[test]
    fn empty_query_or_index_returns_nothing() {
        assert!(sample().search("   ".into(), 10).is_empty());
        assert!(MeetingSearchIndex::new().search("x".into(), 10).is_empty());
    }

    #[test]
    fn non_latin_text_is_searchable() {
        let idx = MeetingSearchIndex::new();
        idx.upsert(MeetingSearchDocument { meeting_id: "bn".into(), passages: vec![turn("আমাদের বাজেট অনুমোদিত হয়েছে", "Speaker", 1.0)] });
        assert_eq!(idx.search("বাজেট ".into(), 5)[0].meeting_id, "bn");
    }
}
