//! Meeting-type normalization — collapses the many human-readable meeting-type
//! labels (macOS picker labels, legacy WinUI labels, onboarding values) to a
//! small set of canonical policy keys, and parses labels into the rich
//! [`MeetingType`] enum.
//!
//! Port of the Windows-only `MeetingTypeNormalizer.cs`. Canonical keys mirror
//! the macOS `MeetingType` enum cases: interview, meeting, clientcall,
//! presentation, casual, brainstorming, unknown.

use crate::models::MeetingType;

/// Canonical policy key for a free-form meeting-type label.
#[uniffi::export]
pub fn normalize_meeting_type(meeting_type: String) -> String {
    let raw = meeting_type.trim().to_lowercase();

    let key = match raw.as_str() {
        "interview" => "interview",

        // macOS .meeting (Business Meeting) absorbs internal working sessions.
        "business meeting" | "team sync / standup" | "1:1 meeting" | "one on one" | "1:1"
        | "project planning" | "meeting" => "meeting",

        // macOS .clientCall (Client / Support Call) absorbs sales + support.
        "client / support call" | "client/support call" | "sales / client meeting"
        | "customer support / success" | "client call" | "client" | "clientcall"
        | "sales_call" | "salescall" | "customer_support" | "customersupport" => "clientcall",

        // macOS .presentation (Presentation / Workshop) absorbs training.
        "presentation / workshop" | "presentation/workshop" | "presentation/speech"
        | "presentation / speech" | "training / workshop" | "training" | "presentation" => {
            "presentation"
        }

        // macOS .casual (Casual Conversation) absorbs networking.
        "casual conversation" | "networking event" | "networking" | "casual" => "casual",

        "brainstorming / ideation" | "brainstorming" => "brainstorming",

        _ => "unknown",
    };
    key.to_string()
}

/// Parse a free-form label into the rich [`MeetingType`] enum, preserving the
/// specific variant where the label identifies one (e.g. "Team Sync / Standup"
/// → `TeamSync`, not just the "meeting" bucket).
#[uniffi::export]
pub fn parse_meeting_type_label(label: String) -> MeetingType {
    let raw = label.trim().to_lowercase();
    match raw.as_str() {
        "interview" => MeetingType::Interview,
        "business meeting" | "meeting" => MeetingType::BusinessMeeting,
        "team sync / standup" => MeetingType::TeamSync,
        "1:1 meeting" | "one on one" | "1:1" => MeetingType::OneOnOne,
        "project planning" => MeetingType::ProjectPlanning,
        "sales / client meeting" | "client / support call" | "client/support call"
        | "client call" | "client" | "clientcall" | "sales_call" | "salescall" => {
            MeetingType::SalesCall
        }
        "customer support / success" | "customer_support" | "customersupport" => {
            MeetingType::CustomerSupport
        }
        "presentation / workshop" | "presentation/workshop" | "presentation/speech"
        | "presentation / speech" | "presentation" => MeetingType::Presentation,
        "training / workshop" | "training" => MeetingType::Training,
        "casual conversation" | "casual" => MeetingType::Casual,
        "networking event" | "networking" => MeetingType::Networking,
        "brainstorming / ideation" | "brainstorming" => MeetingType::Brainstorming,
        _ => MeetingType::Unknown,
    }
}

/// True when the label resolves to the client/support-call context.
#[uniffi::export]
pub fn is_client_call_meeting(meeting_type: String) -> bool {
    normalize_meeting_type(meeting_type) == "clientcall"
}

/// True when the label resolves to a job interview.
#[uniffi::export]
pub fn is_interview_meeting(meeting_type: String) -> bool {
    normalize_meeting_type(meeting_type) == "interview"
}

#[cfg(test)]
mod tests {
    use super::*;

    fn key(label: &str) -> String {
        normalize_meeting_type(label.to_string())
    }

    #[test]
    fn buckets_match_windows_normalizer() {
        assert_eq!(key("Interview"), "interview");
        assert_eq!(key("Business Meeting"), "meeting");
        assert_eq!(key("Team Sync / Standup"), "meeting");
        assert_eq!(key("1:1 Meeting"), "meeting");
        assert_eq!(key("Project Planning"), "meeting");
        assert_eq!(key("Sales / Client Meeting"), "clientcall");
        assert_eq!(key("Customer Support / Success"), "clientcall");
        assert_eq!(key("Presentation/Speech"), "presentation");
        assert_eq!(key("Training / Workshop"), "presentation");
        assert_eq!(key("Casual Conversation"), "casual");
        assert_eq!(key("Networking Event"), "casual");
        assert_eq!(key("Brainstorming / Ideation"), "brainstorming");
        assert_eq!(key("General"), "unknown");
        assert_eq!(key(""), "unknown");
        assert_eq!(key("something new"), "unknown");
    }

    #[test]
    fn labels_parse_to_rich_enum() {
        assert_eq!(parse_meeting_type_label("Team Sync / Standup".to_string()), MeetingType::TeamSync);
        assert_eq!(parse_meeting_type_label("Networking Event".to_string()), MeetingType::Networking);
        assert_eq!(parse_meeting_type_label("Training / Workshop".to_string()), MeetingType::Training);
        assert_eq!(parse_meeting_type_label("Customer Support / Success".to_string()), MeetingType::CustomerSupport);
        assert_eq!(parse_meeting_type_label("whatever".to_string()), MeetingType::Unknown);
    }

    #[test]
    fn helper_predicates() {
        assert!(is_client_call_meeting("Sales / Client Meeting".to_string()));
        assert!(is_interview_meeting("interview".to_string()));
        assert!(!is_client_call_meeting("Business Meeting".to_string()));
    }
}
