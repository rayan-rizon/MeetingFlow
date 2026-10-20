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

/// Meeting shortcuts. Registered only while a meeting runs, so they never take
/// keys away from other apps the rest of the day.
enum MeetingShortcut {
    /// ⌥⌘1 … ⌥⌘5 run the refine buttons in order.
    static let refineKeyCodes: [UInt32] = [18, 19, 20, 21, 23]
    static let olderAnswerKeyCode: UInt32 = 33   // [
    static let newerAnswerKeyCode: UInt32 = 30   // ]
    static let noteKeyCode: UInt32 = 45          // N
    static let answerNowKeyCode: UInt32 = 36     // Return
    /// ⌥⌘A (add to stack) and ⌥⌘R (recapture) are the exceptions: registered
    /// at all times, like ⌥⌘S.
    static let selectAreaKeyCode: UInt32 = 0     // A
    static let recaptureKeyCode: UInt32 = 15     // R
    /// Registered only while the capture panel is open.
    static let panelScrollDownKeyCode: UInt32 = 38   // J
    static let panelScrollUpKeyCode: UInt32 = 40     // K
    static let panelTabKeyCode: UInt32 = 17          // T
    static func refineLabel(_ index: Int) -> String { "⌥⌘\(index + 1)" }
    static let olderAnswerLabel = "⌥⌘["
    static let newerAnswerLabel = "⌥⌘]"
    static let noteLabel = "⌥⌘N"
    static let answerNowLabel = "⌥⌘↩"
    static let selectAreaLabel = "⌥⌘A"
    static let captureLabel = "⌥⌘S"
    static let recaptureLabel = "⌥⌘R"
}

extension Notification.Name {
    /// Open the start-meeting check on the control bar, as if Start had been pressed.
    static let startMeetingRequested = Notification.Name("startMeetingRequested")
}
