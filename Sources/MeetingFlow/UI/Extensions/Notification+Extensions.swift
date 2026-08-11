import Foundation

extension Notification.Name {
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
    /// Posted by `UnifiedView` once its transcript section has actually shown or
    /// hidden — object is a Bool (true = visible). The window controller sizes
    /// the panel from this rather than from the request notifications, so the
    /// frame can never disagree with what is on screen.
    static let transcriptVisibilityChanged = Notification.Name("transcriptVisibilityChanged")
    /// Posted by `UnifiedView` when a banner appears above the control bar —
    /// object is a Bool (true = a banner is showing). The panel is a fixed size,
    /// so it has to make room for the banner or the control bar gets clipped.
    static let overlayBannerVisibilityChanged = Notification.Name("overlayBannerVisibilityChanged")
}
