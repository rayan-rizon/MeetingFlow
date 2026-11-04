//! Exact currency arithmetic, with both operands visible in the answer and
//! independently supplied in context. Other inferred figures remain ungrounded.
use once_cell::sync::Lazy;
use regex::Regex;

static MONEY: Lazy<Regex> = Lazy::new(|| {
    Regex::new(
    r"(?i)([$£€₹৳])\s?(\d[\d,]*(?:\.\d+)?)\s*(million\b|billion\b|thousand\b|bn\b|k\b|m\b|b\b)?"
).unwrap()
});

struct Amount<'a> {
    raw: &'a str,
    currency: &'a str,
    cents: i64,
}
fn amounts(text: &str) -> Vec<Amount<'_>> {
    MONEY
        .captures_iter(text)
        .filter_map(|capture| {
            let scale = match capture.get(3).map(|s| s.as_str().to_lowercase()).as_deref() {
                Some("k" | "thousand") => 1_000.0,
                Some("m" | "million") => 1_000_000.0,
                Some("b" | "bn" | "billion") => 1_000_000_000.0,
                _ => 1.0,
            };
            let value = capture[2].replace(',', "").parse::<f64>().ok()? * scale * 100.0;
            if !value.is_finite() || value > i64::MAX as f64 {
                return None;
            }
            Some(Amount {
                raw: capture.get(0)?.as_str().trim(),
                currency: capture.get(1)?.as_str(),
                cents: value.round() as i64,
            })
        })
        .take(40)
        .collect()
}

pub fn grounded_currency_calculations(answer: &str, context: &str) -> Vec<String> {
    let known = amounts(context);
    let mentioned = amounts(answer);
    let operands: Vec<_> = mentioned
        .iter()
        .filter(|a| known.iter().any(|b| same(a, b)))
        .collect();
    let words: Vec<_> = answer
        .split(|c: char| !c.is_alphabetic())
        .map(str::to_lowercase)
        .collect();
    let subtract = words.iter().any(|s| {
        matches!(
            s.as_str(),
            "under" | "over" | "difference" | "less" | "remaining"
        )
    });
    let add = words
        .iter()
        .any(|s| matches!(s.as_str(), "sum" | "total" | "combined"));
    mentioned
        .iter()
        .filter(|target| {
            operands.iter().enumerate().any(|(i, a)| {
                operands.iter().skip(i + 1).any(|b| {
                    if a.currency != target.currency || b.currency != target.currency {
                        return false;
                    }
                    let difference = a.cents.abs_diff(b.cents);
                    let sum = a.cents.checked_add(b.cents);
                    (subtract && difference == target.cents as u64)
                        || (add && sum == Some(target.cents))
                })
            })
        })
        .map(|a| a.raw.to_string())
        .collect()
}
fn same(a: &Amount<'_>, b: &Amount<'_>) -> bool {
    a.currency == b.currency && a.cents == b.cents
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn neither_missing_operands_nor_a_currency_conversion_can_ground_a_result() {
        let context = "Spend $184,000; budget $200,000.";
        assert_eq!(
            grounded_currency_calculations("$184,000 was $16,000 under $200,000.", context),
            ["$16,000"]
        );
        assert!(grounded_currency_calculations("We saved $16,000.", context).is_empty());
        assert!(
            grounded_currency_calculations("$184,000 was £16,000 under $200,000.", context)
                .is_empty()
        );
        assert!(
            grounded_currency_calculations("$184,000 was $15,000 under $200,000.", context)
                .is_empty()
        );
    }
}
