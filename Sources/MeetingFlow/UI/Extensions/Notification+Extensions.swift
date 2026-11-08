import Carbon.HIToolbox
import Foundation

extension Notification.Name {
    /// Settings › Panel Width changed `overlayWidth`; the overlay re-fits.
    static let overlayWidthSettingChanged = Notification.Name("overlayWidthSettingChanged")

    /// Post this notification with a string object (matching SettingsTab rawValue) to switch tabs in the settings window.
    static let settingsTabChange = Notification.Name("settingsTabChange")
    
    /// Notification to toggle the transcript overlay visibility.
    static let toggleTranscript = Notification.Name("toggleTranscript")
    /// Notification to show the transcript overlay.
    static let showTranscript = Notification.Name("showTranscript")
    /// The overlay shortcut was pressed while setup is still open. The Ready
    /// screen answers it with its own preview.
    static let onboardingShortcutPressed = Notification.Name("onboardingShortcutPressed")
    /// Notification to hide the transcript overlay.
    static let hideTranscript = Notification.Name("hideTranscript")
    /// Request a new session — intercepted by OverlayView so the undo toast can appear.
    static let newSessionRequested = Notification.Name("newSessionRequested")
    /// Code panel visibility toggled — object is a Bool indicating shown/hidden.
    static let codePanelToggled = Notification.Name("codePanelToggled")
    /// Posted after a successful Stripe checkout to trigger a success banner in SubscriptionView.
    static let subscriptionUpgraded = Notification.Name("subscriptionUpgraded")
    /// Control bar minimized/expanded — object is a Bool (true = minimized).
    static let controlBarMinimized = Notification.Name("controlBarMinimized")
    /// Posted by `UnifiedView` when a banner appears above the control bar —
    /// object is a Bool (true = a banner is showing). The panel is a fixed size,
    /// so it has to make room for the banner or the control bar gets clipped.
    static let overlayBannerVisibilityChanged = Notification.Name("overlayBannerVisibilityChanged")
    /// Step through earlier answers — object is an Int (-1 = older, +1 = newer).
    static let answerBrowseRequested = Notification.Name("answerBrowseRequested")
    #if DEBUG
    /// `meetingflow://debug/live-more`: opens the live bar's "···" for screenshots.
    static let debugOpenLiveMore = Notification.Name("debugOpenLiveMore")
    #endif
    /// ⌥⌘J / ⌥⌘K: page the answer — object is an Int (+1 = down, -1 = up).
    static let answerScrollRequested = Notification.Name("answerScrollRequested")
    /// Put the cursor in the overlay's "steer or ask" note field.
    static let answerNoteFocusRequested = Notification.Name("answerNoteFocusRequested")
    #if DEBUG
    /// `meetingflow://debug/calendar-sheet`: open the Calendars sheet.
    static let debugOpenCalendarSources = Notification.Name("debugOpenCalendarSources")
    /// `meetingflow://debug/fix-question`: open the question correction field.
    static let debugBeginQuestionFix = Notification.Name("debugBeginQuestionFix")
    /// `meetingflow://debug/search?q=…`: open transcript search with a query.
    static let debugTranscriptSearch = Notification.Name("debugTranscriptSearch")
    #endif
}

/// Every ⌥⌘ shortcut's key code and label, in one place. What is registered,
/// what Settings lists and what the cheat sheet (⌥⌘/) shows all come from here
/// (see `ShortcutCatalog`), so a shortcut cannot be listed and not exist, or
/// exist and not be listed.
///
/// When a key is registered:
/// - always: start/stop, select area, cheat sheet, show/hide the app. Starting
///   a meeting does not wait for a meeting.
/// - while Meeting Flow is on screen (or a meeting runs): capture, recapture,
///   click-through, move. Hiding the app gives ⌥⌘S and ⌥⌘arrows back.
/// - during a meeting only: answer, refine, copy, pause, glance, note,
///   scroll (J / K, also while the capture panel is open). They take keys from
///   other apps, so they never exist outside one.
/// - while an answer is being written: Esc stops it.
/// - while the capture panel is open only: T.
enum MeetingShortcut {
    // Always on.
    static let captureKeyCode: UInt32 = 1            // S
    static let selectAreaKeyCode: UInt32 = 48        // Tab (⌥⇥)
    static let recaptureKeyCode: UInt32 = 15         // R
    static let lastCaptureKeyCode: UInt32 = 9        // V ("view")
    static let clickThroughKeyCode: UInt32 = 35      // P
    static let startStopKeyCode: UInt32 = 5          // G ("go")
    static let cheatSheetKeyCode: UInt32 = 44        // /
    static let toggleAppKeyCode: UInt32 = 31          // O
    static let moveKeyCodes: [UInt32] = [123, 124, 126, 125]   // ← → ↑ ↓

    // During a meeting.
    /// ⌥⌘1 … ⌥⌘5 run the refine buttons in order.
    static let refineKeyCodes: [UInt32] = [18, 19, 20, 21, 23]
    /// ⌥⌘6: More responses, or Generate alternates — the number after the refine chips.
    static let alternatesKeyCode: UInt32 = 22
    static let alternatesNumber = 6
    static let alternatesLabel = "⌥⌘6"
    static let noteKeyCode: UInt32 = 45              // N
    static let answerNowKeyCode: UInt32 = 36         // Return (⌥↩)
    static let copyAnswerKeyCode: UInt32 = 8         // C
    static let pauseKeyCode: UInt32 = 37             // L ("listening")
    static let glanceKeyCode: UInt32 = 11            // B ("brief")
    /// The answer, or the capture panel while it is open.
    static let scrollDownKeyCode: UInt32 = 125       // ↓ (with ⌥)
    static let scrollUpKeyCode: UInt32 = 126         // ↑ (with ⌥)
    static let scrollModifiers = UInt32(optionKey)
    /// ⌥← / ⌥→: the earlier or newer answer. Same modifier and the same
    /// "answer on screen" hold as scrolling, so the four arrows read as one set.
    static let previousAnswerKeyCode: UInt32 = 123   // ← (with ⌥)
    static let nextAnswerKeyCode: UInt32 = 124       // → (with ⌥)
    static let browseLabel = "⌥←→"

    // While an answer is being written.
    static let stopAnswerKeyCode: UInt32 = 53        // Esc

    // While the capture panel is open.
    static let panelTabKeyCode: UInt32 = 17          // T

    static func refineLabel(_ index: Int) -> String { "⌥⌘\(index + 1)" }
    // These follow the user's own keys (Settings › Shortcuts).
    static var noteLabel: String { ShortcutCatalog.label("note") }
    static var answerNowLabel: String { ShortcutCatalog.label("answerNow") }
    static var selectAreaLabel: String { ShortcutCatalog.label("selectArea") }
    static var captureLabel: String { ShortcutCatalog.label("capture") }
    static var recaptureLabel: String { ShortcutCatalog.label("recapture") }
    static var lastCaptureLabel: String { ShortcutCatalog.label("lastCapture") }
    static var panelTabLabel: String { ShortcutCatalog.label("panelTab") }
    static var startStopLabel: String { ShortcutCatalog.label("startStop") }
    static var cheatSheetLabel: String { ShortcutCatalog.label("cheatSheet") }
    static var toggleAppLabel: String { ShortcutCatalog.label("toggleApp") }
    static var copyAnswerLabel: String { ShortcutCatalog.label("copy") }
    static var pauseLabel: String { ShortcutCatalog.label("pause") }
    static var glanceLabel: String { ShortcutCatalog.label("glance") }
    static var stopAnswerLabel: String { ShortcutCatalog.label("stopAnswer") }
}

extension Notification.Name {
    /// Open the start-meeting check on the control bar, as if Start had been pressed.
    static let startMeetingRequested = Notification.Name("startMeetingRequested")
    /// ⌥⌘G while no meeting runs. Opens the start check, or — when the check is
    /// already open — starts the meeting, so the whole thing is two key presses.
    static let startMeetingShortcutPressed = Notification.Name("startMeetingShortcutPressed")
}
