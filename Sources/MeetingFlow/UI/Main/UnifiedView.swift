import SwiftUI
import Combine

/// One unified native surface for the control bar and transcript. The window
/// controller shrinks the actual panel to the bar while the transcript is hidden.
struct UnifiedView: View {
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var presentation = OverlayPresentationState.shared
    @ObservedObject private var sttService = STTService.shared
    @ObservedObject private var systemAudioStatus = SystemAudioStatus.shared
    @ObservedObject private var responseManager = ResponseManager.shared
    @ObservedObject private var calendarReminder = CalendarReminderCenter.shared
    @AppStorage("isControlBarMinimized") private var isMinimized: Bool = false
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Screen Recording is granted outside the app and cannot be fixed from the
    /// app's own settings, so this failure gets its own banner and its own button.
    private var showsPermissionBanner: Bool {
        systemAudioStatus.state == .permissionRequired
            && sttService.errorMessage == nil
    }

    /// A banner sits below the control bar inside a fixed-size panel, so the
    /// window has to grow by its height or the message is clipped off the bottom.
    private var isBannerVisible: Bool {
        sttService.errorMessage != nil
            || sttService.warningMessage != nil
            || responseManager.lastErrorMessage != nil
            || showsPermissionBanner
            || calendarReminder.current != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            // ── Top Control Bar ──────────────────────────────────
            ControlBarView(isTranscriptVisible: presentation.isTranscriptVisible)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(2)
                .zIndex(1) // Keep bar on top

            // Keep stop/permission feedback below the control bar. The bar is
            // the stable top edge of the overlay; banners grow downward with
            // the native panel instead of appearing clipped above it.
            if isMinimized {
                EmptyView()
            } else if let error = sttService.errorMessage {
                WarningBannerView(
                    message: error,
                    isError: true,
                    settingsTab: "Audio & Models",
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) { sttService.errorMessage = nil }
                    }
                )
            } else if showsPermissionBanner {
                WarningBannerView(
                    message: "Screen Recording access is required before the meeting can start, so Meeting Flow can hear the other speaker.",
                    isError: false,
                    actionTitle: "Grant Access",
                    action: {
                        if SystemAudioStatus.requestScreenRecordingPermission() {
                            SystemAudioStatus.shared.setIdle()
                        } else {
                            SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
                        }
                    }
                )
            } else if let warning = sttService.warningMessage {
                WarningBannerView(
                    message: warning,
                    isError: false,
                    settingsTab: "Audio & Models",
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) { sttService.warningMessage = nil }
                    }
                )
            } else if let error = responseManager.lastErrorMessage {
                WarningBannerView(
                    message: error,
                    isError: true,
                    showsAction: responseManager.canRetryLastResponse,
                    actionTitle: "Retry",
                    action: responseManager.retryLastFailedResponse,
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            responseManager.dismissError()
                        }
                    }
                )
            } else if calendarReminder.current != nil {
                // Lowest priority: never hides an error that needs attention.
                WarningBannerView(
                    message: calendarReminder.message,
                    isError: false,
                    icon: "calendar",
                    actionTitle: "Start",
                    action: { calendarReminder.startCurrent() },
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) { calendarReminder.dismiss() }
                    }
                )
            }

            // The native panel owns show/hide geometry while SwiftUI owns the
            // content transition. Both are driven by the same transaction, so
            // the panel grows around the incoming surface instead of popping
            // between two independently-timed layouts.
            if presentation.isTranscriptVisible {
                OverlayView()
                    .transition(transcriptTransition)
            }
        }
        // Fill the panel *before* the chrome is applied. The glass then covers
        // the entire native window, so the visible surface and the clickable
        // surface are always the same rectangle — any future mismatch between
        // panel height and content shows up as visible empty glass rather than
        // as an invisible region that silently eats clicks.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .clipShape(backgroundShape)
        // One flat surface on every macOS version (see MeetingFlowOverlayGlass):
        // the old glossy sweep, bevel and Liquid Glass read as "liquid".
        .meetingFlowOverlayGlass(cornerRadius: panelCornerRadius)
        // Stealth is shown by the panel's own edge, not a badge: a cool
        // shielded rim while hidden from screen sharing, a thin amber one
        // while visible.
        .overlay { StealthRim(cornerRadius: panelCornerRadius) }
        // During a resize the window already covers the old and new frames;
        // the surface animates between them here (see
        // `UnifiedWindowController.applyPanelFrame`). Always applied, so view
        // identity — and every child's state — survives the resize.
        // Top-aligned: while the transcript is being revealed the content is
        // taller than the surface, and a centred frame pushed the bar upward.
        .frame(
            width: presentation.surfaceRect?.width,
            height: presentation.surfaceRect?.height,
            alignment: .topLeading
        )
        .offset(x: presentation.surfaceRect?.minX ?? 0, y: presentation.surfaceRect?.minY ?? 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: isBannerVisible) { _, isVisible in
            NotificationCenter.default.post(
                name: .overlayBannerVisibilityChanged,
                object: isVisible
            )
        }
        .onAppear {
            NotificationCenter.default.post(
                name: .overlayBannerVisibilityChanged,
                object: isBannerVisible
            )
        }
    }
    






    @ViewBuilder
    private var backgroundShape: some Shape {
        RoundedRectangle(cornerRadius: panelCornerRadius, style: .continuous)
    }

    /// A collapsed panel is only 44pt tall (36pt minimized). A 28pt corner
    /// radius cannot fit inside that frame and was clipped flat by the native
    /// panel. Use a capsule-safe radius while the transcript is hidden.
    private var panelCornerRadius: CGFloat {
        OverlayWindowLayout.cornerRadius(
            transcriptVisible: presentation.isTranscriptVisible,
            isMinimized: isMinimized
        )
    }

    private var transcriptTransition: AnyTransition {
        reduceMotion
            ? .identity
            : .offset(y: -12).combined(with: .opacity)
    }


}
