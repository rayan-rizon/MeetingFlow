//! Meeting notes out to Slack and Notion.
//!
//! The user connects each destination themselves: a Slack incoming-webhook URL
//! for the channel they pick, and a Notion internal-integration secret plus the
//! page the notes go under. The platforms keep those secrets in the Keychain /
//! DPAPI and make the HTTPS call; this module validates the destinations and
//! builds the request bodies so both apps send byte-identical notes.
//!
//! Only the recap is sent — the reviewed notes, never the transcript — and the
//! export is always an explicit user action.

use serde_json::{json, Value};

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct ExportActionItem {
    pub text: String,
    pub owner: String,
    pub due: String,
    pub completed: bool,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct MeetingNotesExport {
    pub title: String,
    /// Human-readable date, already localised by the platform.
    pub date_label: String,
    pub duration_minutes: u32,
    pub summary: Vec<String>,
    pub decisions: Vec<String>,
    pub actions: Vec<ExportActionItem>,
    pub open_questions: Vec<String>,
    /// The approved follow-up email, if the user wrote one.
    pub follow_up: Option<String>,
}

const SLACK_MAX_BLOCKS: usize = 50;
const SLACK_SECTION_CHARS: usize = 2_900;
const SLACK_HEADER_CHARS: usize = 150;
const NOTION_MAX_CHILDREN: usize = 100;
const NOTION_TEXT_CHARS: usize = 2_000;

fn truncate(s: &str, max: usize) -> String {
    if s.chars().count() <= max {
        s.to_string()
    } else {
        format!("{}…", s.chars().take(max - 1).collect::<String>())
    }
}

fn title_or_default(e: &MeetingNotesExport) -> String {
    let t = e.title.trim();
    if t.is_empty() { "Meeting notes".to_string() } else { t.to_string() }
}

fn meta_line(e: &MeetingNotesExport) -> String {
    let mut parts = Vec::new();
    if !e.date_label.trim().is_empty() {
        parts.push(e.date_label.trim().to_string());
    }
    if e.duration_minutes > 0 {
        parts.push(format!("{} min", e.duration_minutes));
    }
    parts.join(" · ")
}

fn action_line(a: &ExportActionItem) -> String {
    let mut s = a.text.trim().to_string();
    let mut extra = Vec::new();
    if !a.owner.trim().is_empty() {
        extra.push(format!("owner: {}", a.owner.trim()));
    }
    if !a.due.trim().is_empty() {
        extra.push(format!("due: {}", a.due.trim()));
    }
    if !extra.is_empty() {
        s.push_str(&format!(" ({})", extra.join(", ")));
    }
    s
}

/// Plain Markdown, for the clipboard and as the canonical text form.
#[uniffi::export]
pub fn meeting_notes_markdown(export: MeetingNotesExport) -> String {
    let mut out = vec![format!("# {}", title_or_default(&export))];
    let meta = meta_line(&export);
    if !meta.is_empty() {
        out.push(format!("_{meta}_"));
    }
    let mut list = |name: &str, items: Vec<String>| {
        if items.is_empty() {
            return;
        }
        out.push(String::new());
        out.push(format!("## {name}"));
        out.extend(items.into_iter().map(|i| format!("- {}", i.trim())));
    };
    list("Summary", export.summary.clone());
    list("Decisions", export.decisions.clone());
    list(
        "Action items",
        export
            .actions
            .iter()
            .map(|a| format!("[{}] {}", if a.completed { "x" } else { " " }, action_line(a)))
            .collect(),
    );
    list("Open questions", export.open_questions.clone());
    if let Some(f) = export.follow_up.as_ref().filter(|f| !f.trim().is_empty()) {
        out.push(String::new());
        out.push("## Follow-up email".into());
        out.push(f.trim().to_string());
    }
    out.join("\n")
}

/// Slack mrkdwn treats &, < and > as control characters.
fn slack_escape(s: &str) -> String {
    s.replace('&', "&amp;").replace('<', "&lt;").replace('>', "&gt;")
}

/// Accept only Slack's own incoming-webhook endpoints over HTTPS, so a pasted
/// URL can never send meeting notes anywhere else.
#[uniffi::export]
pub fn is_valid_slack_webhook_url(url: String) -> bool {
    let u = url.trim();
    let Some(rest) = u.strip_prefix("https://hooks.slack.com/") else { return false };
    let path_ok = rest.starts_with("services/") || rest.starts_with("workflows/") || rest.starts_with("triggers/");
    path_ok
        && rest.len() > 20
        && rest.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '/' | '-' | '_'))
}

/// JSON body for a Slack incoming webhook.
#[uniffi::export]
pub fn build_slack_notes_payload(export: MeetingNotesExport) -> String {
    let title = title_or_default(&export);
    let mut blocks: Vec<Value> = vec![json!({
        "type": "header",
        "text": { "type": "plain_text", "text": truncate(&title, SLACK_HEADER_CHARS), "emoji": false }
    })];
    let meta = meta_line(&export);
    if !meta.is_empty() {
        blocks.push(json!({ "type": "context", "elements": [{ "type": "mrkdwn", "text": slack_escape(&meta) }] }));
    }
    let mut section = |name: &str, items: Vec<String>| {
        if items.is_empty() {
            return;
        }
        let body = items.iter().map(|i| format!("• {}", slack_escape(i.trim()))).collect::<Vec<_>>().join("\n");
        let text = truncate(&format!("*{name}*\n{body}"), SLACK_SECTION_CHARS);
        blocks.push(json!({ "type": "section", "text": { "type": "mrkdwn", "text": text } }));
    };
    section("Summary", export.summary.clone());
    section("Decisions", export.decisions.clone());
    section(
        "Action items",
        export
            .actions
            .iter()
            .map(|a| format!("{}{}", if a.completed { "✓ " } else { "" }, action_line(a)))
            .collect(),
    );
    section("Open questions", export.open_questions.clone());
    blocks.truncate(SLACK_MAX_BLOCKS);
    // `text` is what notifications and screen readers show.
    json!({ "text": truncate(&format!("Meeting notes: {title}"), SLACK_HEADER_CHARS), "blocks": blocks }).to_string()
}

/// Accept a Notion page URL, a dashed UUID or 32 hex characters, and return the
/// dashed id Notion's API expects.
#[uniffi::export]
pub fn normalize_notion_page_id(input: String) -> Option<String> {
    let s = input.trim();
    let s = s.split(['?', '#']).next().unwrap_or(s);
    let tail = s.rsplit('/').next().unwrap_or(s);
    let hex: String = tail.chars().filter(|c| *c != '-').collect();
    // A page URL is "Title-Words-<32 hex>": take the trailing 32 characters.
    // Count characters, not bytes: a page title can hold multi-byte letters and a
    // byte offset would land inside one and panic across the FFI boundary.
    let chars: Vec<char> = hex.chars().collect();
    let candidate: String = if chars.len() >= 32 { chars[chars.len() - 32..].iter().collect() } else { return None };
    if !candidate.chars().all(|c| c.is_ascii_hexdigit()) {
        return None;
    }
    let c = candidate.to_lowercase();
    Some(format!("{}-{}-{}-{}-{}", &c[0..8], &c[8..12], &c[12..16], &c[16..20], &c[20..32]))
}

fn rich_text(s: &str) -> Value {
    // Notion caps each text object at 2,000 characters; split rather than cut.
    let chars: Vec<char> = s.chars().collect();
    let parts: Vec<Value> = chars
        .chunks(NOTION_TEXT_CHARS)
        .take(50)
        .map(|c| json!({ "type": "text", "text": { "content": c.iter().collect::<String>() } }))
        .collect();
    Value::Array(parts)
}

/// JSON body for `POST https://api.notion.com/v1/pages`: a child page under
/// `parent_page_id` (already normalised).
#[uniffi::export]
pub fn build_notion_page_payload(export: MeetingNotesExport, parent_page_id: String) -> String {
    let mut children: Vec<Value> = Vec::new();
    let meta = meta_line(&export);
    if !meta.is_empty() {
        children.push(json!({ "object": "block", "type": "paragraph", "paragraph": { "rich_text": rich_text(&meta) } }));
    }
    let heading = |children: &mut Vec<Value>, name: &str| {
        children.push(json!({ "object": "block", "type": "heading_2", "heading_2": { "rich_text": rich_text(name) } }));
    };
    let bullets = |children: &mut Vec<Value>, items: &[String]| {
        for i in items {
            children.push(json!({ "object": "block", "type": "bulleted_list_item", "bulleted_list_item": { "rich_text": rich_text(i.trim()) } }));
        }
    };
    for (name, items) in [("Summary", &export.summary), ("Decisions", &export.decisions)] {
        if !items.is_empty() {
            heading(&mut children, name);
            bullets(&mut children, items);
        }
    }
    if !export.actions.is_empty() {
        heading(&mut children, "Action items");
        for a in &export.actions {
            children.push(json!({ "object": "block", "type": "to_do", "to_do": { "rich_text": rich_text(&action_line(a)), "checked": a.completed } }));
        }
    }
    if !export.open_questions.is_empty() {
        heading(&mut children, "Open questions");
        bullets(&mut children, &export.open_questions);
    }
    if let Some(f) = export.follow_up.as_ref().filter(|f| !f.trim().is_empty()) {
        heading(&mut children, "Follow-up email");
        children.push(json!({ "object": "block", "type": "paragraph", "paragraph": { "rich_text": rich_text(f.trim()) } }));
    }
    children.truncate(NOTION_MAX_CHILDREN);
    json!({
        "parent": { "page_id": parent_page_id },
        "properties": { "title": { "title": rich_text(&truncate(&title_or_default(&export), 200)) } },
        "children": children
    })
    .to_string()
}

/// The Notion API version both platforms send in `Notion-Version`.
#[uniffi::export]
pub fn notion_api_version() -> String {
    "2022-06-28".to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> MeetingNotesExport {
        MeetingNotesExport {
            title: "Pricing review".into(),
            date_label: "28 Oct 2026".into(),
            duration_minutes: 34,
            summary: vec!["Reviewed <enterprise> pricing & seats".into()],
            decisions: vec!["Keep $40/seat".into()],
            actions: vec![ExportActionItem { text: "Send deck".into(), owner: "Sam".into(), due: "Fri".into(), completed: false }],
            open_questions: vec![],
            follow_up: Some("Hi team, thanks!".into()),
        }
    }

    #[test]
    fn markdown_has_sections_and_checkboxes() {
        let md = meeting_notes_markdown(sample());
        assert!(md.starts_with("# Pricing review\n_28 Oct 2026 · 34 min_"));
        assert!(md.contains("## Action items\n- [ ] Send deck (owner: Sam, due: Fri)"));
        assert!(!md.contains("Open questions"));
        assert!(md.contains("## Follow-up email\nHi team, thanks!"));
    }

    #[test]
    fn slack_payload_escapes_and_is_valid_json() {
        let v: Value = serde_json::from_str(&build_slack_notes_payload(sample())).unwrap();
        assert_eq!(v["text"], "Meeting notes: Pricing review");
        let blocks = v["blocks"].as_array().unwrap();
        assert_eq!(blocks[0]["type"], "header");
        let summary = blocks[2]["text"]["text"].as_str().unwrap();
        assert!(summary.contains("&lt;enterprise&gt; pricing &amp; seats"));
        // The follow-up email is a draft for the user's inbox, not the channel.
        assert!(!v.to_string().contains("Hi team, thanks"));
    }

    #[test]
    fn slack_sections_are_capped() {
        let mut e = sample();
        e.summary = vec!["word ".repeat(200); 10];
        let v: Value = serde_json::from_str(&build_slack_notes_payload(e)).unwrap();
        for b in v["blocks"].as_array().unwrap() {
            if let Some(t) = b["text"]["text"].as_str() {
                assert!(t.chars().count() <= SLACK_SECTION_CHARS);
            }
        }
    }

    #[test]
    fn slack_webhook_validation() {
        assert!(is_valid_slack_webhook_url("https://hooks.slack.com/services/T000/B000/XXXXXXXXXXXXXXXX".into()));
        assert!(is_valid_slack_webhook_url(" https://hooks.slack.com/triggers/T0/123/abc_def ".into()));
        assert!(!is_valid_slack_webhook_url("http://hooks.slack.com/services/T000/B000/XXXXXXXX".into()));
        assert!(!is_valid_slack_webhook_url("https://hooks.slack.com.evil.com/services/T000/B000/XXXX".into()));
        assert!(!is_valid_slack_webhook_url("https://example.com/services/T000/B000/XXXXXXXXXXXX".into()));
        assert!(!is_valid_slack_webhook_url("https://hooks.slack.com/services/T0?x=https://evil".into()));
    }

    #[test]
    fn notion_id_normalisation() {
        let dashed = "1f2e3d4c-5b6a-7980-a1b2-c3d4e5f60718";
        assert_eq!(normalize_notion_page_id("1f2e3d4c5b6a7980a1b2c3d4e5f60718".into()).as_deref(), Some(dashed));
        assert_eq!(normalize_notion_page_id(dashed.into()).as_deref(), Some(dashed));
        assert_eq!(
            normalize_notion_page_id("https://www.notion.so/acme/Meeting-Notes-1f2e3d4c5b6a7980a1b2c3d4e5f60718?pvs=4".into()).as_deref(),
            Some(dashed)
        );
        // Multi-byte letters in a page title must not panic (a byte offset inside one did).
        assert_eq!(
            normalize_notion_page_id("https://www.notion.so/acme/Réunion-équipe-numéro-1f2e3d4c5b6a7980a1b2c3d4e5f60718".into()).as_deref(),
            Some(dashed)
        );
        assert_eq!(normalize_notion_page_id(format!("a{}b", "é".repeat(20))), None);
        assert_eq!(normalize_notion_page_id("not a page".into()), None);
        assert_eq!(normalize_notion_page_id("https://notion.so/zzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzz".into()), None);
    }

    #[test]
    fn notion_payload_shape() {
        let v: Value = serde_json::from_str(&build_notion_page_payload(sample(), "abc".into())).unwrap();
        assert_eq!(v["parent"]["page_id"], "abc");
        assert_eq!(v["properties"]["title"]["title"][0]["text"]["content"], "Pricing review");
        let children = v["children"].as_array().unwrap();
        assert!(children.iter().any(|c| c["type"] == "to_do" && c["to_do"]["checked"] == false));
        assert!(children.iter().any(|c| c["type"] == "heading_2" && c["heading_2"]["rich_text"][0]["text"]["content"] == "Follow-up email"));
    }

    #[test]
    fn notion_long_text_is_split_and_children_capped() {
        let mut e = sample();
        e.summary = vec!["a".repeat(4_500)];
        let v: Value = serde_json::from_str(&build_notion_page_payload(e.clone(), "p".into())).unwrap();
        let summary = v["children"].as_array().unwrap().iter().find(|c| c["type"] == "bulleted_list_item").unwrap();
        assert_eq!(summary["bulleted_list_item"]["rich_text"].as_array().unwrap().len(), 3);
        e.summary = vec!["x".into(); 300];
        let v: Value = serde_json::from_str(&build_notion_page_payload(e, "p".into())).unwrap();
        assert_eq!(v["children"].as_array().unwrap().len(), NOTION_MAX_CHILDREN);
    }
}
