//! Evidence and extraction validation for every desktop focused control.
use crate::focused_answer::{focused_task_instruction, FocusedAnswerResult};

pub(crate) fn validate(result: &FocusedAnswerResult) -> bool {
    let text = result.text.trim();
    let plan = &result.plan;
    let usable = focused_response_is_usable(text.into());
    let known_task = !focused_task_instruction(plan.task.clone()).is_empty();
    if !usable || !known_task {
        return false;
    }
    if crate::focused_answer::wrong_script(result) {
        return false;
    }
    if !plan.has_image && has_text_fact_conflict(result) {
        return false;
    }
    match plan.task.as_str() {
        "decision" => sourced_extraction(text, &plan.human_sources, false),
        "action" => sourced_extraction(text, &plan.human_sources, true),
        _ => true,
    }
}

fn sourced_extraction(text: &str, sources: &[String], action: bool) -> bool {
    let absent = if action {
        "No action captured"
    } else {
        "No decision captured"
    };
    if text.trim_end_matches('.').eq_ignore_ascii_case(absent) {
        return true;
    }
    let labels: &[&str] = if action {
        &["Action:", "Owner:", "Due:", "Evidence:"]
    } else {
        &["Decision:", "Evidence:"]
    };
    let Some(fields) = extraction_fields(text, labels) else {
        return false;
    };
    let quote = fields.last().unwrap().trim_matches('"');
    if quote.is_empty() {
        return false;
    }
    // The prompt closes the current speech with "." when the transcript had no
    // end mark, so a verbatim copy may carry a stop the stored source lacks.
    let unstopped = quote.trim_end_matches(crate::response_quality::is_sentence_terminator);
    let sourced = sources
        .iter()
        .any(|source| source.contains(quote) || (!unstopped.is_empty() && source.contains(unstopped)));
    let attribution = !action || attributed_fields(&fields, quote);
    sourced && attribution
}

fn extraction_fields<'a>(text: &'a str, labels: &[&str]) -> Option<Vec<&'a str>> {
    let lines: Vec<_> = text
        .lines()
        .filter(|line| !line.trim().is_empty())
        .collect();
    if lines.len() != labels.len() {
        return None;
    }
    lines
        .iter()
        .zip(labels)
        .map(|(line, label)| line.strip_prefix(label).map(str::trim))
        .collect()
}

fn attributed_fields(fields: &[&str], quote: &str) -> bool {
    [(fields[1], "Not assigned"), (fields[2], "Not specified")]
        .iter()
        .all(|(value, absent)| {
            let specified = !value.is_empty();
            let supported = *value == *absent || quote.contains(value);
            specified && supported
        })
}

fn has_text_fact_conflict(result: &FocusedAnswerResult) -> bool {
    let plan = &result.plan;
    let personal = crate::response_quality::answer_has_fact_conflict(
        crate::response_quality::AnswerFactInput {
            text: result.text.clone(),
            question: result.question.clone(),
            profile: result.profile.clone(),
            meeting_text: plan.fact_context.clone(),
        },
    );
    // A figure must come from the facts the model was given. A result is about
    // the user's own work too, so a stronger-result figure must be supplied.
    let figure_checked = matches!(
        plan.task.as_str(),
        "recap" | "decision" | "action" | "handleobjection" | "nextstep" | "strongerresult"
    );
    let profile = &result.profile;
    let supplied = [plan.fact_context.as_str(), &profile.resume_text, &profile.extra_context, &profile.job_description].join("\n");
    let invented_figure = !crate::response_quality::ungrounded_figures(result.text.clone(), supplied).is_empty();
    let extractive = figure_checked;
    personal || (extractive && invented_figure)
}

/// One completeness check for native delivery, including image answers.
#[uniffi::export]
pub fn focused_response_is_usable(text: String) -> bool {
    let text = text.trim();
    !text.is_empty()
        && !crate::response_text_processor::is_invalid_generated_output(text.into())
        && !crate::response_quality::quality_has_unbalanced_delimiters(text.into())
        && !crate::response_quality::quality_is_likely_cut_off(text.into(), 4, false, false, false)
}
