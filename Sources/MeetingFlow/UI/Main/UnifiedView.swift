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
        .background {
            if #unavailable(macOS 26.0) {
                panelBackground
            }
        }
        .clipShape(backgroundShape)
        .overlay {
            if #unavailable(macOS 26.0) {
                panelEdge
            }
        }
        .meetingFlowOverlayGlass(cornerRadius: panelCornerRadius)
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
    
    // ── Panel chrome ────────────────────────────────────────────────
    // Extracted from `body`: inlined, the layered glass stack pushed the whole
    // view past what the type checker can solve in reasonable time.

    @ViewBuilder
    private var panelBackground: some View {
        ZStack {
            backgroundShape.fill(.thinMaterial)
            backgroundShape.fill(OverlaySurface.tint(
                opacity: overlayOpacity,
                colorScheme: colorScheme,
                increasedContrast: colorSchemeContrast == .increased
            ))
            backgroundShape.fill(liquidSweepGradient)
            backgroundShape.fill(liquidEdgeGradient)

            if presentation.isTranscriptVisible {
                backgroundShape.fill(transcriptFloorGradient)
            }
        }
    }

    @ViewBuilder
    private var panelEdge: some View {
        Group {
            backgroundShape
                .stroke(specularEdgeGradient, lineWidth: colorScheme == .dark ? 1.0 : 1.2)
            if presentation.isTranscriptVisible {
                backgroundShape
                    .stroke(bevelEdgeGradient, lineWidth: colorScheme == .dark ? 2.5 : 3.0)
            }
        }
    }

    private var transcriptFloorGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.primary.opacity(colorScheme == .light ? 0.015 : 0.025),
                Color.clear
            ],
            startPoint: .bottom,
            endPoint: .center
        )
    }

    private var specularEdgeGradient: LinearGradient {
        LinearGradient(
            colors: colorScheme == .dark
                ? [Color.white.opacity(0.35), Color.white.opacity(0.02), Color.white.opacity(0.1)]
                : [Color.white.opacity(0.92), Color.white.opacity(0.18), Color.primary.opacity(0.08)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var bevelEdgeGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.1 : 0.4),
                Color.clear
            ],
            startPoint: .topLeading,
            endPoint: .center
        )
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

    private var liquidSweepGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .light ? 0.46 : 0.12),
                Color.white.opacity(colorScheme == .light ? 0.18 : 0.05),
                Color.brandOrange.opacity(colorScheme == .light ? 0.045 : 0.025),
                Color.primary.opacity(colorScheme == .light ? 0.025 : 0.045)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var liquidEdgeGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .light ? 0.55 : 0.16),
                Color.clear,
                Color.white.opacity(colorScheme == .light ? 0.10 : 0.04)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }
}
