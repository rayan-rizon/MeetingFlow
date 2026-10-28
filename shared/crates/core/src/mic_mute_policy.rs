//! Mute-aware microphone — stop paying for the user's lane while they are muted.
//!
//! Speech-to-text is most of the cost of an assisted minute, and the microphone
//! lane is half of it. When the user is muted in the call app, nothing they say
//! reaches the meeting, so transcribing it buys nothing.
//!
//! Detection is only as good as what the call app exposes: a control whose
//! accessible name is "Unmute" while muted and "Mute" while live. The platforms
//! read those names (Accessibility on macOS, UI Automation on Windows) and this
//! module interprets them. Every rule fails open: anything ambiguous, stale or
//! conflicting means "keep transcribing". Pausing wrongly loses the user's own
//! words; failing to pause only costs what it always cost.

use std::sync::Mutex;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum CallMuteState {
    Muted,
    Unmuted,
    Unknown,
}

/// Labels that mention muting but are not the user's own microphone toggle.
const NOT_MY_MIC: &[&str] = &[
    "all",
    "everyone",
    "participant",
    "notification",
    "chat",
    "speaker",
    "sound",
    "video",
    "camera",
    "channel",
    "conversation",
    "ask to",
    "request",
    "volume",
    "ringtone",
    "tab",
    "site",
];

/// Interpret one control label. The label names the action the control would
/// take, so "Unmute" means the user is muted right now.
#[uniffi::export]
pub fn classify_mute_control_label(label: String) -> CallMuteState {
    let l = label.trim().to_lowercase();
    if l.is_empty() || l.len() > 80 {
        return CallMuteState::Unknown;
    }
    // Whole words, so "call" never reads as "all".
    let words: Vec<&str> = l.split(|c: char| !c.is_alphanumeric()).filter(|w| !w.is_empty()).collect();
    let excluded = NOT_MY_MIC.iter().any(|x| {
        let parts: Vec<&str> = x.split(' ').collect();
        words.windows(parts.len()).any(|w| w.iter().zip(&parts).all(|(a, b)| a.starts_with(b)))
    });
    if excluded {
        return CallMuteState::Unknown;
    }
    // Google Meet / Teams-web style: "Turn on microphone", "Turn off microphone".
    let mentions_mic = l.contains("microphone") || l.contains(" mic") || l.starts_with("mic");
    if mentions_mic {
        if l.contains("turn on") || l.contains("unmute") || l.contains("is off") || l.contains("is muted") {
            return CallMuteState::Muted;
        }
        if l.contains("turn off") || l.contains("is on") || l.starts_with("mute") {
            return CallMuteState::Unmuted;
        }
    }
    // Zoom ("Unmute audio", "Mute my audio"), Teams ("Unmute (Ctrl+Shift+M)"), Webex ("Unmute").
    let head = l.split(['(', ',', '⌘', '⇧']).next().unwrap_or("").trim();
    let action = head.trim_end_matches(|c: char| !c.is_alphanumeric());
    match action {
        "unmute" | "unmute audio" | "unmute my audio" | "unmute me" | "unmute mic" | "unmute microphone" => {
            CallMuteState::Muted
        }
        "mute" | "mute audio" | "mute my audio" | "mute me" | "mute mic" | "mute microphone" => {
            CallMuteState::Unmuted
        }
        _ => CallMuteState::Unknown,
    }
}

/// Combine every candidate control the platform found. Controls that disagree
/// (a stale toolbar, a second meeting window) make the answer Unknown.
#[uniffi::export]
pub fn resolve_call_mute_state(labels: Vec<String>) -> CallMuteState {
    let mut seen: Option<CallMuteState> = None;
    for label in labels {
        match classify_mute_control_label(label) {
            CallMuteState::Unknown => continue,
            state => match seen {
                None => seen = Some(state),
                Some(prev) if prev != state => return CallMuteState::Unknown,
                _ => {}
            },
        }
    }
    seen.unwrap_or(CallMuteState::Unknown)
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct MicMuteGateTiming {
    /// Muted must be seen continuously for this long before the lane pauses.
    pub confirm_ms: u64,
    /// An observation older than this no longer counts.
    pub stale_ms: u64,
}

impl Default for MicMuteGateTiming {
    fn default() -> Self {
        Self { confirm_ms: 1_500, stale_ms: 4_000 }
    }
}

#[uniffi::export]
pub fn default_mic_mute_gate_timing() -> MicMuteGateTiming {
    MicMuteGateTiming::default()
}

#[derive(Default)]
struct GateState {
    muted_since_ms: Option<u64>,
    last_observed_ms: Option<u64>,
    paused: bool,
}

/// Decides whether the microphone lane should be paused right now.
#[derive(uniffi::Object)]
pub struct MicMuteGate {
    timing: MicMuteGateTiming,
    state: Mutex<GateState>,
}

#[uniffi::export]
impl MicMuteGate {
    #[uniffi::constructor]
    pub fn new(timing: MicMuteGateTiming) -> Self {
        Self { timing, state: Mutex::new(GateState::default()) }
    }

    /// Feed one sample and get whether the microphone lane should be paused.
    ///
    /// - `call_state`: what the call app's mute control says.
    /// - `system_muted`: the OS input device is muted (reliable when true).
    /// - `speaker_lane_running`: the other side of the call is being captured.
    ///   An in-app mute pauses the microphone only then: without a speaker
    ///   lane the microphone is the whole meeting, and a misread would leave
    ///   the transcript empty.
    pub fn observe(
        &self,
        call_state: CallMuteState,
        system_muted: bool,
        speaker_lane_running: bool,
        now_ms: u64,
    ) -> bool {
        let mut s = self.state.lock().expect("mute gate lock");
        s.last_observed_ms = Some(now_ms);
        let muted = system_muted || (call_state == CallMuteState::Muted && speaker_lane_running);
        if !muted {
            // Unmuting resumes at once: the user may already be talking.
            s.muted_since_ms = None;
            s.paused = false;
            return false;
        }
        let since = *s.muted_since_ms.get_or_insert(now_ms);
        // The OS mute is a hardware fact; a call-app label is confirmed first,
        // so a toolbar that flickers while it redraws cannot pause the lane.
        if system_muted || now_ms.saturating_sub(since) >= self.timing.confirm_ms {
            s.paused = true;
        }
        s.paused
    }

    /// Whether the lane is paused at `now_ms`. Stale observations fail open,
    /// so a detector that stops reporting can never leave the lane closed.
    pub fn is_paused(&self, now_ms: u64) -> bool {
        let mut s = self.state.lock().expect("mute gate lock");
        let fresh = s
            .last_observed_ms
            .is_some_and(|t| now_ms.saturating_sub(t) <= self.timing.stale_ms);
        if !fresh {
            s.paused = false;
            s.muted_since_ms = None;
        }
        s.paused
    }

    pub fn reset(&self) {
        *self.state.lock().expect("mute gate lock") = GateState::default();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn c(label: &str) -> CallMuteState {
        classify_mute_control_label(label.to_string())
    }

    #[test]
    fn zoom_labels() {
        assert_eq!(c("Unmute audio"), CallMuteState::Muted);
        assert_eq!(c("Mute audio"), CallMuteState::Unmuted);
        assert_eq!(c("Unmute my audio"), CallMuteState::Muted);
        assert_eq!(c("Mute My Audio"), CallMuteState::Unmuted);
    }

    #[test]
    fn teams_and_webex_labels_with_shortcuts() {
        assert_eq!(c("Unmute (Ctrl+Shift+M)"), CallMuteState::Muted);
        assert_eq!(c("Mute (⌘+Shift+M)"), CallMuteState::Unmuted);
        assert_eq!(c("Unmute"), CallMuteState::Muted);
        assert_eq!(c("Mute mic"), CallMuteState::Unmuted);
    }

    #[test]
    fn meet_style_microphone_labels() {
        assert_eq!(c("Turn on microphone (⌘ + d)"), CallMuteState::Muted);
        assert_eq!(c("Turn off microphone"), CallMuteState::Unmuted);
        assert_eq!(c("Microphone is off"), CallMuteState::Muted);
    }

    #[test]
    fn other_mute_controls_are_unknown() {
        for label in [
            "Mute all",
            "Ask all to unmute",
            "Mute notifications",
            "Mute participants upon entry",
            "Mute speaker",
            "Mute tab",
            "Stop video",
            "Muted",
            "",
            "Mutex",
        ] {
            assert_eq!(c(label), CallMuteState::Unknown, "{label}");
        }
    }

    #[test]
    fn conflicting_controls_are_unknown() {
        assert_eq!(
            resolve_call_mute_state(vec!["Unmute audio".into(), "Mute audio".into()]),
            CallMuteState::Unknown
        );
        assert_eq!(
            resolve_call_mute_state(vec!["Unmute audio".into(), "Mute all".into(), "Unmute".into()]),
            CallMuteState::Muted
        );
        assert_eq!(resolve_call_mute_state(vec![]), CallMuteState::Unknown);
    }

    #[test]
    fn call_mute_needs_confirmation_and_unmute_is_instant() {
        let g = MicMuteGate::new(MicMuteGateTiming::default());
        assert!(!g.observe(CallMuteState::Muted, false, true, 0));
        assert!(!g.observe(CallMuteState::Muted, false, true, 1_000));
        assert!(g.observe(CallMuteState::Muted, false, true, 1_500));
        assert!(!g.observe(CallMuteState::Unmuted, false, true, 2_000));
        // Confirmation starts over after an unmute.
        assert!(!g.observe(CallMuteState::Muted, false, true, 2_500));
    }

    #[test]
    fn unknown_never_pauses() {
        let g = MicMuteGate::new(MicMuteGateTiming::default());
        for t in (0..10_000).step_by(500) {
            assert!(!g.observe(CallMuteState::Unknown, false, true, t));
        }
    }

    #[test]
    fn unknown_after_confirmed_mute_resumes() {
        let g = MicMuteGate::new(MicMuteGateTiming::default());
        g.observe(CallMuteState::Muted, false, true, 0);
        assert!(g.observe(CallMuteState::Muted, false, true, 2_000));
        assert!(!g.observe(CallMuteState::Unknown, false, true, 2_500));
    }

    #[test]
    fn system_mute_pauses_at_once_even_without_speaker_lane() {
        let g = MicMuteGate::new(MicMuteGateTiming::default());
        assert!(g.observe(CallMuteState::Unknown, true, false, 0));
    }

    #[test]
    fn call_mute_without_speaker_lane_keeps_transcribing() {
        let g = MicMuteGate::new(MicMuteGateTiming::default());
        g.observe(CallMuteState::Muted, false, false, 0);
        assert!(!g.observe(CallMuteState::Muted, false, false, 5_000));
    }

    #[test]
    fn stale_observations_fail_open() {
        let g = MicMuteGate::new(MicMuteGateTiming::default());
        g.observe(CallMuteState::Muted, false, true, 0);
        g.observe(CallMuteState::Muted, false, true, 2_000);
        assert!(g.is_paused(3_000));
        assert!(!g.is_paused(7_000));
        assert!(!MicMuteGate::new(MicMuteGateTiming::default()).is_paused(0));
    }
}
