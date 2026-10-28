//! Meeting auto-detection — "Zoom just started; start Meeting Flow?"
//!
//! The platforms collect cheap, permission-free signals (which processes are
//! running, which ones hold the microphone, and window titles when the OS
//! already lets the app read them). This module decides whether those signals
//! amount to a call, and [`MeetingPromptPolicy`] decides whether to *ask*.
//!
//! The bias is towards silence. A prompt that appears when no call is happening
//! teaches the user to ignore it, so a prompt needs a meeting app *and* live
//! microphone use (or a title only a call window has), held for a few seconds.
//! A browser that is merely open on meet.google.com is not a call; a browser
//! holding the microphone with a Meet window title is.

use std::sync::Mutex;

/// The call service the user is in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum MeetingPlatform {
    Zoom,
    MicrosoftTeams,
    Webex,
    GoogleMeet,
    Slack,
}

/// Where the call runs: its own app or a browser tab.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, uniffi::Enum)]
pub enum MeetingSurface {
    DesktopApp,
    Browser,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash, uniffi::Enum)]
pub enum DetectionConfidence {
    /// The app is open but nothing says a call is live. Never prompts.
    Low,
    /// A call window or a call-only helper process, without microphone proof.
    Medium,
    /// A meeting app (or a browser on a meeting page) is using the microphone.
    High,
}

/// A window the platform could see. `owner` is the process/bundle identifier
/// or executable name; `title` may be empty when the OS withholds it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ObservedWindow {
    pub owner: String,
    pub title: String,
}

/// One sample of what the machine is doing. Identifiers are matched without
/// regard to case, and may be macOS bundle IDs or Windows executable names.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct MeetingSignals {
    /// Processes currently capturing from a microphone, excluding Meeting Flow.
    pub mic_processes: Vec<String>,
    /// Processes that are running.
    pub running_processes: Vec<String>,
    /// Visible windows the OS let us read.
    pub windows: Vec<ObservedWindow>,
    /// Some process is using the microphone, when the platform cannot say which.
    pub mic_in_use: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct DetectedMeeting {
    pub platform: MeetingPlatform,
    pub surface: MeetingSurface,
    pub confidence: DetectionConfidence,
    /// Short, user-facing name: "Zoom", "Google Meet".
    pub display_name: String,
    /// Which signal decided it, for logs.
    pub evidence: String,
}

struct AppIdentity {
    platform: MeetingPlatform,
    /// Lowercased bundle IDs (macOS) and executable names (Windows).
    ids: &'static [&'static str],
    /// Helper processes that only exist while a call is live.
    call_helpers: &'static [&'static str],
    /// Lowercased title fragments only a call window carries.
    call_titles: &'static [&'static str],
}

const DESKTOP_APPS: &[AppIdentity] = &[
    AppIdentity {
        platform: MeetingPlatform::Zoom,
        ids: &["us.zoom.xos", "zoom.us", "zoom.exe", "zoom"],
        // Zoom launches CptHost (screen share / meeting host) only inside a meeting.
        call_helpers: &["cpthost", "cpthost.exe", "us.zoom.cpthost", "aomhost", "aomhost.exe"],
        call_titles: &["zoom meeting", "zoom webinar", "zoom workplace - meeting"],
    },
    AppIdentity {
        platform: MeetingPlatform::MicrosoftTeams,
        ids: &[
            "com.microsoft.teams2",
            "com.microsoft.teams",
            "ms-teams.exe",
            "ms-teams",
            "teams.exe",
            "msteams",
        ],
        call_helpers: &[],
        call_titles: &["meeting in ", "| microsoft teams call", "call with ", "meeting compact view"],
    },
    AppIdentity {
        platform: MeetingPlatform::Webex,
        ids: &[
            "cisco-systems.spark",
            "com.webex.meetingmanager",
            "webex.exe",
            "ciscocollabhost.exe",
            "atmgr.exe",
            "webexmta.exe",
        ],
        call_helpers: &["atmgr.exe", "com.webex.meetingmanager"],
        call_titles: &["webex meeting", "meeting controls"],
    },
    AppIdentity {
        platform: MeetingPlatform::Slack,
        ids: &["com.tinyspeck.slackmacgap", "slack.exe"],
        call_helpers: &[],
        call_titles: &["huddle"],
    },
];

const BROWSERS: &[&str] = &[
    "com.google.chrome",
    "com.google.chrome.beta",
    "com.google.chrome.canary",
    "com.apple.safari",
    "org.mozilla.firefox",
    "com.microsoft.edgemac",
    "company.thebrowser.browser",
    "com.brave.browser",
    "com.vivaldi.vivaldi",
    "com.operasoftware.opera",
    "chrome.exe",
    "msedge.exe",
    "firefox.exe",
    "brave.exe",
    "opera.exe",
    "vivaldi.exe",
    "arc.exe",
    "safari",
    "google chrome",
    "firefox",
    "microsoft edge",
    "arc",
];

/// Browser tab titles that belong to a call page, never a landing page.
/// Meet's in-call tab is "Meet - abc-defg-hij"; its lobby is just "Meet".
fn browser_call_platform(title: &str) -> Option<MeetingPlatform> {
    let t = title.to_lowercase();
    let meet_code = t
        .split(|c: char| !(c.is_ascii_lowercase() || c == '-'))
        .any(is_meet_code);
    if t.starts_with("meet - ") || t.contains("meet.google.com/") || meet_code && t.contains("meet") {
        return Some(MeetingPlatform::GoogleMeet);
    }
    if t.contains("zoom meeting") || t.contains("zoom.us/wc/") || t.contains("zoom.us/j/") {
        return Some(MeetingPlatform::Zoom);
    }
    if (t.contains("microsoft teams") || t.contains("teams.microsoft.com")) && (t.contains("meeting") || t.contains("call")) {
        return Some(MeetingPlatform::MicrosoftTeams);
    }
    if t.contains("webex") && t.contains("meeting") {
        return Some(MeetingPlatform::Webex);
    }
    None
}

/// Meet codes are three dash-separated lowercase groups: abc-defg-hij.
fn is_meet_code(token: &str) -> bool {
    let parts: Vec<&str> = token.split('-').collect();
    parts.len() == 3
        && parts[0].len() == 3
        && parts[1].len() == 4
        && parts[2].len() == 3
        && parts.iter().all(|p| p.chars().all(|c| c.is_ascii_lowercase()))
}

fn normalize(id: &str) -> String {
    id.trim().to_lowercase()
}

fn matches_any(id: &str, candidates: &[&str]) -> bool {
    let id = normalize(id);
    // Windows reports full paths for unpackaged apps; compare the file name.
    let tail = id.rsplit(['\\', '/']).next().unwrap_or(&id).to_string();
    candidates.iter().any(|c| id == *c || tail == *c)
}

fn display_name(platform: MeetingPlatform) -> &'static str {
    match platform {
        MeetingPlatform::Zoom => "Zoom",
        MeetingPlatform::MicrosoftTeams => "Microsoft Teams",
        MeetingPlatform::Webex => "Webex",
        MeetingPlatform::GoogleMeet => "Google Meet",
        MeetingPlatform::Slack => "Slack huddle",
    }
}

fn detected(
    platform: MeetingPlatform,
    surface: MeetingSurface,
    confidence: DetectionConfidence,
    evidence: &str,
) -> DetectedMeeting {
    DetectedMeeting {
        platform,
        surface,
        confidence,
        display_name: display_name(platform).to_string(),
        evidence: evidence.to_string(),
    }
}

/// The strongest call the signals support, or `None`.
#[uniffi::export]
pub fn classify_meeting_signals(signals: MeetingSignals) -> Option<DetectedMeeting> {
    let mut best: Option<DetectedMeeting> = None;
    let mut consider = |candidate: DetectedMeeting| {
        if best.as_ref().map_or(true, |b| candidate.confidence > b.confidence) {
            best = Some(candidate);
        }
    };

    for app in DESKTOP_APPS {
        let on_mic = signals.mic_processes.iter().any(|p| matches_any(p, app.ids));
        let running = on_mic || signals.running_processes.iter().any(|p| matches_any(p, app.ids));
        let helper = signals
            .running_processes
            .iter()
            .chain(signals.mic_processes.iter())
            .any(|p| matches_any(p, app.call_helpers));
        let call_window = signals.windows.iter().any(|w| {
            matches_any(&w.owner, app.ids) && {
                let title = w.title.to_lowercase();
                app.call_titles.iter().any(|t| title.contains(t))
            }
        });

        if on_mic {
            consider(detected(app.platform, MeetingSurface::DesktopApp, DetectionConfidence::High, "app is using the microphone"));
        } else if (call_window || helper) && signals.mic_in_use {
            consider(detected(app.platform, MeetingSurface::DesktopApp, DetectionConfidence::High, "call window while the microphone is live"));
        } else if call_window || helper {
            consider(detected(app.platform, MeetingSurface::DesktopApp, DetectionConfidence::Medium, "call window"));
        } else if running {
            consider(detected(app.platform, MeetingSurface::DesktopApp, DetectionConfidence::Low, "app is open"));
        }
    }

    let browser_on_mic = signals.mic_processes.iter().any(|p| matches_any(p, BROWSERS));
    for window in &signals.windows {
        if !matches_any(&window.owner, BROWSERS) {
            continue;
        }
        let Some(platform) = browser_call_platform(&window.title) else { continue };
        // A browser on a call page counts only once it holds the microphone;
        // a tab left open after the call is not a meeting. When the OS cannot
        // name the process, any live microphone use is the best available proof.
        let mic_proof = browser_on_mic || (signals.mic_processes.is_empty() && signals.mic_in_use);
        let confidence = if mic_proof { DetectionConfidence::High } else { DetectionConfidence::Medium };
        consider(detected(platform, MeetingSurface::Browser, confidence, "call tab in the browser"));
    }

    best
}

/// What the app should do with the "Start Meeting Flow?" prompt right now.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum MeetingPromptDecision {
    /// Leave things as they are.
    Keep,
    /// Show the prompt for this meeting.
    Show { meeting: DetectedMeeting },
    /// Take the prompt down (the call ended, the user started, or it timed out).
    Hide,
}

/// Tunables, exposed so tests and platforms agree on the numbers.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct MeetingPromptTiming {
    /// A detection must hold this long before the prompt appears.
    pub settle_ms: u64,
    /// The prompt goes away on its own after this long.
    pub visible_ms: u64,
    /// A call must be gone this long before the next one counts as new.
    pub call_gap_ms: u64,
}

impl Default for MeetingPromptTiming {
    fn default() -> Self {
        Self { settle_ms: 4_000, visible_ms: 30_000, call_gap_ms: 90_000 }
    }
}

#[uniffi::export]
pub fn default_meeting_prompt_timing() -> MeetingPromptTiming {
    MeetingPromptTiming::default()
}

#[derive(Default)]
struct PromptState {
    /// The call being tracked, and when it was first seen in this run.
    current: Option<(MeetingPlatform, u64)>,
    last_seen_ms: u64,
    /// The prompt has been answered or shown for this call; never ask twice.
    asked: bool,
    shown_at_ms: Option<u64>,
}

/// Decides when to ask. One prompt per call: answering it, ignoring it until it
/// times out, or starting Meeting Flow some other way all count as the answer
/// until the call has been gone for `call_gap_ms`.
#[derive(uniffi::Object)]
pub struct MeetingPromptPolicy {
    timing: MeetingPromptTiming,
    state: Mutex<PromptState>,
}

#[uniffi::export]
impl MeetingPromptPolicy {
    #[uniffi::constructor]
    pub fn new(timing: MeetingPromptTiming) -> Self {
        Self { timing, state: Mutex::new(PromptState::default()) }
    }

    /// Feed one sample. `meeting_flow_active` is true while a Meeting Flow
    /// session is running; `enabled` is the user's setting.
    pub fn observe(
        &self,
        detection: Option<DetectedMeeting>,
        now_ms: u64,
        meeting_flow_active: bool,
        enabled: bool,
    ) -> MeetingPromptDecision {
        let mut s = self.state.lock().expect("prompt policy lock");
        let showing = s.shown_at_ms.is_some();
        let call = detection.filter(|d| d.confidence == DetectionConfidence::High);

        match &call {
            Some(d) => {
                let same_call = s.current.is_some_and(|(p, _)| p == d.platform)
                    || now_ms.saturating_sub(s.last_seen_ms) < self.timing.call_gap_ms && s.current.is_some();
                if !same_call {
                    *s = PromptState { current: Some((d.platform, now_ms)), ..PromptState::default() };
                }
                s.last_seen_ms = now_ms;
            }
            None => {
                if s.current.is_some() && now_ms.saturating_sub(s.last_seen_ms) >= self.timing.call_gap_ms {
                    *s = PromptState::default();
                }
            }
        }

        if meeting_flow_active || !enabled {
            // Starting by any route answers the prompt for this call.
            if s.current.is_some() {
                s.asked = true;
            }
            s.shown_at_ms = None;
            return if showing { MeetingPromptDecision::Hide } else { MeetingPromptDecision::Keep };
        }

        if let Some(shown) = s.shown_at_ms {
            let timed_out = now_ms.saturating_sub(shown) >= self.timing.visible_ms;
            if call.is_none() || timed_out {
                s.shown_at_ms = None;
                return MeetingPromptDecision::Hide;
            }
            return MeetingPromptDecision::Keep;
        }

        let Some(d) = call else { return MeetingPromptDecision::Keep };
        let Some((_, since)) = s.current else { return MeetingPromptDecision::Keep };
        if s.asked || now_ms.saturating_sub(since) < self.timing.settle_ms {
            return MeetingPromptDecision::Keep;
        }
        s.asked = true;
        s.shown_at_ms = Some(now_ms);
        MeetingPromptDecision::Show { meeting: d }
    }

    /// The user answered (Start or Not now). The call will not prompt again.
    pub fn answered(&self) {
        let mut s = self.state.lock().expect("prompt policy lock");
        s.asked = true;
        s.shown_at_ms = None;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn signals(mic: &[&str], running: &[&str], windows: &[(&str, &str)], mic_in_use: bool) -> MeetingSignals {
        MeetingSignals {
            mic_processes: mic.iter().map(|s| s.to_string()).collect(),
            running_processes: running.iter().map(|s| s.to_string()).collect(),
            windows: windows
                .iter()
                .map(|(o, t)| ObservedWindow { owner: o.to_string(), title: t.to_string() })
                .collect(),
            mic_in_use,
        }
    }

    #[test]
    fn zoom_on_the_microphone_is_a_call() {
        let d = classify_meeting_signals(signals(&["us.zoom.xos"], &["us.zoom.xos"], &[], true)).unwrap();
        assert_eq!(d.platform, MeetingPlatform::Zoom);
        assert_eq!(d.confidence, DetectionConfidence::High);
        assert_eq!(d.surface, MeetingSurface::DesktopApp);
    }

    #[test]
    fn an_open_app_without_a_call_never_reaches_high() {
        let d = classify_meeting_signals(signals(&[], &["us.zoom.xos", "com.microsoft.teams2"], &[], false)).unwrap();
        assert_eq!(d.confidence, DetectionConfidence::Low);
    }

    #[test]
    fn windows_paths_and_exe_names_match() {
        let d = classify_meeting_signals(signals(
            &[r"C:\Users\a\AppData\Roaming\Zoom\bin\Zoom.exe"],
            &[],
            &[],
            true,
        ))
        .unwrap();
        assert_eq!(d.platform, MeetingPlatform::Zoom);
        assert_eq!(d.confidence, DetectionConfidence::High);
    }

    #[test]
    fn zoom_call_helper_with_live_mic_is_high() {
        let d = classify_meeting_signals(signals(&[], &["zoom.exe", "CptHost.exe"], &[], true)).unwrap();
        assert_eq!(d.confidence, DetectionConfidence::High);
    }

    #[test]
    fn teams_call_window_without_mic_is_medium() {
        let d = classify_meeting_signals(signals(
            &[],
            &["ms-teams.exe"],
            &[("ms-teams.exe", "Meeting in General | Microsoft Teams")],
            false,
        ))
        .unwrap();
        assert_eq!(d.platform, MeetingPlatform::MicrosoftTeams);
        assert_eq!(d.confidence, DetectionConfidence::Medium);
    }

    #[test]
    fn meet_tab_needs_the_browser_on_the_mic() {
        let tab = [("com.google.Chrome", "Meet - abc-defg-hij - Google Chrome")];
        let quiet = classify_meeting_signals(signals(&[], &["com.google.Chrome"], &tab, false)).unwrap();
        assert_eq!(quiet.confidence, DetectionConfidence::Medium);
        let live = classify_meeting_signals(signals(&["com.google.Chrome"], &[], &tab, true)).unwrap();
        assert_eq!(live.platform, MeetingPlatform::GoogleMeet);
        assert_eq!(live.surface, MeetingSurface::Browser);
        assert_eq!(live.confidence, DetectionConfidence::High);
    }

    #[test]
    fn meet_landing_page_is_not_a_call() {
        let tab = [("chrome.exe", "Google Meet")];
        assert!(classify_meeting_signals(signals(&["chrome.exe"], &[], &tab, true)).is_none());
    }

    #[test]
    fn meet_code_in_title_is_recognised() {
        assert_eq!(browser_call_platform("abc-defg-hij - Meet"), Some(MeetingPlatform::GoogleMeet));
        assert_eq!(browser_call_platform("Inbox (3) - Gmail"), None);
    }

    #[test]
    fn browser_mic_without_call_tab_is_nothing() {
        assert!(classify_meeting_signals(signals(&["com.google.Chrome"], &[], &[("com.google.Chrome", "YouTube")], true)).is_none());
    }

    fn zoom_high() -> Option<DetectedMeeting> {
        Some(detected(MeetingPlatform::Zoom, MeetingSurface::DesktopApp, DetectionConfidence::High, "test"))
    }

    #[test]
    fn prompt_waits_for_the_call_to_settle_then_asks_once() {
        let p = MeetingPromptPolicy::new(MeetingPromptTiming::default());
        assert_eq!(p.observe(zoom_high(), 0, false, true), MeetingPromptDecision::Keep);
        assert_eq!(p.observe(zoom_high(), 2_000, false, true), MeetingPromptDecision::Keep);
        assert!(matches!(p.observe(zoom_high(), 4_000, false, true), MeetingPromptDecision::Show { .. }));
        assert_eq!(p.observe(zoom_high(), 6_000, false, true), MeetingPromptDecision::Keep);
        p.answered();
        assert_eq!(p.observe(zoom_high(), 60_000, false, true), MeetingPromptDecision::Keep);
    }

    #[test]
    fn prompt_times_out_and_does_not_return_for_the_same_call() {
        let p = MeetingPromptPolicy::new(MeetingPromptTiming::default());
        p.observe(zoom_high(), 0, false, true);
        assert!(matches!(p.observe(zoom_high(), 5_000, false, true), MeetingPromptDecision::Show { .. }));
        assert_eq!(p.observe(zoom_high(), 35_000, false, true), MeetingPromptDecision::Hide);
        assert_eq!(p.observe(zoom_high(), 40_000, false, true), MeetingPromptDecision::Keep);
    }

    #[test]
    fn prompt_hides_when_the_call_ends_or_the_user_starts() {
        let p = MeetingPromptPolicy::new(MeetingPromptTiming::default());
        p.observe(zoom_high(), 0, false, true);
        assert!(matches!(p.observe(zoom_high(), 5_000, false, true), MeetingPromptDecision::Show { .. }));
        assert_eq!(p.observe(zoom_high(), 6_000, true, true), MeetingPromptDecision::Hide);

        let q = MeetingPromptPolicy::new(MeetingPromptTiming::default());
        q.observe(zoom_high(), 0, false, true);
        q.observe(zoom_high(), 5_000, false, true);
        assert_eq!(q.observe(None, 7_000, false, true), MeetingPromptDecision::Hide);
    }

    #[test]
    fn a_new_call_after_the_gap_prompts_again() {
        let p = MeetingPromptPolicy::new(MeetingPromptTiming::default());
        p.observe(zoom_high(), 0, false, true);
        p.observe(zoom_high(), 5_000, false, true);
        p.answered();
        p.observe(None, 10_000, false, true);
        p.observe(None, 200_000, false, true);
        p.observe(zoom_high(), 200_000, false, true);
        assert!(matches!(p.observe(zoom_high(), 205_000, false, true), MeetingPromptDecision::Show { .. }));
    }

    #[test]
    fn already_running_or_disabled_never_prompts() {
        let p = MeetingPromptPolicy::new(MeetingPromptTiming::default());
        for t in [0, 5_000, 10_000] {
            assert_eq!(p.observe(zoom_high(), t, true, true), MeetingPromptDecision::Keep);
        }
        let q = MeetingPromptPolicy::new(MeetingPromptTiming::default());
        for t in [0, 5_000, 10_000] {
            assert_eq!(q.observe(zoom_high(), t, false, false), MeetingPromptDecision::Keep);
        }
    }

    #[test]
    fn medium_confidence_never_prompts() {
        let p = MeetingPromptPolicy::new(MeetingPromptTiming::default());
        let medium = Some(detected(MeetingPlatform::Zoom, MeetingSurface::DesktopApp, DetectionConfidence::Medium, "t"));
        for t in [0, 5_000, 10_000] {
            assert_eq!(p.observe(medium.clone(), t, false, true), MeetingPromptDecision::Keep);
        }
    }
}
