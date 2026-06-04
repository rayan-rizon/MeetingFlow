//! Template library matching — pure-logic port of
//! `Sources/MeetingFlow/Services/Response/TemplateLibrary.swift`.
//!
//! JSON loading stays native (Swift decodes `questions.json`); this module
//! accepts already-decoded template records and reproduces the keyword-index
//! build + `findBestMatch` scoring exactly.

use std::collections::HashMap;

/// A single decoded template entry (mirrors Swift `TemplateLibrary.Template`).
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct TemplateRecord {
    pub id: String,
    pub question: String,
    pub category: String,
    pub answer: String,
    pub keywords: Vec<String>,
    pub confidence: f32,
}

/// Pure keyword-indexed template matcher.
///
/// Built once from a slice of templates; `find_best_match` runs in O(k) over the
/// query's qualifying words. Exported as a UniFFI object so the native layer can
/// build it from decoded JSON and query it.
#[derive(uniffi::Object)]
pub struct TemplateMatcher {
    templates: Vec<TemplateRecord>,
    /// keyword (lowercased) → indices into `templates`.
    keyword_index: HashMap<String, Vec<usize>>,
}

#[uniffi::export]
impl TemplateMatcher {
    /// Build the matcher from decoded templates. Mirrors Swift `init`.
    #[uniffi::constructor]
    pub fn new(templates: Vec<TemplateRecord>) -> Self {
        let mut keyword_index: HashMap<String, Vec<usize>> = HashMap::new();
        for (idx, template) in templates.iter().enumerate() {
            for keyword in &template.keywords {
                keyword_index
                    .entry(keyword.to_lowercase())
                    .or_default()
                    .push(idx);
            }
        }
        Self {
            templates,
            keyword_index,
        }
    }

    /// Total number of loaded templates.
    pub fn count(&self) -> u32 {
        self.templates.len() as u32
    }

    /// Return all templates for a given category (matches `category` raw string).
    pub fn templates_for(&self, category: String) -> Vec<TemplateRecord> {
        self.templates
            .iter()
            .filter(|t| t.category == category)
            .cloned()
            .collect()
    }

    /// Find the best matching template for a given question.
    /// Returns `None` if no template has at least 2 keyword matches.
    ///
    /// Byte-exact port of Swift `findBestMatch(for:)`:
    /// - lowercase the question, split on whitespace/newlines, keep words with
    ///   length > 3 (Unicode scalar / character count, matching Swift `count`);
    /// - for each word, increment the score of every template indexed under it;
    /// - filter to score >= 2, then pick the max by score.
    pub fn find_best_match(&self, question: String) -> Option<TemplateRecord> {
        let words: Vec<String> = question
            .to_lowercase()
            .split(is_swift_whitespace_or_newline)
            .filter(|w| w.chars().count() > 3)
            .map(|w| w.to_string())
            .collect();

        // template index → accumulated score
        let mut scored: HashMap<usize, i32> = HashMap::new();
        for word in &words {
            if let Some(indices) = self.keyword_index.get(word) {
                for &idx in indices {
                    *scored.entry(idx).or_insert(0) += 1;
                }
            }
        }

        // Swift: filter score >= 2, then `.max(by: { $0.score < $1.score })`.
        // Swift `max(by:)` returns the LAST maximal element when scanning the
        // sequence; iteration order over a Dictionary's `.values` is
        // nondeterministic in Swift, so ties are inherently unspecified. We
        // reproduce a deterministic equivalent: highest score wins; on a tie we
        // keep the lowest template index (insertion order) for stability.
        let mut best: Option<(usize, i32)> = None;
        let mut candidates: Vec<(usize, i32)> = scored
            .into_iter()
            .filter(|&(_, score)| score >= 2)
            .collect();
        candidates.sort_by_key(|&(idx, _)| idx);
        for (idx, score) in candidates {
            match best {
                Some((_, best_score)) if score <= best_score => {}
                _ => best = Some((idx, score)),
            }
        }

        best.map(|(idx, _)| self.templates[idx].clone())
    }
}

/// Swift `.whitespacesAndNewlines` membership.
fn is_swift_whitespace_or_newline(c: char) -> bool {
    c.is_whitespace()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn t(id: &str, category: &str, keywords: &[&str]) -> TemplateRecord {
        TemplateRecord {
            id: id.to_string(),
            question: format!("Q for {id}"),
            category: category.to_string(),
            answer: format!("Answer for {id}"),
            keywords: keywords.iter().map(|k| k.to_string()).collect(),
            confidence: 0.9,
        }
    }

    fn sample_matcher() -> TemplateMatcher {
        TemplateMatcher::new(vec![
            t(
                "strengths",
                "competency",
                &["strengths", "strong", "skills"],
            ),
            t(
                "weakness",
                "competency",
                &["weakness", "improve", "development"],
            ),
            t(
                "teamwork",
                "behavioral",
                &["teamwork", "collaborate", "together", "skills"],
            ),
        ])
    }

    #[test]
    fn requires_two_keyword_matches() {
        let m = sample_matcher();
        // Only "strengths" matches (one keyword) → below threshold → None.
        assert!(m
            .find_best_match("what about strengths here".to_string())
            .is_none());
    }

    #[test]
    fn matches_with_two_keywords() {
        let m = sample_matcher();
        // "strengths" and "skills" both map to the strengths template (2 hits).
        let best = m
            .find_best_match("describe your strengths skills please".to_string())
            .unwrap();
        assert_eq!(best.id, "strengths");
    }

    #[test]
    fn short_words_filtered_out() {
        let m = TemplateMatcher::new(vec![t("x", "c", &["the", "and"])]);
        // "the" and "and" are length 3 → filtered (count > 3 required) → no match.
        assert!(m.find_best_match("the and the and".to_string()).is_none());
    }

    #[test]
    fn picks_highest_score() {
        let m = sample_matcher();
        // teamwork matches "teamwork","collaborate","together" (3); strengths-ish
        // "skills" also bumps both. teamwork should win with the higher score.
        let best = m
            .find_best_match("teamwork collaborate together skills".to_string())
            .unwrap();
        assert_eq!(best.id, "teamwork");
    }

    #[test]
    fn keyword_match_is_case_insensitive_on_index() {
        let m = TemplateMatcher::new(vec![t("up", "c", &["LEADERSHIP", "Strategy"])]);
        let best = m
            .find_best_match("leadership strategy questions".to_string())
            .unwrap();
        assert_eq!(best.id, "up");
    }

    #[test]
    fn no_keywords_matched_returns_none() {
        let m = sample_matcher();
        assert!(m
            .find_best_match("completely unrelated random tokens".to_string())
            .is_none());
    }

    #[test]
    fn templates_for_category_filters() {
        let m = sample_matcher();
        let comp = m.templates_for("competency".to_string());
        assert_eq!(comp.len(), 2);
        let beh = m.templates_for("behavioral".to_string());
        assert_eq!(beh.len(), 1);
        assert_eq!(beh[0].id, "teamwork");
    }

    #[test]
    fn count_reports_total() {
        assert_eq!(sample_matcher().count(), 3);
    }

    #[test]
    fn duplicate_word_counts_once_per_occurrence() {
        // Swift iterates words (not a set), so a repeated qualifying word that
        // maps to a template increments the score each time.
        let m = TemplateMatcher::new(vec![t("rep", "c", &["focus"])]);
        // "focus" appears twice → score 2 → meets threshold.
        let best = m.find_best_match("focus focus areas".to_string()).unwrap();
        assert_eq!(best.id, "rep");
    }

    #[test]
    fn empty_question_returns_none() {
        assert!(sample_matcher().find_best_match("".to_string()).is_none());
    }
}
