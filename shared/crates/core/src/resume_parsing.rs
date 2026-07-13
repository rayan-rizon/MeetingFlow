//! Resume / profile text parsing — prompt construction and response parsing
//! for the "Smart Profile Fill" feature.
//!
//! Canonical port of the macOS `ResumeParsingService.swift` (richer prompt —
//! includes `companyName`; the C# copy omitted it). The Gemini/proxy HTTP call
//! stays platform-side; both platforms delegate prompt building and response
//! parsing here.

use serde_json::Value;

/// Extracted profile fields. `None` when the field was absent or blank.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ParsedProfileData {
    pub industry: Option<String>,
    pub role: Option<String>,
    pub experience_level: Option<String>,
    pub company_name: Option<String>,
    pub extra_context: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error, thiserror::Error)]
pub enum ResumeParsingError {
    #[error("Please provide some text to parse.")]
    EmptyInput,
    #[error("Could not parse the AI response. Please try again.")]
    InvalidResponseFormat,
    #[error("Could not extract profile details. Please ensure you paste the raw text of your resume or profile, not just a URL.")]
    NoDataExtracted,
}

/// Build the profile-extraction prompt (Swift-canonical wording).
#[uniffi::export]
pub fn build_resume_parsing_prompt(text: String) -> String {
    format!(
        r#"You are an expert HR assistant. Your task is to extract professional profile information from the following text (which may be a resume, a LinkedIn profile copy-paste, or a job description).

IMPORTANT: The text might be messy, poorly formatted, or contain irrelevant UI elements if it was copy-pasted from a website like LinkedIn. Please do your best to read through the noise and extract the following:

Extract the following fields and return ONLY a raw JSON object:
{{
    "industry": "The general industry (e.g., Technology, Healthcare).",
    "role": "The specific job title or role.",
    "experienceLevel": "The level of experience (e.g., Junior, Mid-Level, Senior, Executive).",
    "companyName": "The name of the current or most recent company if mentioned.",
    "extraContext": "A brief, concise summary of 2-3 sentences highlighting the most important skills, tools, or achievements."
}}

If a field is unknown or not present in the text, return null for that field. Do not include failure or refusal messages in the text fields.

Text to parse:
"""
{text}
"""
"#
    )
}

/// Parse the model's JSON response into profile fields.
///
/// Tolerant of markdown fences, leading/trailing prose (brace slicing), and
/// key casing (`experienceLevel` / `ExperienceLevel` / `experience_level`).
#[uniffi::export]
pub fn parse_resume_profile(raw: String) -> Result<ParsedProfileData, ResumeParsingError> {
    if raw.trim().is_empty() {
        return Err(ResumeParsingError::EmptyInput);
    }

    let cleaned = extract_json_object(&raw);
    let value: Value =
        serde_json::from_str(&cleaned).map_err(|_| ResumeParsingError::InvalidResponseFormat)?;

    let parsed = ParsedProfileData {
        industry: string_field(&value, "industry"),
        role: string_field(&value, "role"),
        experience_level: string_field(&value, "experiencelevel"),
        company_name: string_field(&value, "companyname"),
        extra_context: string_field(&value, "extracontext"),
    };

    let all_empty = [
        &parsed.industry,
        &parsed.role,
        &parsed.experience_level,
        &parsed.company_name,
        &parsed.extra_context,
    ]
    .iter()
    .all(|field| field.is_none());

    if all_empty {
        return Err(ResumeParsingError::NoDataExtracted);
    }

    Ok(parsed)
}

/// Strip markdown fences and slice from the first `{` to the last `}`.
fn extract_json_object(raw: &str) -> String {
    let cleaned = raw
        .replace("```json\n", "")
        .replace("```json", "")
        .replace("```\n", "")
        .replace("```", "");
    let cleaned = cleaned.trim();

    match (cleaned.find('{'), cleaned.rfind('}')) {
        (Some(start), Some(end)) if end >= start => cleaned[start..=end].to_string(),
        _ => cleaned.to_string(),
    }
}

/// Case- and separator-insensitive object key lookup ("experienceLevel",
/// "ExperienceLevel", "experience_level" all match "experiencelevel").
/// Blank / null / whitespace-only values become `None`.
fn string_field(value: &Value, normalized_key: &str) -> Option<String> {
    let object = value.as_object()?;
    for (key, field) in object {
        if key.to_lowercase().replace(['_', '-'], "") == normalized_key {
            let text = field.as_str()?.trim();
            if text.is_empty() {
                return None;
            }
            return Some(text.to_string());
        }
    }
    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_clean_json() {
        let parsed = parse_resume_profile(
            r#"{"industry": "Technology", "role": "Software Engineer", "experienceLevel": "Senior", "companyName": "Acme", "extraContext": "Ten years building distributed systems."}"#
                .to_string(),
        )
        .unwrap();
        assert_eq!(parsed.industry.as_deref(), Some("Technology"));
        assert_eq!(parsed.experience_level.as_deref(), Some("Senior"));
        assert_eq!(parsed.company_name.as_deref(), Some("Acme"));
    }

    #[test]
    fn strips_markdown_fences_and_prose() {
        let parsed = parse_resume_profile(
            "Here is the extracted data:\n```json\n{\"role\": \"Designer\", \"industry\": null}\n```\nHope this helps!"
                .to_string(),
        )
        .unwrap();
        assert_eq!(parsed.role.as_deref(), Some("Designer"));
        assert_eq!(parsed.industry, None);
    }

    #[test]
    fn accepts_pascal_and_snake_case_keys() {
        let parsed = parse_resume_profile(
            r#"{"Industry": "Finance", "experience_level": "Mid-Level"}"#.to_string(),
        )
        .unwrap();
        assert_eq!(parsed.industry.as_deref(), Some("Finance"));
        assert_eq!(parsed.experience_level.as_deref(), Some("Mid-Level"));
    }

    #[test]
    fn all_empty_fields_is_no_data_error() {
        let err = parse_resume_profile(
            r#"{"industry": null, "role": "", "experienceLevel": "  "}"#.to_string(),
        )
        .unwrap_err();
        assert_eq!(err, ResumeParsingError::NoDataExtracted);
    }

    #[test]
    fn garbage_is_invalid_format() {
        let err = parse_resume_profile("I could not find any JSON here".to_string()).unwrap_err();
        assert_eq!(err, ResumeParsingError::InvalidResponseFormat);
    }

    #[test]
    fn empty_input_is_rejected() {
        assert_eq!(
            parse_resume_profile("   ".to_string()).unwrap_err(),
            ResumeParsingError::EmptyInput
        );
    }

    #[test]
    fn prompt_embeds_source_text_and_fields() {
        let prompt = build_resume_parsing_prompt("John Doe, staff engineer at Initech".to_string());
        assert!(prompt.contains("John Doe, staff engineer at Initech"));
        assert!(prompt.contains("\"companyName\""));
        assert!(prompt.contains("return ONLY a raw JSON object"));
    }
}
