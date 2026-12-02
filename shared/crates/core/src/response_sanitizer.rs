//! Response output sanitizer — byte-exact port of
//! `Sources/MeetingFlow/Services/Response/ResponseOutputSanitizer.swift`.
//!
//! Strips internal model reasoning, CoT/self-correction blocks, XML reasoning
//! tags, HTML comments, meta-commentary lines, and unresolved template
//! placeholder tokens from response text before it reaches the UI layer. Also
//! repairs recurring spacing artifacts seen in streamed Flash-model output.
//!
//! ## Regex engine notes
//! The Swift implementation uses `NSRegularExpression` (ICU). Most patterns
//! port cleanly to the `regex` crate, but the bullet-repair pattern uses a
//! lookahead `(?=[A-Za-z])` which the `regex` crate does not support, so that
//! one pattern uses the `fancy-regex` crate.
//!
//! ## Known Swift quirk preserved
//! The Swift "start-of-word capital merger" repair (step 1b,
//! `ResponseOutputSanitizer.swift:173-194`) is **dead code**: it captures a
//! single uppercase letter in group 1 (`([A-Z])`) and then only acts when that
//! single-character string is contained in the two-character allowlist
//! `["To","My","We","On","In","At","Of","For"]`, which can never be true. The
//! block therefore never mutates the text. We intentionally do not implement it
//! to preserve byte-exact output. See report for details.

use fancy_regex::Regex as FancyRegex;
use once_cell::sync::Lazy;
use regex::Regex;

// ─────────────────────────────────────────────
// Precompiled patterns
// ─────────────────────────────────────────────

// Step 0: error text patterns (anchorsMatchLines + caseInsensitive => (?mi))
static ERROR_LINE_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    [
        r"(?mi)^ERROR:.*$",
        r"(?mi)^Error:.*$",
        r"(?mi)^API Error:.*$",
        r"(?mi)^Gemini API Error:.*$",
        r"(?mi)^\[[A-Z0-9_ -]*(ERROR|FAILED|FAILURE|TIMEOUT|RATE_LIMIT)[A-Z0-9_ -]*\]\s*:.*$",
        r"(?mi)^No response from.*API.*$",
        r"(?mi)^Request failed:.*$",
        r"(?mi)^HTTP \d+ error:.*$",
    ]
    .iter()
    .map(|p| Regex::new(p).unwrap())
    .collect()
});

// Inline error pattern (no options => default). Note Swift default `.` does NOT
// match newline; the regex crate default also does not.
//
// It is anchored to the start of a line: a leaked provider error is a line of its
// own ("error calling the Gemini API: quota exceeded"). Matching anywhere cut a
// spoken sentence at "failed" whenever "API" followed it on the same line
// ("When a request failed on the payment API, I added retries" became
// "When a request").
static INLINE_ERROR_PATTERN: Lazy<Regex> = Lazy::new(|| {
    Regex::new(r"(?m)^[^\w\n]*(ERROR|error|failed|timeout|exception|crash|fatal)\b.*\bAPI\b.*").unwrap()
});

// Step 1: delimiter blocks. `[\s\S]` matches everything incl. newlines.
static DELIMITER_BLOCK_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    [r"---\n[\s\S]*?---", r"\*\*\*\n[\s\S]*?\*\*\*"]
        .iter()
        .map(|p| Regex::new(p).unwrap())
        .collect()
});

// Step 2: XML reasoning tags (caseInsensitive => (?i))
static XML_REASONING_TAGS: &[&str] = &[
    "thinking",
    "reasoning",
    "reflection",
    "analysis",
    "scratchpad",
    "internal",
    "meta",
];

static XML_REASONING_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    XML_REASONING_TAGS
        .iter()
        .map(|tag| Regex::new(&format!(r"(?i)<{tag}>[\s\S]*?</{tag}>")).unwrap())
        .collect()
});

// Step 3: HTML comments
static HTML_COMMENT_PATTERN: Lazy<Regex> = Lazy::new(|| Regex::new(r"<!--[\s\S]*?-->").unwrap());

// Step 4: meta-commentary line patterns (anchorsMatchLines + caseInsensitive)
static META_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    [
        r"(?mi)^\*?Self-correction:.*$",
        r"(?mi)^\*?Revised approach:.*$",
        r"(?mi)^\*?Internal note:.*$",
        r"(?mi)^\*?Note to self:.*$",
        r"(?mi)^\*?Thinking:.*$",
        r"(?mi)^\*?Reasoning:.*$",
        r"(?mi)^\*?Analysis:.*$",
        r"(?mi)^\*?Let me think.*$",
        r"(?mi)^\*?On second thought.*$",
        r"(?mi)^\*?Correction:.*$",
        r"(?mi)^\*?Re-evaluating:.*$",
        r"(?mi)^\*?My answer should be.*$",
        r"(?mi)^\*?Since I don't have context.*$",
        r"(?mi)^\*?I'll assume.*$",
        r"(?mi)^\*?Based on what I think they're asking.*$",
    ]
    .iter()
    .map(|p| Regex::new(p).unwrap())
    .collect()
});

// Step 4b: conversational openers. A model that leaks its reasoning writes
// "Wait, let me redo that." on its own line, but a spoken answer can open with
// the same words ("Actually, we migrated that service last quarter."). A reply
// that is a single such line without any self-talk is kept; see
// `is_single_spoken_line`.
static CONVERSATIONAL_OPENER_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    [r"(?mi)^\*?Wait,.*$", r"(?mi)^\*?Actually,.*$", r"(?mi)^\*?Hmm,.*$"]
        .iter()
        .map(|p| Regex::new(p).unwrap())
        .collect()
});

/// Words that make an opener line a model talking to itself, not to the room.
static REASONING_CUE: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
        r"(?i)\b(?:let me|let's|i should|i need to|i'll|i will (?:re|try)|reconsider|re-?(?:read|think|evaluate|check)|rephrase|redo|misread|second thought|the user|the question|my (?:answer|response|previous))\b",
    )
    .unwrap()
});

/// The whole reply is one line that opens with "Wait," / "Actually," / "Hmm,"
/// and does not reason about itself: that is a spoken answer ("Actually, we
/// migrated that service last quarter"), not a leaked self-correction.
fn is_single_spoken_line(text: &str) -> bool {
    let mut lines = text.lines().map(str::trim).filter(|line| !line.is_empty());
    let (Some(line), None) = (lines.next(), lines.next()) else {
        return false;
    };
    CONVERSATIONAL_OPENER_PATTERNS.iter().any(|re| re.is_match(line)) && !REASONING_CUE.is_match(line)
}

// Step 5: placeholder token patterns (no options => default, case-sensitive)
static PLACEHOLDER_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    [
        r"\[[a-z][^\]]{2,}\]",
        r"\[[A-Z][^\]]{2,}\]",
        r"\[[A-Z]{2,}[^\]]*\]",
    ]
    .iter()
    .map(|p| Regex::new(p).unwrap())
    .collect()
});

// Step 7.1: camelCase merger. Only a lowercase function word fused to the next
// word ("myExperience") is a merger. Splitting every `aB` turned `useEffect`,
// JavaScript, WebSocket and DynamoDB into "use Effect", "Java Script"...
static CAMEL_PATTERN: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"\b(my|the|our|your|their|and|of)([A-Z][a-z])").unwrap());

// Step 7.2: common lowercase mergers (caseInsensitive, whole-word \b...\b)
static COMMON_MERGERS: &[(&str, &str)] = &[
    ("ofthese", "of these"),
    ("ofthe", "of the"),
    ("ona", "on a"),
    ("lookingfor", "looking for"),
    ("backfor", "back for"),
    ("wewere", "we were"),
    ("forthat", "for that"),
    ("andthe", "and the"),
    ("technicalrequirements", "technical requirements"),
    ("myexperience", "my experience"),
    ("directlytranslates", "directly translates"),
    ("directlydrive", "directly drive"),
    ("thekey", "the key"),
    ("themost", "the most"),
    ("focuson", "focus on"),
    ("goingwell", "going well"),
    ("digginginto", "digging into"),
    ("toreproduce", "to reproduce"),
    ("confirmthe", "confirm the"),
    ("meantthat", "meant that"),
    ("wherethe", "where the"),
    ("duringpeak", "during peak"),
    ("stabledelivery", "stable delivery"),
    ("criticalincidents", "critical incidents"),
    ("asituation", "a situation"),
    ("irecall", "I recall"),
    ("iapproach", "I approach"),
    ("mytesting", "my testing"),
    ("thatmigration", "that migration"),
    ("myfirst", "my first"),
    ("tobuild", "to build"),
    ("wheni", "when I"),
    ("wethen", "we then"),
];

static COMMON_MERGER_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    COMMON_MERGERS
        .iter()
        .map(|(merger, _)| Regex::new(&format!(r"(?i)\b{merger}\b")).unwrap())
        .collect()
});

// Step 7.2b: bullet repair — requires lookahead → fancy-regex
static BULLET_PATTERN: Lazy<FancyRegex> =
    Lazy::new(|| FancyRegex::new(r"(^|\n)([\-\x{2022}\*])(?=[A-Za-z])").unwrap());

// Step 7.3: split proper-noun map (caseInsensitive, whole-word)
static SPLIT_PROPER_NOUN_MAP: &[(&str, &str)] = &[
    ("postgre sql", "PostgreSQL"),
    ("no sql", "NoSQL"),
    ("my sql", "MySQL"),
    ("mongo db", "MongoDB"),
    ("dynamo db", "DynamoDB"),
    ("rabbit mq", "RabbitMQ"),
    ("io t", "IoT"),
    ("graph ql", "GraphQL"),
    ("git hub", "GitHub"),
    ("git lab", "GitLab"),
    ("kube rnetes", "Kubernetes"),
    ("terra form", "Terraform"),
];

static SPLIT_PROPER_NOUN_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    SPLIT_PROPER_NOUN_MAP
        .iter()
        .map(|(broken, _)| Regex::new(&format!(r"(?i)\b{}\b", regex::escape(broken))).unwrap())
        .collect()
});

// Step 7.3b: percentage fix
static PERCENTAGE_PATTERN: Lazy<Regex> = Lazy::new(|| Regex::new(r"\b(\d)\s(\d+%)\b").unwrap());

// ─────────────────────────────────────────────
// Helpers replicating Swift Foundation semantics
// ─────────────────────────────────────────────

/// Swift `.whitespaces` = Unicode whitespace EXCLUDING newlines.
fn is_swift_whitespace(c: char) -> bool {
    // CharacterSet.whitespaces == Unicode general category Zs plus the TAB.
    c == '\t' || (c.is_whitespace() && c != '\n' && c != '\r' && !is_newline_only(c))
}

/// Characters Swift treats as newlines (so they are excluded from `.whitespaces`).
fn is_newline_only(c: char) -> bool {
    matches!(
        c,
        '\n' | '\r' | '\u{0B}' | '\u{0C}' | '\u{85}' | '\u{2028}' | '\u{2029}'
    )
}

/// Swift `trimmingCharacters(in: .whitespaces)` — trims leading/trailing
/// whitespace (NOT newlines).
fn trim_whitespaces(s: &str) -> &str {
    s.trim_matches(is_swift_whitespace)
}

/// Swift `trimmingCharacters(in: .whitespacesAndNewlines)`.
fn trim_whitespaces_and_newlines(s: &str) -> &str {
    s.trim_matches(|c: char| is_swift_whitespace(c) || is_newline_only(c))
}

// ─────────────────────────────────────────────
// Sanitize pipeline
// ─────────────────────────────────────────────

/// Sanitize response text. Byte-exact port of `ResponseOutputSanitizer.sanitize`.
#[uniffi::export]
pub fn sanitize_response_output(text: String) -> String {
    let mut result = text.clone();

    // 0. Strip ERROR: text and API error messages
    result = strip_error_text(&result);

    // 1. Strip delimiter blocks (CoT self-correction sections)
    result = strip_delimiter_blocks(&result);

    // 2. Strip XML-style reasoning tags
    result = strip_xml_reasoning_tags(&result);

    // 3. Strip HTML comment blocks
    result = strip_html_comments(&result);

    // 4. Strip lines starting with meta-commentary markers
    for re in META_PATTERNS.iter() {
        result = re.replace_all(&result, "").into_owned();
    }
    if !is_single_spoken_line(&result) {
        for re in CONVERSATIONAL_OPENER_PATTERNS.iter() {
            result = re.replace_all(&result, "").into_owned();
        }
    }

    // 5. Drop any sentence that needed a placeholder. Deleting only the token left
    // "I'm ." and "from , and I live in  now." — a gap the user reads aloud; a
    // sentence that depends on a detail nobody gave cannot be spoken.
    result = drop_placeholder_sentences(&result);
    result = strip_source_clause(&result);
    result = drop_source_talk(&result);

    // 6. Collapse consecutive blank lines, then trim whitespaces+newlines.
    result = collapse_blank_lines(&result);

    // 7. Prompts escape what people said, and a model can copy the escape.
    result = decode_prompt_escapes(&result);

    // 8. Repair recurring spacing artifacts
    result = repair_known_spacing_artifacts(&result);
    result = repair_split_proper_nouns(&result);

    result
}

/// Undoes `escape_prompt_data` in prose. Inside backticks an entity may be the
/// answer ("write `&lt;` in HTML"), so code is left alone.
fn decode_prompt_escapes(text: &str) -> String {
    text.split('`')
        .enumerate()
        .map(|(index, part)| {
            if index % 2 == 1 {
                return part.to_string();
            }
            part.replace("&lt;", "<")
                .replace("&gt;", ">")
                .replace("&quot;", "\"")
                .replace("&amp;", "&")
        })
        .collect::<Vec<_>>()
        .join("`")
}

fn has_placeholder(text: &str) -> bool {
    // Code is never a placeholder: `array[high]` and `dp[i][j]` matched the
    // lowercase pattern and deleted every sentence of a correct code answer
    // (qa-eval ci-06, 2026-10-27). Only the prose outside backticks counts.
    let prose: String = text.split('`').step_by(2).collect();
    PLACEHOLDER_PATTERNS.iter().any(|re| re.is_match(&prose))
}

/// Sentences where the speaker talks about the material they were given ("from
/// the details I've shared", "I haven't provided an example") instead of being
/// the person. The answer is read aloud as the user's own words, so these give
/// away the setup. Found live: a fill-in-cue answer opened with "I haven't
/// provided a specific production-outage example, so I can't give a factual
/// account" before the cue.
static SOURCE_TALK_PATTERNS: Lazy<Vec<Regex>> = Lazy::new(|| {
    [
        r"(?i)\b(details|information|facts|context|background|resume|résumé|profile)\b[^.!?\n]{0,25}\b(I|you)(?:'|’)?(?:ve| have)\s+(?:shared|provided|given|supplied)\b",
        r"(?i)\b(?:from|based on|according to)\s+(?:what|the (?:details|information|facts|background|context))\s+(?:I|you)(?:'|’)?(?:ve| have)\s+(?:shared|provided|given|supplied)\b",
        r"(?i)\bI\s+(?:haven(?:'|’)t|have not|didn(?:'|’)t|did not)\s+(?:provided|provide|shared|share|supplied|supply)\s+(?:a|an|any|the)\s+[a-z -]{0,40}(?:example|incident|story|details?)\b",
        r"(?i)\bI\s+(?:haven(?:'|’)t|have not|didn(?:'|’)t|did not)\s+(?:described|describe|mentioned|mention|listed|list|provided|provide|shared|share)\s+(?:any|a|an|the|details?|specifics?)\b[^.!?\n]{0,40}\b(?:work|experience|details?|background|usage|example|story|incident|situation|disagreement|instance)\b",
        // "I haven't been told whether I've worked with…", "I was given my background": the
        // speaker talking about the information they hold on their own experience.
        // "I don't have a specific example of that to describe": the speaker saying the user has
        // no story, which is the one thing a candidate must never say aloud.
        r"(?i)\bI\s+(?:don(?:'|’)t|do not|can(?:'|’)t|cannot|haven(?:'|’)t|have not|have no)\s+(?:have\s+|got\s+|had\s+|a\s+)?(?:(?:a|an|any)\s+)?(?:specific|particular|real|concrete|relevant|good)?\s*(?:example|story|incident|instance)s?\b",
        r"(?i)\bI\s+(?:(?:haven(?:'|’)t|have not|wasn(?:'|’)t|was not|hadn(?:'|’)t|had not)\s+been|was|have been|had been)\s+(?:told|given|informed|provided|briefed)\b[^.!?\n]{0,80}?\b(?:my\s+(?:own\s+)?(?:experience|background|work|history|role|résumé|resume|profile)|I(?:'|’)ve\s+(?:worked|done|handled|run|led|built|had)|I\s+have\s+(?:worked|done|handled|run|led|built|had)|I\s+(?:worked|did|handled|ran|led|built))\b",
    ]
    .iter()
    .map(|p| Regex::new(p).unwrap())
    .collect()
});

/// Drops the sentences that talk about the supplied material, but only when what
/// remains is still a whole answer (some words, ending on a sentence end). Removing
/// the one sentence that carried the answer would leave a fragment, or nothing, and a
/// fragment reads as cut off; the text is then left alone.
fn drop_source_talk(text: &str) -> String {
    let dropped = drop_sentences_where(text, &has_source_talk);
    if dropped == text {
        return dropped;
    }
    let remaining = dropped.trim();
    let whole = remaining.split_whitespace().count() >= 3
        && crate::assumed_parts::ends_on_sentence_end(remaining)
        && !crate::assumed_parts::has_unbalanced_marks(remaining);
    if whole { dropped } else { text.to_string() }
}

/// A leading clause that is source talk, joined to the real answer by ", but" / ", though" /
/// ", yet" / "; however,", is removed with its conjunction and the remainder is capitalised:
/// "I have not described a specific disagreement, but on the ward I train nurses." becomes
/// "On the ward I train nurses." Sentence-level source talk is left to `drop_source_talk`.
fn strip_source_clause(text: &str) -> String {
    static LEAD: Lazy<Regex> = Lazy::new(|| Regex::new(r"(?i)(^|[.!?]\s+|\n)([^.!?\n;,]*?)(?:,\s*(?:but|though|yet)\b|;\s*however,)\s*").unwrap());
    let mut out = String::with_capacity(text.len());
    let mut last = 0usize;
    for caps in LEAD.captures_iter(text) {
        let (whole, lead, clause) = (caps.get(0).unwrap(), caps.get(1).unwrap(), caps.get(2).unwrap());
        if !has_source_talk(clause.as_str()) { continue; }
        // A match that starts inside the character just consumed would slice backwards.
        if whole.start() < last { continue; }
        let rest = &text[whole.end()..];
        let Some(first) = rest.chars().next() else { continue };
        out.push_str(&text[last..whole.start()]);
        out.push_str(lead.as_str());
        out.extend(first.to_uppercase());
        last = whole.end() + first.len_utf8();
    }
    out.push_str(&text[last..]);
    strip_trailing_source_clause(&out)
}

/// The same talk after the real answer: "I owned the product and worked with design, but I
/// don't have a specific example to describe." keeps what is said and loses the clause.
fn strip_trailing_source_clause(text: &str) -> String {
    static TAIL: Lazy<Regex> = Lazy::new(|| Regex::new(r"(?i),\s*(?:but|though|yet)\s+([^.!?\n]*)([.!?])").unwrap());
    let mut out = String::with_capacity(text.len());
    let mut last = 0usize;
    for caps in TAIL.captures_iter(text) {
        if !has_source_talk(&caps[1]) { continue; }
        let (whole, stop) = (caps.get(0).unwrap(), caps.get(2).unwrap());
        out.push_str(&text[last..whole.start()]);
        out.push_str(stop.as_str());
        last = whole.end();
    }
    out.push_str(&text[last..]);
    out
}

fn has_source_talk(text: &str) -> bool {
    SOURCE_TALK_PATTERNS.iter().any(|re| re.is_match(text))
}

/// Removes every sentence (or line) that contains an unresolved placeholder token.
fn drop_placeholder_sentences(text: &str) -> String {
    drop_sentences_where(text, &has_placeholder)
}

/// Removes every sentence (or line) for which `bad` is true. Code fences are kept.
fn drop_sentences_where(text: &str, bad: &dyn Fn(&str) -> bool) -> String {
    if !bad(text) {
        return text.to_string();
    }
    let mut kept = String::with_capacity(text.len());
    let mut sentence = String::new();
    let mut chars = text.chars().peekable();
    // Lines inside a ``` fence are code and are kept whole.
    let mut in_fence = false;
    let mut flush = |sentence: &mut String, kept: &mut String| {
        let fence_line = sentence.trim_start().starts_with("```");
        if fence_line || in_fence || !bad(sentence) {
            kept.push_str(sentence);
        }
        if fence_line {
            in_fence = !in_fence;
        }
        sentence.clear();
    };
    while let Some(c) = chars.next() {
        sentence.push(c);
        // The danda "।" ends Bangla and Hindi sentences. Splitting on `.!?` alone
        // made a whole Bangla answer one sentence, so one placeholder in it
        // dropped the entire answer.
        let is_stop = matches!(c, '.' | '!' | '?' | '。' | '！' | '？' | '।' | '॥' | '؟' | '۔');
        if is_stop {
            // A closing mark or quote after the stop belongs to this sentence
            // (".»"): leaving it to open the next one glued two sentences together.
            while let Some(n) = chars.peek().copied().filter(|n| crate::assumed_parts::is_closer(*n)) {
                sentence.push(n);
                chars.next();
            }
        }
        let ends = c == '\n' || (is_stop && chars.peek().map_or(true, |n| n.is_whitespace()));
        if ends {
            // Keep the whitespace that follows with the sentence it trails.
            while let Some(n) = chars.peek().copied().filter(|n| n.is_whitespace() && *n != '\n') {
                sentence.push(n);
                chars.next();
            }
            flush(&mut sentence, &mut kept);
        }
    }
    flush(&mut sentence, &mut kept);
    // Dropping a sentence out of a mark must not leave half a mark behind.
    if kept.len() != text.len() && (kept.contains('«') || kept.contains('»')) {
        return crate::assumed_parts::flatten_marks(&kept);
    }
    kept
}

fn strip_error_text(text: &str) -> String {
    let mut result = text.to_string();
    for re in ERROR_LINE_PATTERNS.iter() {
        result = re.replace_all(&result, "").into_owned();
    }
    result = INLINE_ERROR_PATTERN.replace_all(&result, "").into_owned();
    result
}

fn strip_delimiter_blocks(text: &str) -> String {
    let mut result = text.to_string();
    for re in DELIMITER_BLOCK_PATTERNS.iter() {
        result = re.replace_all(&result, "").into_owned();
    }
    result
}

fn strip_xml_reasoning_tags(text: &str) -> String {
    let mut result = text.to_string();
    for re in XML_REASONING_PATTERNS.iter() {
        result = re.replace_all(&result, "").into_owned();
    }
    result
}

fn strip_html_comments(text: &str) -> String {
    // A comment between two words must not fuse them ("Before<!-- -->After").
    let mut out = String::with_capacity(text.len());
    let mut last = 0;
    for m in HTML_COMMENT_PATTERN.find_iter(text) {
        out.push_str(&text[last..m.start()]);
        let before = text[..m.start()].chars().next_back();
        let after = text[m.end()..].chars().next();
        if before.is_some_and(|c| !c.is_whitespace()) && after.is_some_and(|c| !c.is_whitespace()) {
            out.push(' ');
        }
        last = m.end();
    }
    out.push_str(&text[last..]);
    out
}

/// Step 6: collapse runs of blank lines (a blank line dropped only when the
/// previously kept line is also blank), then trim whitespaces+newlines.
fn collapse_blank_lines(text: &str) -> String {
    let mut acc: Vec<&str> = Vec::new();
    for line in text.split('\n') {
        let line_blank = trim_whitespaces(line).is_empty();
        let prev_blank = acc
            .last()
            .map(|l| trim_whitespaces(l).is_empty())
            .unwrap_or(false);
        if line_blank && prev_blank {
            continue;
        }
        acc.push(line);
    }
    let joined = acc.join("\n");
    trim_whitespaces_and_newlines(&joined).to_string()
}

fn repair_known_spacing_artifacts(text: &str) -> String {
    // 1. camelCase mergers, in prose only: inline code and fenced blocks keep
    // their identifiers exactly as written.
    let mut result = text
        .split('`')
        .enumerate()
        .map(|(i, part)| {
            if i % 2 == 0 {
                CAMEL_PATTERN.replace_all(part, "$1 $2").into_owned()
            } else {
                part.to_string()
            }
        })
        .collect::<Vec<_>>()
        .join("`");

    // 1b. start-of-word capital merger: dead code in Swift (see module docs) —
    // intentionally omitted for byte-exact parity.

    // 2. common lowercase mergers
    for (re, (_, replacement)) in COMMON_MERGER_PATTERNS.iter().zip(COMMON_MERGERS.iter()) {
        result = re.replace_all(&result, *replacement).into_owned();
    }

    // 2b. bullet repair via fancy-regex lookahead. Template "$1$2 ".
    result = BULLET_PATTERN.replace_all(&result, "$1$2 ").into_owned();

    result
}

fn repair_split_proper_nouns(text: &str) -> String {
    let mut result = text.to_string();
    for (re, (_, fixed)) in SPLIT_PROPER_NOUN_PATTERNS
        .iter()
        .zip(SPLIT_PROPER_NOUN_MAP.iter())
    {
        result = re.replace_all(&result, *fixed).into_owned();
    }
    result = PERCENTAGE_PATTERN.replace_all(&result, "$1$2").into_owned();
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn overlapping_source_clause_matches_never_panic() {
        for input in [
            "I have not described a specific example, but.\nI have not described a specific example, but we shipped it.",
            "I have no specific example, but!\n\nI have no specific example, but we shipped it.",
            "I have not described a specific example, but\n? I have not described one, but we shipped.",
        ] {
            let _ = sanitize_response_output(input.to_string());
        }
    }

    #[test]
    fn passthrough_clean_text() {
        let input = "I led the migration to a new database and reduced latency.".to_string();
        assert_eq!(sanitize_response_output(input.clone()), input);
    }

    #[test]
    fn strips_error_line() {
        let input = "ERROR: something broke\nThis is the real answer.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "This is the real answer.");
    }

    #[test]
    fn strips_api_error_line_case_insensitive() {
        let input = "api error: rate limited\nReal content here works fine.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Real content here works fine.");
    }

    #[test]
    fn a_spoken_sentence_about_a_failed_api_call_is_kept_whole() {
        // An engineer describing an incident says "failed" and "API" in one
        // sentence; cutting from "failed" to the end of the line truncated it.
        for input in [
            "When a request failed on the payment API, I added idempotent retries.",
            "The request failed because the API returned 500, so we added a circuit breaker.",
            "Our timeout on the public API was too low, so I raised it and added backoff.",
        ] {
            assert_eq!(sanitize_response_output(input.to_string()), input);
        }
    }

    #[test]
    fn a_leaked_api_error_line_is_still_stripped() {
        let input = "failed to reach the API: connection timeout\nReal content here works fine.";
        assert_eq!(sanitize_response_output(input.to_string()), "Real content here works fine.");
        let input = "error calling the Gemini API: quota exceeded\nReal content here works fine.";
        assert_eq!(sanitize_response_output(input.to_string()), "Real content here works fine.");
    }

    #[test]
    fn a_lone_self_correction_is_still_stripped() {
        for input in [
            "Wait, let me redo that.",
            "Hmm, I should rephrase my answer.",
            "Actually, the user is asking about Kafka, so I need to reconsider.",
            "Wait, reconsider Y\nHmm, actually Z is the answer.",
        ] {
            assert_eq!(sanitize_response_output(input.to_string()), "", "{input}");
        }
    }

    #[test]
    fn a_spoken_opener_that_is_the_whole_answer_is_not_erased() {
        // "Actually," / "Wait," / "Hmm," lines are stripped as leaked
        // self-correction, but only when a real answer remains. As the entire
        // reply they are the answer, and erasing them withheld a good answer.
        for input in [
            "Actually, we migrated that service last quarter and it cut latency.",
            "Wait, that was a different project, and we used Kafka there.",
            "Hmm, I would start by measuring the p99 before changing anything.",
        ] {
            assert_eq!(sanitize_response_output(input.to_string()), input);
        }
    }

    #[test]
    fn empty_after_strip_with_error_word_is_withheld() {
        let input = "ERROR: total failure".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "");
    }

    #[test]
    fn bracketed_generation_failure_is_withheld() {
        let input = "[GENERATION_FAILED]: No response from Gemini API within 90s".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "");
    }

    #[test]
    fn empty_input_no_error_word_stays_empty() {
        let input = "   ".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "");
    }

    #[test]
    fn strips_dashed_delimiter_block() {
        let input = "Answer start.\n---\nself-correction internals\n---\nAnswer end.".to_string();
        let out = sanitize_response_output(input);
        // The block "---\n...---" is removed, leaving "Answer start.\n\nAnswer end."
        // then blank-line collapse keeps one blank line.
        assert_eq!(out, "Answer start.\n\nAnswer end.");
    }

    #[test]
    fn strips_star_delimiter_block() {
        let input = "Top.\n***\nhidden cot\n***\nBottom.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Top.\n\nBottom.");
    }

    #[test]
    fn decodes_prompt_escapes_in_prose_only() {
        assert_eq!(
            sanitize_response_output("Use 1 &lt; 2 &amp; a &quot;guard&quot;.".to_string()),
            "Use 1 < 2 & a \"guard\"."
        );
        assert_eq!(
            sanitize_response_output("In HTML write `&lt;` for that.".to_string()),
            "In HTML write `&lt;` for that."
        );
    }

    #[test]
    fn strips_thinking_tag() {
        let input = "<thinking>internal stuff</thinking>The visible answer.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "The visible answer.");
    }

    #[test]
    fn strips_reasoning_tag_case_insensitive_multiline() {
        let input = "<Reasoning>\nline one\nline two\n</Reasoning>\nKept text.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Kept text.");
    }

    #[test]
    fn strips_html_comment() {
        let input = "Before<!-- hidden\nmulti-line -->After here we go.".to_string();
        let out = sanitize_response_output(input);
        // The comment is replaced by a space when it sat between two words.
        assert_eq!(out, "Before After here we go.");
    }

    #[test]
    fn strips_meta_commentary_lines() {
        let input = "Self-correction: I should rephrase\nActually, here is the answer text.\nThe final answer line.".to_string();
        let out = sanitize_response_output(input);
        // "Self-correction:..." and "Actually,..." lines removed (whole lines).
        assert_eq!(out, "The final answer line.");
    }

    #[test]
    fn strips_meta_with_asterisk_prefix() {
        let input = "*Thinking: about it\nReal answer remains here.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Real answer remains here.");
    }

    #[test]
    fn strips_lowercase_placeholder() {
        let input = "Discuss [mention a specific project] in detail.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "");
    }

    #[test]
    fn strips_capitalized_placeholder() {
        let input = "I worked at [Previous Company Name] for years.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "");
    }

    #[test]
    fn strips_allcaps_placeholder() {
        let input = "Highlight [YOUR EXPERIENCE] here.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "");
    }

    #[test]
    fn collapses_consecutive_blank_lines() {
        let input = "Line one.\n\n\n\nLine two.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Line one.\n\nLine two.");
    }

    #[test]
    fn camelcase_merger_split() {
        let input = "This is myExperience with systems.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "This is my Experience with systems.");
    }

    #[test]
    fn identifiers_and_brand_names_are_not_split() {
        for input in [
            "Use useEffect after render and useLayoutEffect before paint.",
            "JavaScript and TypeScript both run on WebSocket servers with DynamoDB.",
            "Call `myFunction` or theMigration in `isLoading`.",
        ] {
            let out = sanitize_response_output(input.to_string());
            for word in ["useEffect", "useLayoutEffect", "JavaScript", "TypeScript", "WebSocket", "DynamoDB", "`myFunction`", "`isLoading`"] {
                assert_eq!(out.contains(word), input.contains(word), "{word} in {out}");
            }
        }
        assert_eq!(
            sanitize_response_output("Call `myFunction` or theMigration.".to_string()),
            "Call `myFunction` or the Migration."
        );
    }

    #[test]
    fn common_lowercase_merger() {
        let input = "I focuson the key parts.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "I focus on the key parts.");
    }

    #[test]
    fn common_merger_irecall_capitalizes() {
        let input = "Well irecall the migration vividly.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Well I recall the migration vividly.");
    }

    #[test]
    fn bullet_repair_adds_space() {
        let input = "Points:\n-First item\n-Second item".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Points:\n- First item\n- Second item");
    }

    #[test]
    fn split_proper_noun_postgres() {
        let input = "We migrated to postgre sql last year.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "We migrated to PostgreSQL last year.");
    }

    #[test]
    fn split_proper_noun_github_case_insensitive() {
        let input = "Code lives on Git Hub now.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Code lives on GitHub now.");
    }

    #[test]
    fn percentage_fix() {
        // Swift's percentage pattern `\b(\d)\s(\d+%)\b` requires a word boundary
        // AFTER the '%'; with '%' followed by space/end there is none, so neither
        // Swift nor this port rewrites "3 0%" here. Parity = leave it unchanged.
        let input = "We improved performance by 3 0% overall.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "We improved performance by 3 0% overall.");
    }

    #[test]
    fn a_sentence_that_needed_a_placeholder_is_dropped_not_left_with_a_gap() {
        // "I'm ." and "from , and I live in  now." are unspeakable; the sentences
        // around them are not affected.
        let out = sanitize_response_output(
            "Great to meet you too. I'm [Name]. Happy to start whenever you are.".to_string(),
        );
        assert_eq!(out, "Great to meet you too. Happy to start whenever you are.");

        let out = sanitize_response_output(
            "I'm from **[country not provided]**, and I live in [city] now.".to_string(),
        );
        assert_eq!(out, "");
    }

    #[test]
    fn a_placeholder_in_one_bangla_sentence_keeps_the_rest_of_the_answer() {
        let out = sanitize_response_output(
            "হ্যাঁ, আমি আসব। আমি [Company] এ কাজ করি। কখন বের হবে বলো।".to_string(),
        );
        assert_eq!(out, "হ্যাঁ, আমি আসব। কখন বের হবে বলো।");
    }

    #[test]
    fn trims_leading_trailing_whitespace_and_newlines() {
        let input = "\n\n  Trimmed answer.  \n\n".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Trimmed answer.");
    }

    #[test]
    fn code_indexes_are_not_placeholders() {
        let inline = "There are two bugs. With `high` set to the length, `array[high]` is out of bounds. When `array[mid] < target`, use `low = mid + 1`.";
        assert_eq!(sanitize_response_output(inline.to_string()), inline);
        let fenced = "Use a DP table:\n```python\ndp[i][j] = dp[i - 1][j - 1] + 1\nreturn dp[n][m]\n```\nThat is O(nm).";
        assert_eq!(sanitize_response_output(fenced.to_string()), fenced);
        // A placeholder in prose next to code is still dropped.
        assert_eq!(
            sanitize_response_output("I worked at [company name]. The fix is `low = mid + 1`.".to_string()),
            "The fix is `low = mid + 1`."
        );
    }

    #[test]
    fn combined_cot_and_placeholder() {
        let input =
            "<thinking>plan</thinking>\nDiscuss [Insert topic] here.\n\n\nFinal point.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "Final point.");
    }

    #[test]
    fn multiple_mergers_in_sequence() {
        let input = "ofthe team focuson goingwell results.".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "of the team focus on going well results.");
    }

    #[test]
    fn non_error_empty_result_not_replaced() {
        // Placeholder-only content with no error word collapses to empty, no fallback.
        let input = "[lowercase placeholder text]".to_string();
        let out = sanitize_response_output(input);
        assert_eq!(out, "");
    }
}

#[cfg(test)]
mod source_talk_tests {
    use super::sanitize_response_output;

    #[test]
    fn drops_sentences_that_talk_about_the_supplied_material() {
        let out = sanitize_response_output("I haven't provided a specific production-outage example, so I can't give a factual account without filling in details. Next I'd cover the rollout.".into());
        assert_eq!(out, "Next I'd cover the rollout.");
        let out = sanitize_response_output("That's the main project I can speak to from the details I've shared. I built the review flow.".into());
        assert_eq!(out, "I built the review flow.");
    }

    #[test]
    fn drops_talk_about_what_the_profile_described_or_listed() {
        // Live defect (Kubernetes question with a résumé): the reply spoke about the profile.
        let out = sanitize_response_output("I haven't described any Kubernetes work. I have run services on AWS and I would pick it up quickly.".into());
        assert_eq!(out, "I have run services on AWS and I would pick it up quickly.");
        let out = sanitize_response_output("I have not provided details about Kubernetes experience. I have deployed with Docker.".into());
        assert_eq!(out, "I have deployed with Docker.");
        let text = "I haven't mentioned the budget to anyone yet. I haven't listed the hours.";
        assert_eq!(sanitize_response_output(text.into()), text);
    }

    #[test]
    fn drops_talk_about_what_the_speaker_was_told_or_given_about_their_own_experience() {
        let text = "I haven't been told whether I've worked with another client on the same kind of problem. I have analyzed campaign performance for a spring product launch.";
        assert_eq!(sanitize_response_output(text.into()), "I have analyzed campaign performance for a spring product launch.");
        let given = "I was given my background in the brief. I ran the weekly dashboard.";
        assert_eq!(sanitize_response_output(given.into()), "I ran the weekly dashboard.");
        let only = "I haven't been told whether I've worked with another client.";
        assert_eq!(sanitize_response_output(only.into()), only);
        let real = "I was told the launch slips a week. We will adjust the plan.";
        assert_eq!(sanitize_response_output(real.into()), real);
    }

    #[test]
    fn saying_the_user_has_no_example_is_cut_and_the_real_answer_kept() {
        let text = "I owned the invoicing product at Harbor Software and worked with design and engineering, but I don't have a specific example of conflicting stakeholders to describe. «We had different views about which billing problem to address first».";
        assert_eq!(
            sanitize_response_output(text.into()),
            "I owned the invoicing product at Harbor Software and worked with design and engineering. «We had different views about which billing problem to address first»."
        );
        // A whole sentence of it goes when other sentences remain.
        let sentence = "I don't have a particular story about that. On the ward I train new nurses.";
        assert_eq!(sanitize_response_output(sentence.into()), "On the ward I train new nurses.");
        // Said about something else, or as a plain conditional, it is not touched.
        let other = "We don't have an example in the docs, so I'd write one with the team.";
        assert!(sanitize_response_output(other.into()).contains("write one"));
    }

    #[test]
    fn a_leading_source_clause_is_cut_and_the_rest_kept() {
        let text = "I have not described a specific disagreement, but on the surgical ward I train new nurses and helped introduce an electronic handover checklist. «A colleague and I had different views.»";
        assert_eq!(sanitize_response_output(text.into()), "On the surgical ward I train new nurses and helped introduce an electronic handover checklist. «A colleague and I had different views.»");
        let plain = "I haven't shared the report, but I will send it today.";
        assert_eq!(sanitize_response_output(plain.into()), plain);
    }

    #[test]
    fn a_sentence_that_would_leave_a_fragment_or_nothing_is_not_dropped() {
        // The only sentence is the source talk: nothing would remain.
        let only = "I haven't described any Tableau work.";
        assert_eq!(sanitize_response_output(only.into()), only);
        // A leading clause is cut instead, and the rest stays (see strip_source_clause).
        let clause = "I haven't described any Tableau work, but I have built dashboards and I would pick it up quickly.";
        assert_eq!(sanitize_response_output(clause.into()), "I have built dashboards and I would pick it up quickly.");
        // What would remain is a fragment without a stop.
        let fragment = "I haven't described any Tableau work. I have built dashboards and would pick it up";
        assert_eq!(sanitize_response_output(fragment.into()), fragment);
    }

    #[test]
    fn a_stop_inside_a_mark_does_not_glue_two_sentences_together() {
        let text = "I haven't described any Tableau work. «I built the weekly dashboard.» «I would pick it up quickly.»";
        assert_eq!(sanitize_response_output(text.into()), "«I built the weekly dashboard.» «I would pick it up quickly.»");
        // The first sentence below ends ".»": dropping the placeholder sentence after it keeps the mark whole.
        let text = "I «built the dashboard.» See [unknown]. I «shared it.»";
        assert_eq!(sanitize_response_output(text.into()), "I «built the dashboard.» I «shared it.»");
    }

    #[test]
    fn keeps_ordinary_workplace_speech() {
        let text = "I haven't shared the report with the team yet. The details are in the doc.";
        assert_eq!(sanitize_response_output(text.into()), text);
    }
}
