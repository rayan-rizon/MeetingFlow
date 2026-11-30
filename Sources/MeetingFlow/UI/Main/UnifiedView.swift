import SwiftUI
import Combine
import MeetingFlowCore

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
    @ObservedObject private var callDetection = CallDetectionCenter.shared
    @ObservedObject private var subscription = SubscriptionService.shared
    @ObservedObject private var shortcutRegistrations = ShortcutRegistrationCenter.shared
    @AppStorage("isControlBarMinimized") private var isMinimized: Bool = false
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    /// Screen Recording is granted outside the app and cannot be fixed from the
    /// app's own settings, so this failure gets its own banner and its own button.
    private var showsPermissionBanner: Bool {
        systemAudioStatus.state == .permissionRequired
            && sttService.errorMessage == nil
    }

    /// The STT warning to show. "Out of credits, captions stopped" is left to
    /// the meeting top-up strip when it is up: it says the same and holds the fix.
    private var sttWarning: String? {
        guard let warning = sttService.warningMessage else { return nil }
        if warning == STTService.creditsStoppedWarning, subscription.showsMeetingTopUp { return nil }
        if warning == STTService.aiLimitedWarning || warning == SubscriptionService.accountUnreachableMessage,
           subscription.canStartBillableRequest { return nil }
        // The service answered again: the "can't reach" notice has done its job.
        if warning == SubscriptionService.accountUnreachableMessage, !subscription.isAccountUnreachable { return nil }
        return warning
    }

    private var reportNotice: MeetingReportNotice? {
        sttWarning.flatMap(MeetingReportNotice.init(rawValue:))
    }

    private var regularWarning: String? { reportNotice == nil ? sttWarning : nil }

    /// Shared with the native panel so it reserves the same height we draw.
    private var bannerKind: OverlayBannerKind {
        guard !isMinimized else { return .none }
        if sttService.errorMessage != nil
            || regularWarning != nil
            || responseManager.lastErrorMessage != nil
            || showsPermissionBanner
            || shortcutRegistrations.isBannerVisible
            || calendarReminder.current != nil
            || callDetection.current != nil {
            return .full
        }
        return reportNotice != nil ? .compact : .none
    }

    private func dismissReportNotice(_ notice: MeetingReportNotice) {
        if sttService.warningMessage == notice.rawValue { sttService.warningMessage = nil }
    }

    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue

    /// Refined (when not minimized): the bar floats as its own pill above any
    /// separate card below it, both before and during a meeting.
    private var isFloatingBar: Bool {
        OverlayLayoutStyle.resolve(layoutRaw) == .refined && !isMinimized
    }

    private var isStandaloneBannerCard: Bool {
        isFloatingBar && !presentation.isTranscriptVisible
    }

    /// Banners under the bar, then the answer panel.
    @ViewBuilder
    private var lowerContent: some View {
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
                    },
                    isStandaloneCard: isStandaloneBannerCard
                )
                .transition(bannerTransition)
            } else if showsPermissionBanner {
                WarningBannerView(
                    message: systemAudioStatus.missingAccess == .systemAudio
                        ? "System Audio Recording is required before the meeting can start, so Meeting Flow can hear the other speaker."
                        : "Screen Recording access is required before the meeting can start, so Meeting Flow can hear the other speaker.",
                    isError: false,
                    actionTitle: SystemAudioStatus.grantButtonTitle,
                    action: {
                        if SystemAudioStatus.requestMissingSpeakerAccess() {
                            SystemAudioStatus.shared.setIdle()
                        } else {
                            SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
                        }
                    },
                    isStandaloneCard: isStandaloneBannerCard
                )
                .transition(bannerTransition)
            } else if let error = responseManager.lastErrorMessage {
                // A failed answer outranks STT warnings: some of those (speaker
                // capture off, slow captions) stay up for a whole meeting, and
                // the answer area is empty while an answer error stands, so a
                // hidden error meant a question got no answer and no reason.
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
                    },
                    isStandaloneCard: isStandaloneBannerCard
                )
                .transition(bannerTransition)
            } else if let warning = regularWarning {
                WarningBannerView(
                    message: warning,
                    isError: false,
                    settingsTab: "Audio & Models",
                    showsAction: STTService.warningOpensSettings(warning),
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.2)) { sttService.warningMessage = nil }
                    },
                    isStandaloneCard: isStandaloneBannerCard
                )
                .transition(bannerTransition)
            } else if shortcutRegistrations.isBannerVisible,
                      let entry = shortcutRegistrations.primaryConflictEntry {
                ShortcutConflictBannerView(
                    entry: entry,
                    totalCount: shortcutRegistrations.conflictEntries.count,
                    tooltipText: shortcutRegistrations.bannerTooltip,
                    onRebind: { shortcutRegistrations.requestRebind(entryID: entry.id) },
                    onDismiss: {
                        withAnimation(.easeOut(duration: 0.16)) { shortcutRegistrations.dismissBanner() }
                    },
                    isStandaloneCard: isStandaloneBannerCard
                )
                .transition(bannerTransition)
            } else if let call = callDetection.current {
                CallDetectedBanner(
                    meeting: call,
                    visibleSeconds: TimeInterval(defaultMeetingPromptTiming().visibleMs) / 1000,
                    onStart: { callDetection.start() },
                    onDismiss: { withAnimation(.easeOut(duration: 0.15)) { callDetection.notNow() } },
                    isStandaloneCard: isStandaloneBannerCard
                )
                .id(call.displayName)
                .transition(bannerTransition)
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
                    },
                    isStandaloneCard: isStandaloneBannerCard
                )
                .transition(bannerTransition)
            } else if let notice = reportNotice {
                CompactOverlayNotice(message: notice.compactMessage, details: notice.rawValue) {
                    dismissReportNotice(notice)
                }
                .transition(bannerTransition)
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

    /// The flat overlay surface for one piece (the answer card or banner in Refined).
    private func chromed<V: View>(_ content: V, radius: CGFloat, showsResizeGrip: Bool = true) -> some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .environment(\.controlActiveState, .key)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .meetingFlowOverlayGlass(cornerRadius: radius, readsText: true)
            .overlay { StealthRim(cornerRadius: radius) }
            .overlay(alignment: .bottomTrailing) {
                if showsResizeGrip {
                    WindowResizeGrip().padding(.trailing, 6).padding(.bottom, 6)
                }
            }
    }

    /// Refined (idle and live): the control bar is its own floating pill, and
    /// any panel or banner below it renders on a separate card with air above.
    private var floatingSurface: some View {
        VStack(spacing: 0) {
            ControlBarView(isTranscriptVisible: presentation.isTranscriptVisible)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(2)
                .zIndex(1)
            // Hidden answers: only the pill remains unless a feedback banner is up,
            // in which case the banner gets its own card below the pill.
            if presentation.isTranscriptVisible {
                chromed(
                    // Empty space anywhere on the card moves the overlay;
                    // buttons, chips and selectable text keep their own clicks.
                    VStack(spacing: 0) { lowerContent }.movesWindowOnDragGesture(),
                    radius: panelCornerRadius
                )
            } else if bannerKind == .full {
                chromed(
                    VStack(spacing: 0) { lowerContent }.movesWindowOnDragGesture(),
                    radius: 14,
                    showsResizeGrip: false
                )
            } else {
                lowerContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    private var classicSurface: some View {
        VStack(spacing: 0) {
            // ── Top Control Bar ──────────────────────────────────
            ControlBarView(isTranscriptVisible: presentation.isTranscriptVisible)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(2)
                .zIndex(1) // Keep bar on top

            lowerContent
        }
        // Fill the panel *before* the chrome is applied. The glass then covers
        // the entire native window, so the visible surface and the clickable
        // surface are always the same rectangle — any future mismatch between
        // panel height and content shows up as visible empty glass rather than
        // as an invisible region that silently eats clicks.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The panel is non-activating: its first click makes it key, and the
        // materials switched from their inactive to their active look, a flash
        // over the whole surface. Always draw them as active.
        .environment(\.controlActiveState, .key)
        .clipShape(backgroundShape)
        // One flat surface on every macOS version (see MeetingFlowOverlayGlass):
        // the old glossy sweep, bevel and Liquid Glass read as "liquid".
        .meetingFlowOverlayGlass(
            cornerRadius: panelCornerRadius,
            readsText: presentation.isTranscriptVisible && !isMinimized
        )
        // Stealth is shown by the panel's own edge, not a badge: a cool
        // shielded rim while hidden from screen sharing, a thin amber one
        // while visible.
        .overlay { StealthRim(cornerRadius: panelCornerRadius) }
        // Soft inner bevel instead of an outline: light pooling just inside the
        // top edge, a little shade inside the bottom one. It has no line of its
        // own, so it cannot be mistaken for the stealth rim above.
        .overlay {
            let shape = RoundedRectangle(cornerRadius: panelCornerRadius, style: .continuous)
            ZStack {
                shape.stroke(Color.white.opacity(0.5), lineWidth: 3)
                    .blur(radius: 2.5)
                    .mask(LinearGradient(colors: [.white, .clear], startPoint: .top, endPoint: .init(x: 0.5, y: 0.35)))
                    .opacity(0.22)
                shape.stroke(Color.black.opacity(0.6), lineWidth: 3)
                    .blur(radius: 2.5)
                    .mask(LinearGradient(colors: [.clear, .white], startPoint: .init(x: 0.5, y: 0.65), endPoint: .bottom))
                    .opacity(0.25)
            }
            .clipShape(shape)
            .allowsHitTesting(false)
        }
    }

    var body: some View {
        Group {
            if isFloatingBar { floatingSurface } else { classicSurface }
        }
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
        .task(id: reportNotice) {
            guard let notice = reportNotice else { return }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            dismissReportNotice(notice)
        }
        .onChange(of: bannerKind, initial: true) { _, kind in
            NotificationCenter.default.post(name: .overlayBannerVisibilityChanged, object: kind)
        }
    }
    






    @ViewBuilder
    private var backgroundShape: some Shape {
        RoundedRectangle(cornerRadius: panelCornerRadius, style: .continuous)
    }

    /// A collapsed panel is only 40pt tall (36pt minimized). The 18pt panel
    /// radius is not a capsule there, so the bar alone uses half its height.
    private var panelCornerRadius: CGFloat {
        OverlayWindowLayout.cornerRadius(
            transcriptVisible: presentation.isTranscriptVisible,
            isMinimized: isMinimized
        )
    }

    private var transcriptTransition: AnyTransition {
        // Hide/Show is a keyboard shortcut used all meeting: short and quiet.
        // It opens from the bar (scale from the top edge, 0.97 and a fade) and
        // leaves with a plain fade so it gets out of the way.
        reduceMotion
            ? .opacity
            : .asymmetric(
                // A touch of blur bridges the two states, so the card reads
                // as one surface settling rather than two fading over each other.
                insertion: .scale(scale: 0.97, anchor: .top).combined(with: AnyTransition.blurIn),
                removal: .opacity.animation(.easeOut(duration: OverlayMotion.quick))
            )
    }

    /// Banners reveal from the bar's bottom edge with a crisp ease-out scale and fade.
    /// Reduce Motion keeps the fade, not the scale or offset.
    private var bannerTransition: AnyTransition {
        let enter = Animation.easeOut(duration: 0.18)
        let exit = Animation.easeOut(duration: 0.14)
        guard !reduceMotion else {
            return .asymmetric(insertion: .opacity.animation(enter), removal: .opacity.animation(exit))
        }
        return .asymmetric(
            insertion: .scale(scale: 0.97, anchor: .top).combined(with: .opacity).animation(enter),
            removal: .scale(scale: 0.97, anchor: .top).combined(with: .opacity).animation(exit)
        )
    }


}
