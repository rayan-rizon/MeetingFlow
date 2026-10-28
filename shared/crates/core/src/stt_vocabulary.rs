//! Words the live transcriber should expect in this meeting.
//!
//! Deepgram (`keyterm`) and Soniox (`context.terms`) bias recognition toward a
//! short list of terms. Without it an uncommon name comes back spelled a new
//! way each time ("Rayan" → "Ryan", "Brian"), and so do the company and the
//! product words the whole conversation is about ("Kubernetes", "PostgreSQL").
//! The answer model then reasons over the misspelling.
//!
//! The list is built from what the user already gave the app: their account
//! name, the target company and role, the job description and the résumé. It
//! is deliberately short and distinctive. Boosting ordinary words makes the
//! recognizer hear them where they were not said, so a word only qualifies when
//! its shape marks it as a name or a technical term.
//!
//! The relay re-validates whatever arrives (flux-relay/keyterms.ts); this is
//! the shared definition of what the clients send.

use std::collections::HashMap;

/// Most terms sent to the provider. Deepgram recommends a focused list; both
/// providers accept far more, but every extra term is another false-positive
/// risk on ordinary speech.
pub const MAX_STT_KEYTERMS: usize = 20;
/// Longest single term, in characters.
pub const MAX_STT_KEYTERM_CHARS: usize = 40;
/// Text read from each long source. A résumé's distinctive words are on its
/// first pages; reading more only adds noise.
const MAX_SOURCE_CHARS: usize = 12_000;

/// Words with a "technical" shape that are still too common to boost.
const COMMON_SHAPED: &[&str] = &[
    "i", "a", "ok", "tv", "id", "it", "us", "uk", "eu", "am", "pm", "vs", "etc", "ie", "eg",
    "ceo", "cto", "cfo", "coo", "vp", "hr", "pr", "faq", "asap", "fyi", "gpa", "phd", "mba",
    "bsc", "msc", "ba", "bs", "ms", "ma", "llc", "inc", "ltd", "usa", "pdf", "url", "u.s", "e.g", "i.e",
];

/// Capitalized words that are not names or terms: résumé headings, months,
/// days, and sentence-opening words that a capital letter alone cannot tell
/// apart from a proper noun.
const COMMON_CAPITALIZED: &[&str] = &[
    "the", "and", "for", "with", "from", "into", "our", "your", "you", "we", "they", "this",
    "that", "these", "those", "who", "what", "when", "where", "why", "how", "will", "can",
    "must", "should", "would", "may", "are", "is", "be", "an", "as", "at", "by", "in", "of",
    "on", "or", "to", "if", "all", "any", "some", "other", "more", "most", "new", "key",
    "about", "role", "team", "teams", "company", "job", "description", "requirements",
    "responsibilities", "qualifications", "skills", "experience", "education", "summary",
    "profile", "objective", "projects", "project", "work", "history", "employment",
    "certifications", "awards", "languages", "interests", "references", "contact", "email",
    "phone", "address", "university", "college", "school", "bachelor", "master", "degree",
    "senior", "junior", "lead", "principal", "staff", "manager", "engineer", "developer",
    "intern", "internship", "present", "current", "remote", "hybrid", "full", "time",
    "part", "years", "year", "months", "month", "benefits", "salary", "location", "apply",
    "january", "february", "march", "april", "june", "july", "august", "september",
    "october", "november", "december", "jan", "feb", "mar", "apr", "jun", "jul", "aug",
    "sep", "sept", "oct", "nov", "dec", "monday", "tuesday", "wednesday", "thursday",
    "friday", "saturday", "sunday", "built", "designed", "developed", "led", "managed",
    "created", "implemented", "improved", "reduced", "increased", "worked", "responsible",
    "strong", "excellent", "ability", "knowledge", "understanding", "familiarity",
    "preferred", "required", "nice", "plus", "bonus", "join", "help", "build", "drive",
    "own", "ensure", "support", "collaborate", "communicate", "deliver", "using", "used",
    "backend", "frontend", "fullstack", "limited", "platform", "product", "products", "services",
    "service", "mobile", "cloud", "data", "systems", "system", "solutions", "technology",
    "technologies", "software", "hardware", "computer", "science", "engineering", "business",
];

/// Terms for the live transcriber, most important first: the user's name,
/// the target company, then distinctive words from the role, job description
/// and résumé ranked by how often they appear.
#[uniffi::export]
pub fn stt_keyterms(
    user_full_name: String,
    company_name: String,
    role: String,
    job_description: String,
    resume_text: String,
) -> Vec<String> {
    let mut out = KeytermList::default();

    let name = clean_phrase(&user_full_name);
    let name_parts: Vec<&str> = name.split(' ').filter(|p| is_name_part(p)).collect();
    if let Some(first) = name_parts.first() {
        // The first name is what people say ("Rayan, can you…"); the full
        // name is how they introduce the user.
        out.push(first);
        if name_parts.len() > 1 {
            out.push(&name_parts.join(" "));
        }
    }
    out.push(&clean_phrase(&company_name));

    let mut counts: HashMap<String, (usize, usize, String)> = HashMap::new();
    let mut order = 0usize;
    for source in [role.as_str(), job_description.as_str(), resume_text.as_str()] {
        for candidate in distinctive_words(truncate_chars(source, MAX_SOURCE_CHARS)) {
            let key = candidate.to_lowercase();
            let entry = counts.entry(key).or_insert_with(|| {
                order += 1;
                (0, order, candidate.clone())
            });
            entry.0 += 1;
        }
    }
    let mut ranked: Vec<(usize, usize, String)> = counts.into_values().collect();
    // More mentions first; ties keep first-seen order so the result is stable.
    ranked.sort_by(|a, b| b.0.cmp(&a.0).then(a.1.cmp(&b.1)));
    for (_, _, term) in ranked {
        out.push(&term);
    }
    out.terms
}

#[derive(Default)]
struct KeytermList {
    terms: Vec<String>,
}

impl KeytermList {
    fn push(&mut self, term: &str) {
        let term = term.trim();
        let chars = term.chars().count();
        if self.terms.len() >= MAX_STT_KEYTERMS || chars < 2 || chars > MAX_STT_KEYTERM_CHARS {
            return;
        }
        let lower = term.to_lowercase();
        if self.terms.iter().any(|t| t.to_lowercase() == lower) {
            return;
        }
        self.terms.push(term.to_string());
    }
}

/// Keep only characters a spoken term can contain, collapse whitespace.
fn clean_phrase(raw: &str) -> String {
    let kept: String = raw
        .chars()
        .map(|c| if is_term_char(c) { c } else { ' ' })
        .collect();
    kept.split_whitespace().collect::<Vec<_>>().join(" ")
}

fn is_term_char(c: char) -> bool {
    c.is_alphanumeric() || is_combining_mark(c) || matches!(c, '\'' | '’' | '-' | '.' | '+' | '#' | '&' | ' ')
}

/// Combining marks are not `is_alphanumeric`, but Indic and accented names are
/// spelled with them ("রায়ান" carries a nukta). Splitting on them would cut
/// the name in two. The Indic blocks are allowed whole, except the dandas.
fn is_combining_mark(c: char) -> bool {
    let code = c as u32;
    matches!(code, 0x0300..=0x036F | 0x1AB0..=0x1AFF | 0x1DC0..=0x1DFF | 0x20D0..=0x20FF | 0xFE20..=0xFE2F)
        || ((0x0900..=0x0DFF).contains(&code) && code != 0x0964 && code != 0x0965)
}

fn is_name_part(part: &str) -> bool {
    part.chars().filter(|c| c.is_alphabetic()).count() >= 2
}

fn truncate_chars(text: &str, max: usize) -> &str {
    match text.char_indices().nth(max) {
        Some((index, _)) => &text[..index],
        None => text,
    }
}

/// Words whose shape marks them as a name or a technical term.
///
/// - inner capitals: PostgreSQL, GraphQL, iOS, TypeScript, DynamoDB
/// - letters with digits: S3, EC2, K8s, Web3
/// - acronyms of 2-6 capitals: AWS, GCP, SQL (not inside an all-caps line,
///   where every heading word would qualify)
/// - symbol-bearing tech names: C++, C#, .NET, Node.js
/// - a capitalized word that is not the first word of its sentence and not a
///   common word: Kubernetes, Stripe, Figma
fn distinctive_words(text: &str) -> Vec<String> {
    let mut found = Vec::new();
    for line in text.lines() {
        let letters: Vec<char> = line.chars().filter(|c| c.is_alphabetic()).collect();
        let shouting = letters.len() >= 6 && letters.iter().all(|c| !c.is_lowercase());
        let mut sentence_start = true;
        for raw in line.split_whitespace() {
            if raw.chars().all(|c| matches!(c, '•' | '-' | '*' | '–' | '·' | '|')) {
                sentence_start = true;
                continue;
            }
            let word = strip_possessive(trim_word(raw));
            if !word.is_empty() && qualifies(word, sentence_start, shouting) {
                found.push(word.to_string());
            }
            sentence_start = raw.ends_with(['.', '!', '?', ':', ';']) && !looks_dotted_name(raw);
        }
    }
    found
}

/// "Rayan's" is the name "Rayan".
fn strip_possessive(word: &str) -> &str {
    word.strip_suffix("'s").or_else(|| word.strip_suffix("’s")).unwrap_or(word)
}

/// `Node.js`, `.NET`, `ASP.NET`: a dot that is part of the name.
fn looks_dotted_name(raw: &str) -> bool {
    let trimmed = raw.trim_end_matches(['.', ',', ';', ':', '!', '?', ')']);
    trimmed.contains('.') && trimmed.chars().last().is_some_and(|c| c.is_alphanumeric())
}

/// Strip surrounding punctuation but keep a trailing `++`/`#` and a leading `.`.
fn trim_word(raw: &str) -> &str {
    let start = raw
        .char_indices()
        .find(|(i, c)| c.is_alphanumeric() || (*c == '.' && raw[i + 1..].starts_with(|n: char| n.is_alphanumeric())))
        .map(|(i, _)| i)
        .unwrap_or(raw.len());
    let rest = &raw[start..];
    let mut end = rest.len();
    while let Some(c) = rest[..end].chars().last() {
        if c.is_alphanumeric() || c == '+' || c == '#' {
            break;
        }
        end -= c.len_utf8();
    }
    &rest[..end]
}

fn qualifies(word: &str, sentence_start: bool, shouting: bool) -> bool {
    let chars: Vec<char> = word.chars().collect();
    if chars.len() < 2 || chars.len() > MAX_STT_KEYTERM_CHARS {
        return false;
    }
    if !chars.iter().all(|c| c.is_alphanumeric() || matches!(c, '+' | '#' | '.' | '-' | '\'' | '’')) {
        return false;
    }
    let lower = word.to_lowercase();
    let letters = chars.iter().filter(|c| c.is_alphabetic()).count();
    if letters == 0 {
        return false;
    }
    if COMMON_SHAPED.contains(&lower.as_str()) {
        return false;
    }
    let has_digit = chars.iter().any(|c| c.is_ascii_digit());
    let has_symbol = chars.iter().any(|c| matches!(c, '+' | '#' | '.'));
    let upper = chars.iter().filter(|c| c.is_uppercase()).count();
    let inner_upper = chars.iter().skip(1).any(|c| c.is_uppercase());
    let all_upper = upper == letters;

    // Years, versions and numbers with a unit are not vocabulary.
    if has_digit && letters < 1 {
        return false;
    }
    if has_digit {
        return letters >= 1 && chars.len() <= 8 && !lower.ends_with("yrs") && !is_numeric_unit(&lower);
    }
    if has_symbol {
        return letters >= 1 && (chars.contains(&'+') || chars.contains(&'#') || upper > 0);
    }
    if all_upper {
        return !shouting && (2..=6).contains(&letters);
    }
    if inner_upper {
        return chars[0].is_alphabetic() && letters >= 3;
    }
    let capitalized = chars[0].is_uppercase();
    capitalized
        && !sentence_start
        && letters >= 4
        && !COMMON_CAPITALIZED.contains(&lower.as_str())
}

/// "5k", "10x", "3rd", "2nd" and the like.
fn is_numeric_unit(lower: &str) -> bool {
    let digits = lower.chars().take_while(|c| c.is_ascii_digit()).count();
    if digits == 0 {
        return false;
    }
    let unit = &lower[digits..];
    matches!(unit, "k" | "m" | "b" | "x" | "st" | "nd" | "rd" | "th" | "s" | "ms" | "gb" | "tb" | "mb" | "kb" | "h" | "hr" | "hrs" | "yr")
}

// ── On-device correction ─────────────────────────────────────────────────────
//
// Deepgram bills keyterms as a paid add-on, so its lanes (and the on-device and
// batch engines, which take no hints at all) are corrected after the fact
// instead, for free: a final transcript's spelling of a vocabulary term is
// replaced by the term itself. "postgres QL", "my sql", "c sharp", "dot net",
// "node js", "kubernetes" written "PostgresSQL"...
//
// Only terms whose shape is unmistakably technical are corrected: an inner
// capital, a digit, a symbol, or an acronym. A plain capitalized word is left
// alone, because the transcript's word may be a different, real one: "Ryan" is
// a colleague, not a misspelled "Rayan", and "stripe" is not always "Stripe".

/// Keys shorter than this match only exactly as spoken, never loosely.
const MIN_FUZZY_KEY: usize = 8;
/// Longest run of transcript words one term may replace ("c plus plus").
const MAX_WINDOW: usize = 3;

/// The transcript with spellings of technical vocabulary terms replaced by the
/// terms. Unchanged when nothing matched.
#[uniffi::export]
pub fn correct_transcript_vocabulary(text: String, terms: Vec<String>) -> String {
    let targets: Vec<Target> = terms.iter().filter_map(|t| Target::new(t)).collect();
    if targets.is_empty() || text.trim().is_empty() {
        return text;
    }
    let tokens: Vec<Token> = text.split_whitespace().map(Token::new).collect();
    let mut out: Vec<String> = Vec::with_capacity(tokens.len());
    let mut changed = false;
    let mut i = 0;
    'scan: while i < tokens.len() {
        for width in (1..=MAX_WINDOW.min(tokens.len() - i)).rev() {
            let window = &tokens[i..i + width];
            if window.iter().any(|t| t.core.is_empty()) {
                continue;
            }
            let spoken: String = window.iter().map(|t| t.spoken_key.as_str()).collect();
            let plain: String = window.iter().map(|t| t.plain_key.as_str()).collect();
            if let Some(target) = targets.iter().find(|t| t.matches(&spoken, &plain, width)) {
                let first = &window[0];
                let last = &window[width - 1];
                let replaced = format!("{}{}{}", first.prefix, target.term, last.suffix);
                let original: Vec<&str> = window.iter().map(|t| t.raw.as_str()).collect();
                if replaced != original.join(" ") {
                    changed = true;
                }
                out.push(replaced);
                i += width;
                continue 'scan;
            }
        }
        out.push(tokens[i].raw.clone());
        i += 1;
    }
    if changed { out.join(" ") } else { text }
}

struct Target {
    term: String,
    /// Symbols spelled as words: "C++" → "cplusplus", ".NET" → "dotnet".
    spoken_key: String,
    /// Letters and digits only, when that is still unambiguous.
    plain_key: Option<String>,
}

impl Target {
    fn new(term: &str) -> Option<Self> {
        let term = term.trim();
        if !is_technical_shape(term) {
            return None;
        }
        let spoken_key = spoken_key(term);
        let plain = plain_key(term);
        // "C++" → "c" and ".NET" → "net" would rewrite every "c" and "net".
        let symbol_led = term.starts_with('.') || term.contains('+') || term.contains('#');
        let plain_key = (!symbol_led && plain.chars().count() >= 3).then_some(plain);
        (spoken_key.chars().count() >= 3).then(|| Self { term: term.to_string(), spoken_key, plain_key })
    }

    fn matches(&self, spoken: &str, plain: &str, width: usize) -> bool {
        if spoken == self.spoken_key || self.plain_key.as_deref() == Some(plain) {
            return true;
        }
        // Loose matching only for long keys, over one or two words, where an
        // unrelated word or pair landing within an edit is implausible.
        let Some(key) = &self.plain_key else { return false };
        let len = key.chars().count();
        if len < MIN_FUZZY_KEY || width > 2 {
            return false;
        }
        let candidate: Vec<char> = plain.chars().collect();
        let wanted: Vec<char> = key.chars().collect();
        if candidate.len().abs_diff(wanted.len()) > 2 {
            return false;
        }
        let allowed = if len >= 12 { 2 } else { 1 };
        osa_distance(&candidate, &wanted) <= allowed
    }
}

/// An inner capital, a digit, a symbol, or an acronym of 2+ capitals.
fn is_technical_shape(term: &str) -> bool {
    let chars: Vec<char> = term.chars().collect();
    let letters: Vec<&char> = chars.iter().filter(|c| c.is_alphabetic()).collect();
    if letters.is_empty() || term.contains(' ') {
        return false;
    }
    let inner_upper = chars.iter().skip(1).any(|c| c.is_uppercase());
    let digit = chars.iter().any(|c| c.is_ascii_digit());
    let symbol = chars.iter().any(|c| matches!(c, '+' | '#' | '.'));
    let acronym = letters.len() >= 2 && letters.iter().all(|c| c.is_uppercase());
    inner_upper || digit || symbol || acronym
}

fn plain_key(text: &str) -> String {
    text.chars().filter(|c| c.is_alphanumeric()).flat_map(char::to_lowercase).collect()
}

fn spoken_key(text: &str) -> String {
    let mut out = String::new();
    for c in text.chars() {
        match c {
            '+' => out.push_str("plus"),
            '#' => out.push_str("sharp"),
            '.' => out.push_str("dot"),
            c if c.is_alphanumeric() => out.extend(c.to_lowercase()),
            _ => {}
        }
    }
    out
}

struct Token {
    raw: String,
    prefix: String,
    core: String,
    suffix: String,
    plain_key: String,
    spoken_key: String,
}

impl Token {
    fn new(raw: &str) -> Self {
        let start = raw.char_indices().find(|(_, c)| c.is_alphanumeric()).map(|(i, _)| i);
        let Some(start) = start else {
            return Self { raw: raw.into(), prefix: raw.into(), core: String::new(), suffix: String::new(),
                plain_key: String::new(), spoken_key: String::new() };
        };
        let end = raw
            .char_indices()
            .filter(|(_, c)| c.is_alphanumeric() || matches!(c, '+' | '#'))
            .map(|(i, c)| i + c.len_utf8())
            .last()
            .unwrap_or(raw.len());
        let mut core = raw[start..end].to_string();
        let mut suffix = raw[end..].to_string();
        // "PostgreSQL's": the possessive stays outside the term.
        for possessive in ["'s", "’s"] {
            if let Some(stem) = core.strip_suffix(possessive) {
                suffix = format!("{possessive}{suffix}");
                core = stem.to_string();
                break;
            }
        }
        let plain_key = plain_key(&core);
        let spoken_key = spoken_key(&core);
        Self { raw: raw.into(), prefix: raw[..start].into(), core, suffix, plain_key, spoken_key }
    }
}

/// Optimal string alignment distance (Levenshtein plus adjacent swaps).
fn osa_distance(a: &[char], b: &[char]) -> usize {
    let mut d = vec![vec![0usize; b.len() + 1]; a.len() + 1];
    for (i, row) in d.iter_mut().enumerate() {
        row[0] = i;
    }
    for j in 0..=b.len() {
        d[0][j] = j;
    }
    for i in 1..=a.len() {
        for j in 1..=b.len() {
            let cost = usize::from(a[i - 1] != b[j - 1]);
            d[i][j] = (d[i - 1][j] + 1).min(d[i][j - 1] + 1).min(d[i - 1][j - 1] + cost);
            if i > 1 && j > 1 && a[i - 1] == b[j - 2] && a[i - 2] == b[j - 1] {
                d[i][j] = d[i][j].min(d[i - 2][j - 2] + 1);
            }
        }
    }
    d[a.len()][b.len()]
}

#[cfg(test)]
mod correction_tests {
    use super::*;

    fn fix(text: &str, terms: &[&str]) -> String {
        correct_transcript_vocabulary(text.into(), terms.iter().map(|t| t.to_string()).collect())
    }

    const VOCAB: &[&str] = &["Rayan", "Stripe", "PostgreSQL", "MySQL", "GraphQL", "C++", "C#", ".NET",
        "Node.js", "K8s", "AWS", "iOS", "TypeScript", "Kafka"];

    #[test]
    fn spellings_of_technical_terms_are_fixed() {
        assert_eq!(fix("We moved from my sql to postgres QL.", VOCAB), "We moved from MySQL to PostgreSQL.");
        assert_eq!(fix("I write c plus plus and c sharp on dot net.", VOCAB), "I write C++ and C# on .NET.");
        assert_eq!(fix("The graph QL layer runs on node js in aws.", VOCAB), "The GraphQL layer runs on Node.js in AWS.");
        assert_eq!(fix("Type script on IOS, deployed to k8s.", VOCAB), "TypeScript on iOS, deployed to K8s.");
    }

    #[test]
    fn a_near_miss_of_a_long_term_is_fixed() {
        assert_eq!(fix("We use PostgresSQL for the ledger.", VOCAB), "We use PostgreSQL for the ledger.");
        assert_eq!(fix("PostgreSQL's planner", VOCAB), "PostgreSQL's planner");
        assert_eq!(fix("postgresql's planner", VOCAB), "PostgreSQL's planner");
    }

    #[test]
    fn names_and_ordinary_words_are_never_touched() {
        // A real colleague, a common word, and a plain-capitalized product.
        let text = "Ryan, can you strip the stripe off? Kafka is fine. My sister codes in c.";
        assert_eq!(fix(text, VOCAB), text);
        // ".NET" and "C++" never claim a bare "net" or "c".
        assert_eq!(fix("Net revenue is up. Plan c is fine.", VOCAB), "Net revenue is up. Plan c is fine.");
    }

    #[test]
    fn nothing_to_do_returns_the_text_as_it_was() {
        let text = "  spacing   kept  when nothing changes ";
        assert_eq!(fix(text, VOCAB), text);
        assert_eq!(fix(text, &[]), text);
        assert_eq!(fix("", VOCAB), "");
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn terms(name: &str, company: &str, role: &str, jd: &str, resume: &str) -> Vec<String> {
        stt_keyterms(name.into(), company.into(), role.into(), jd.into(), resume.into())
    }

    #[test]
    fn name_and_company_come_first() {
        let out = terms("Rayan Rizon", "Stripe", "", "", "");
        assert_eq!(out, vec!["Rayan", "Rayan Rizon", "Stripe"]);
    }

    #[test]
    fn single_name_is_one_term() {
        assert_eq!(terms("  Evin ", "", "", "", ""), vec!["Evin"]);
        assert!(terms("", "", "", "", "").is_empty());
        assert!(terms("x", "", "", "", "").is_empty());
    }

    #[test]
    fn technical_shapes_qualify() {
        let jd = "You will work with PostgreSQL, GraphQL and AWS. Experience with C++ or C# on .NET, \
                  plus Node.js and K8s. Deploy to EC2 and S3.";
        let out = terms("", "", "", jd, "");
        for expected in ["PostgreSQL", "GraphQL", "AWS", "C++", "C#", ".NET", "Node.js", "K8s", "EC2", "S3"] {
            assert!(out.iter().any(|t| t == expected), "missing {expected} in {out:?}");
        }
    }

    #[test]
    fn ordinary_and_heading_words_do_not_qualify() {
        let jd = "EXPERIENCE AND EDUCATION\nThe role requires Strong skills. You will Build things in January.\n\
                  Senior Engineer at a Company with 5 years and 10x growth in 2024.";
        let out = terms("", "", "", jd, "");
        for rejected in ["EXPERIENCE", "EDUCATION", "The", "Strong", "Build", "January", "Senior", "Engineer",
                         "Company", "5", "10x", "2024", "You"] {
            assert!(!out.iter().any(|t| t == rejected), "{rejected} should not be a keyterm: {out:?}");
        }
    }

    #[test]
    fn mid_sentence_proper_nouns_qualify_but_sentence_openers_do_not() {
        let out = terms("", "", "", "We deploy on Kubernetes daily. Kubernetes is hard. Figma for design.", "");
        assert!(out.contains(&"Kubernetes".to_string()), "{out:?}");
        // "Figma" opens its sentence and appears once: no evidence it is a name.
        assert!(!out.contains(&"Figma".to_string()), "{out:?}");
    }

    #[test]
    fn frequent_terms_rank_first_and_list_is_capped() {
        let mut resume = String::from("Built on Redis. ");
        for i in 0..40 {
            resume.push_str(&format!("Used Tool{i}X here. "));
        }
        resume.push_str("Again Redis and Redis.");
        let out = terms("", "", "", "", &resume);
        assert_eq!(out.len(), MAX_STT_KEYTERMS);
        assert_eq!(out[0], "Redis");
    }

    #[test]
    fn duplicates_are_case_insensitive_and_name_is_not_repeated() {
        let out = terms("Rayan Rizon", "AWS", "", "We use aws and AWS daily with Rayan.", "");
        assert_eq!(out.iter().filter(|t| t.eq_ignore_ascii_case("aws")).count(), 1, "{out:?}");
        assert_eq!(out.iter().filter(|t| t.as_str() == "Rayan").count(), 1, "{out:?}");
    }

    #[test]
    fn unsafe_characters_are_stripped_from_name_and_company() {
        let out = terms("Ana <script>", "Acme, Inc. \"quoted\"", "", "", "");
        assert_eq!(out[0], "Ana");
        assert!(out.iter().all(|t| !t.contains('<') && !t.contains('"') && !t.contains(',')), "{out:?}");
    }

    #[test]
    fn non_latin_names_are_kept() {
        let out = terms("রায়ান রিজন", "", "", "", "");
        assert_eq!(out.len(), 2, "{out:?}");
    }

    #[test]
    fn overlong_terms_are_dropped() {
        let long = "A".repeat(41);
        assert!(terms("", &long, "", "", "").is_empty());
    }
}

#[cfg(test)]
mod realistic_profile {
    use super::*;

    #[test]
    fn realistic_profile_prints() {
        let resume = "RAYAN RIZON\nSoftware Engineer | Dhaka, Bangladesh | r@example.com\n\nEXPERIENCE\n\
Senior Backend Engineer, bKash Limited (Jan 2021 – Present)\n\
• Led migration of payment ledger from MySQL to PostgreSQL, cutting p99 latency by 40%.\n\
• Built event pipeline on Kafka and Redis; deployed with Kubernetes on AWS (EKS, S3, Lambda).\n\
• Mentored 4 engineers; introduced gRPC and OpenTelemetry tracing.\n\
Software Engineer, Pathao (2018 – 2020)\n\
• Wrote Go and TypeScript services; built React dashboards with GraphQL.\n\
EDUCATION\nBSc in Computer Science, BUET, 2018\nSKILLS\nGo, Python, TypeScript, PostgreSQL, Redis, Kafka, Docker, Terraform";
        let jd = "Stripe is hiring a Backend Engineer for the Payments team. You will design APIs in Ruby and Java, \
work with Kafka and Spark, and own reliability on AWS. Experience with PostgreSQL and Sorbet is a plus.";
        let out = stt_keyterms("Rayan Rizon".into(), "Stripe".into(), "Backend Engineer".into(), jd.into(), resume.into());
        assert_eq!(&out[..3], &["Rayan".to_string(), "Rayan Rizon".to_string(), "Stripe".to_string()]);
        for want in ["PostgreSQL", "Kafka", "AWS", "Redis"] {
            assert!(out.iter().any(|t| t == want), "missing {want}: {out:?}");
        }
        for bad in ["EXPERIENCE", "EDUCATION", "SKILLS", "Senior", "Present", "Jan", "Wrote", "Mentored", "Backend", "Limited"] {
            assert!(!out.iter().any(|t| t == bad), "{bad} leaked: {out:?}");
        }
    }
}
