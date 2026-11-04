//! Apply a selected list format without another model call or semantic rewrite.
use unicode_segmentation::UnicodeSegmentation;

pub(crate) fn bullet_prose(text: String, requested: bool) -> String {
    if !requested || structured(&text) {
        return text;
    }
    text.unicode_sentences()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .map(|line| format!("- {line}"))
        .collect::<Vec<_>>()
        .join("\n")
}

fn structured(text: &str) -> bool {
    // Preserve existing Markdown, code, tables and multi-block layout. The
    // transform only adds list markers to an otherwise plain single paragraph.
    text.contains(['\n', '`', '|']) || text.trim_start().starts_with(['-', '*', '•', '#', '>'])
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn existing_structure_and_unrequested_lists_are_preserved() {
        for text in ["- First point.\n- Second point.", "```sql\nSELECT 1;\n```", "# Status\nPending.", "| State |\n| Pending |"] {
            assert_eq!(bullet_prose(text.into(), true), text);
        }
        assert_eq!(bullet_prose("First point. Second point.".into(), false), "First point. Second point.");
    }
    #[test]
    fn bangla_and_decimal_values_keep_their_original_text() {
        assert_eq!(bullet_prose("খরচ $2.4 মিলিয়ন। পর্যালোচনা বাকি আছে।".into(), true), "- খরচ $2.4 মিলিয়ন।\n- পর্যালোচনা বাকি আছে।");
    }
}
