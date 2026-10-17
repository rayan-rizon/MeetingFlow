import SwiftUI
import AppKit

// MARK: - ControlBarView

@MainActor
struct ControlBarView: View {
    let isTranscriptVisible: Bool
    @State private var density: ControlBarDensity = .full
    /// Icon-only buttons (the labels no longer fit).
    private var isCompact: Bool { !density.showsActionLabels }
    private var showsElapsedTime: Bool { density.showsElapsedTime }
    @ObservedObject private var sttService = STTService.shared
    @ObservedObject private var authService = SupabaseService.shared
    @ObservedObject private var profileManager = ProfileManager.shared
    @ObservedObject private var liveAssist = LiveAssistService.shared
    @ObservedObject private var systemAudioStatus = SystemAudioStatus.shared
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showProfilePopover = false
    @State private var showSettingsPopover = false
    @State private var isHoveringProfile = false
    @State private var isHoveringSettings = false
    @State private var isHoveringStart = false
    @State private var isHoveringSignIn = false
    @State private var isHoveringMinimize = false
    @State private var isStartingMeeting = false
    @State private var showInterviewPreflight = false
    @AppStorage("isControlBarMinimized") private var isMinimized: Bool = false

    var body: some View {
        Group {
            if isMinimized {
                minimizedBar
            } else {
                expandedBar
            }
        }
        .onGeometryChange(for: ControlBarDensity.self) { geometry in
            ControlBarDensity(width: geometry.size.width)
        } action: { newDensity in
            density = newDensity
        }
        .animation(Self.minimizeAnimation, value: isMinimized)
    }

    /// Matches the native panel's frame animation (duration and ease), so the
    /// bar's content and the window edge move as one surface. A spring here
    /// ran longer than the window and visibly lagged or clipped against it.
    static let minimizeAnimation = OverlayMotion.surface(OverlayWindowLayout.frameAnimationDuration)

    // MARK: - Minimized Pill

    /// Ultra-compact pill: waveform icon + optional live dot + expand chevron
    private var minimizedBar: some View {
        HStack(spacing: 8) {
            // App logo — also the window's drag handle.
            DraggableLogoView(size: 16)

            // Live recording indicator (only visible during active meeting).
            // Turns brand-orange when an answer is waiting, so the collapsed
            // pill can carry the answer-ready cue on its own.
            if sttService.isListening {
                Circle()
                    .fill(liveAssist.hasUnseenAnswer ? Color.brandOrange : Color.statusDanger)
                    .frame(width: 6, height: 6)
                    .shadow(
                        color: (liveAssist.hasUnseenAnswer ? Color.brandOrange : Color.statusDanger).opacity(0.8),
                        radius: 3
                    )
                    .symbolEffect(.pulse, isActive: !reduceMotion)
                    .transition(.scale.combined(with: .opacity))
                    .animation(.easeInOut(duration: 0.25), value: liveAssist.hasUnseenAnswer)
                    .help(liveAssist.hasUnseenAnswer ? "An AI answer is ready" : "Recording")

                // Elapsed time and a stop control stay reachable while minimized.
                // Collapsing the bar used to remove both — leaving a red dot that
                // told you a recording was running but gave you no way to end it,
                // and no idea how long it had been going.
                if let startedAt = sttService.listeningStartedAt {
                    MeetingElapsedLabel(startedAt: startedAt)
                        .transition(.opacity)
                }

                Button(action: stopMeetingFromPill) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 8, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(Color.destructiveAction))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Stop meeting")
                .accessibilityLabel("Stop meeting")
                .transition(.badge)
            }

            // Banners can't fit in the pill, so a blocked speaker source shows as
            // a badge. Clicking it expands the bar, where the banner explains it.
            if systemAudioStatus.state == .permissionRequired {
                Button(action: toggleMinimize) {
                    Image(systemName: "exclamationmark")
                        .font(.system(size: 10, weight: .black))
                        .foregroundStyle(Color.brandOrange)
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(Color.brandOrange.opacity(0.18)))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Screen Recording access needed — expand to fix")
                .accessibilityLabel("Screen Recording access needed")
                .transition(.badge)
            }

            // Expand button. The arrow points the way the bar will grow and stays
            // put on hover — it previously flipped direction, so the icon
            // advertised the opposite of what clicking would do.
            Button(action: toggleMinimize) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.primary.opacity(isHoveringMinimize ? 1.0 : 0.7))
                    .frame(width: 24, height: 24)
                    .background(
                        Circle().fill(Color.primary.opacity(isHoveringMinimize ? 0.12 : 0.06))
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringMinimize = $0 }
            .help("Expand Meeting Flow")
            .accessibilityLabel("Expand Meeting Flow")
        }
        .padding(.leading, 5)
        .padding(.trailing, 6)
        .padding(.vertical, 4)
        // Minimizing hides the transcript too, so the native panel is always
        // exactly the pill (`OverlayWindowLayout.minimizedWidth(isLive:)`).
        .frame(
            maxWidth: .infinity,
            minHeight: OverlayWindowLayout.visibleBarHeight(isMinimized: true),
            maxHeight: OverlayWindowLayout.visibleBarHeight(isMinimized: true),
            alignment: .center
        )
        // Double-clicking anywhere on the pill also brings the overlay back.
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: toggleMinimize)
        .transition(.opacity.combined(with: .scale(scale: 0.92)))
    }

    /// Stop from the minimized pill. Routes through the same `finishMeeting()`
    /// as every other stop entry point so the report is still produced.
    private func stopMeetingFromPill() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        appDelegate.finishMeeting()
    }

    // MARK: - Expanded Bar

    /// Standard toolbar split: logo and the primary actions lead, profile and
    /// settings trail, one flexible gap between them.
    ///
    /// An earlier revision measured the cluster and shrank the native panel to
    /// fit, to remove that gap entirely. It fed the measured width back into the
    /// panel size, which fed back into the next layout pass — a loop that made
    /// the bar visibly flicker. The panel width is deliberately a constant again;
    /// nothing here observes its own output.
    ///
    /// The height comes from the same constant the panel is sized to, so the
    /// drawn bar and its native frame are always exactly the same height. That is
    /// what removes the empty strip under the buttons, rather than trimming
    /// padding until it happens to line up.
    private var expandedBar: some View {
        controlBarContent
            .padding(.horizontal, 12)
            .frame(
                maxWidth: .infinity,
                minHeight: OverlayWindowLayout.visibleBarHeight(isMinimized: false),
                maxHeight: OverlayWindowLayout.visibleBarHeight(isMinimized: false),
                alignment: .leading
            )
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    private var controlBarContent: some View {
        Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 8) {
                    controlBarContentBody
                }
            } else {
                controlBarContentBody
            }
        }
    }

    private var controlBarContentBody: some View {
        HStack(spacing: 8) {
            // App logo — also the window's drag handle.
            DraggableLogoView(size: 24)

            ZStack {
                if authService.isLoading {
                    // Loading State
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.7)
                        Text("Connecting...")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.gray.opacity(0.15))
                    )
                    .foregroundColor(.secondary)
                    .fixedSize(horizontal: true, vertical: false)
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else if !authService.isAuthenticated {
                    // Sign In Button
                    Button(action: {
                        if let appDelegate = NSApp.delegate as? AppDelegate {
                            appDelegate.showAuthGate()
                        }
                    }) {
                        HStack(spacing: 8) {
                            Image(systemName: "person.crop.circle.badge.plus")
                                .font(.system(size: 14, weight: .bold))
                                .symbolEffect(.bounce, value: isHoveringSignIn)
                            Text("Sign In")
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(
                            Capsule().fill(Color.brandOrange)
                        )
                        .foregroundColor(.white)
                        .shadow(color: Color.brandOrange.opacity(0.3), radius: isHoveringSignIn ? 8 : 4, y: isHoveringSignIn ? 4 : 2)
                        .scaleEffect(isHoveringSignIn ? 1.03 : 1.0)
                    }
                    .buttonStyle(.plain)
                    .onHover { h in isHoveringSignIn = h }
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("Sign in")
                    .accessibilityHint("Opens the Meeting Flow sign-in window")
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else {
                    // Start/Stop Meeting Button
                    Button(action: toggleMeeting) {
                        HStack(spacing: 8) {
                            if isStartingMeeting {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.7)
                                    .frame(width: 15, height: 15)
                            } else {
                                Image(systemName: sttService.isListening ? "stop.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 15, weight: .bold))
                                    .symbolEffect(.bounce, value: isHoveringStart && !reduceMotion)
                            }
                            Text(meetingActionTitle)
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(
                            ZStack {
                                Capsule().fill(sttService.isListening ? Color.destructiveAction : Color.brandOrange)
                                // Top highlight brightens on hover.
                                Capsule().fill(
                                    LinearGradient(
                                        colors: [Color.white.opacity(isHoveringStart ? 0.16 : 0.10), .clear],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                MeetingButtonSheen(isActive: isHoveringStart && !reduceMotion)
                                Capsule()
                                    .stroke(Color.white.opacity(isHoveringStart ? 0.30 : 0.15), lineWidth: 0.5)
                            }
                            .clipShape(Capsule())
                        )
                        .foregroundColor(.white)
                        .shadow(color: (sttService.isListening ? Color.destructiveAction : Color.brandOrange)
                                    .opacity(isHoveringStart ? 0.32 : 0.20),
                                radius: isHoveringStart ? 6 : 2,
                                y: isHoveringStart ? 3 : 2)
                        .background(
                            // Idle invitation: a slow breathing ring, only
                            // before a meeting starts.
                            StartMeetingHalo(isActive: !sttService.isListening && !isStartingMeeting
                                                && !isHoveringStart && !reduceMotion)
                        )
                        .scaleEffect(isHoveringStart && !isStartingMeeting ? 1.02 : 1.0)
                        .animation(OverlayMotion.hover, value: isHoveringStart)
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .disabled(isStartingMeeting)
                    .fixedSize(horizontal: true, vertical: false)
                    .onHover { h in
                        isHoveringStart = h
                    }
                    .accessibilityLabel(isStartingMeeting ? "Starting meeting" : (sttService.isListening ? "Stop Meeting" : "Start Meeting"))
                    .accessibilityHint(sttService.isListening ? "Stops the current meeting session" : "Starts a new meeting session")
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    .popover(isPresented: $showInterviewPreflight, arrowEdge: .bottom) {
                        InterviewPreflightView(
                            isPresented: $showInterviewPreflight,
                            service: .shared,
                            onStart: startMeeting
                        )
                    }
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: authService.isLoading)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: authService.isAuthenticated)
            .animation(.spring(response: 0.35, dampingFraction: 0.82), value: sttService.isListening)

            // Elapsed meeting time. Read from STTService rather than local view
            // state so it is correct however the session was started (control bar,
            // menu bar, or hotkey) and survives the view being rebuilt.
            if sttService.isListening, showsElapsedTime, let startedAt = sttService.listeningStartedAt {
                MeetingElapsedLabel(startedAt: startedAt)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }

            // 0.2 was invisible on the glass, so the leading/trailing split
            // this is meant to describe never read — the bar just looked like it
            // had a hole in the middle.
            Divider()
                .frame(height: 20)
                .opacity(0.55)
            
            // Clear Transcript
            controlButton(
                title: "New Session",
                icon: "plus",
                helpText: "Start a fresh session and clear the current transcript"
            ) {
                // Show the overlay first so OverlayView is mounted, then request the
                // clear on the next runloop — its .newSessionRequested listener only
                // exists while the overlay is visible (this also shows the undo toast).
                NotificationCenter.default.post(name: .showTranscript, object: nil)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .newSessionRequested, object: nil)
                }
            }
            
            // Transcript visibility
            ZStack(alignment: .topTrailing) {
                controlButton(
                    title: isTranscriptVisible ? "Hide Transcript" : "Show Transcript",
                    titleVariants: ["Show Transcript", "Hide Transcript"],
                    icon: isTranscriptVisible ? "text.bubble.fill" : "text.bubble",
                    helpText: "\(isTranscriptVisible ? "Hide" : "Show") the live transcript and AI answers (\(ToggleHotkeyBinding.current.displayName))"
                ) {
                    NotificationCenter.default.post(name: .toggleTranscript, object: nil)
                }

                // Answer-ready cue. An answer takes ten to twenty seconds, and
                // watching a blank panel for that is worse than not looking at
                // all — so the overlay can stay closed and this says when there
                // is something in it.
                if liveAssist.hasUnseenAnswer && !isTranscriptVisible {
                    Circle()
                        .fill(Color.brandOrange)
                        .frame(width: 7, height: 7)
                        .overlay(
                            Circle().stroke(Color.brandOrange.opacity(0.35), lineWidth: 3)
                        )
                        .offset(x: 2, y: 2)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityLabel("An AI answer is ready")
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.7), value: liveAssist.hasUnseenAnswer)
            .animation(.easeInOut(duration: 0.18), value: isTranscriptVisible)

            // Pause keeps the meeting open but stops hearing it: no transcript,
            // no answers, and no credits until it is resumed.
            if sttService.isListening {
                let pauseHelp = sttService.isPaused
                    ? "Resume listening to the meeting"
                    : "Pause audio capture; requested AI actions still use credits"
                // Fills the space before the trailing controls, so the bar has
                // no dead gap in the middle while a meeting is running.
                ControlActionButton(
                    title: sttService.isPaused ? "Resume" : "Pause",
                    titleVariants: ["Pause", "Resume"],
                    icon: sttService.isPaused ? "play.fill" : "pause.fill",
                    fillsWidth: true,
                    showsTitle: !isCompact
                ) {
                    if sttService.isPaused {
                        sttService.resumeListening()
                    } else {
                        sttService.pauseListening()
                    }
                }
                .help(pauseHelp)
                .accessibilityHint(pauseHelp)
                // Wins the free space over the spacer that follows, which
                // otherwise splits it and leaves the gap half-filled.
                .layoutPriority(1)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }

            // Collapses to its 12pt minimum when the bar is sized to its content
            // (the pill state), and only opens up once the panel is stretched to
            // transcript width — where a leading/trailing toolbar split is the
            // expected shape rather than a hole.
            // While a meeting runs, the Pause button takes this room instead.
            Spacer(minLength: sttService.isListening ? 0 : 12)

            // 0.2 was invisible on the glass, so the leading/trailing split
            // this is meant to describe never read — the bar just looked like it
            // had a hole in the middle.
            Divider()
                .frame(height: 20)
                .opacity(0.55)

            profileChipButton
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHoveringProfile = hovering
                }
                .popover(isPresented: $showProfilePopover, arrowEdge: .bottom) {
                    ControlBarProfilePopover(isPresented: $showProfilePopover)
                }

            settingsGearButton
                .buttonStyle(.plain)
                .onHover { hovering in
                    isHoveringSettings = hovering
                }
                .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                    ControlBarSettingsPopover(isPresented: $showSettingsPopover)
                }

            // Minimize / collapse button
            minimizeButton
        }
        // Background and border moved to UnifiedView
    }

    // MARK: - Minimize Button

    private var minimizeButton: some View {
        Button(action: toggleMinimize) {
            // Collapses to the right; the minimized pill's chevron points left to
            // expand. Opposite actions must not share an icon.
            Image(systemName: "arrow.down.right.and.arrow.up.left")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isHoveringMinimize ? .primary : .secondary)
                .frame(width: 28, height: 28)
                .background(
                    Circle()
                        .fill(Color.primary.opacity(isHoveringMinimize ? 0.08 : 0.0))
                )
                .contentShape(Rectangle())
                .animation(OverlayMotion.hover, value: isHoveringMinimize)
        }
        .buttonStyle(.plain)
        .onHover { isHoveringMinimize = $0 }
        .help("Minimize to a small pill")
        .accessibilityLabel("Minimize control bar")
        .accessibilityHint("Collapses the bar to a compact icon")
    }

    // MARK: - Minimize Toggle

    private func toggleMinimize() {
        withAnimation(Self.minimizeAnimation) {
            isMinimized.toggle()
        }
        NotificationCenter.default.post(
            name: .controlBarMinimized,
            object: isMinimized
        )
    }
    
    private var meetingActionTitle: String {
        if isStartingMeeting { return "Starting…" }
        if sttService.isListening { return isCompact ? "Stop" : "Stop Meeting" }
        return isCompact ? "Start" : "Start Meeting"
    }

    private func toggleMeeting() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        guard !isStartingMeeting else { return }

        // Auth check — if not signed in, show the auth gate
        guard SupabaseService.shared.isAuthenticated else {
            appDelegate.showAuthGate()
            return
        }
        
        if sttService.isListening {
            // Snapshotting, report generation and teardown all live in
            // `finishMeeting()` so the menu-bar stop behaves identically.
            appDelegate.finishMeeting()
        } else {
            showInterviewPreflight = true
        }
    }

    private func startMeeting() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        guard !isStartingMeeting, !sttService.isListening else { return }

        isStartingMeeting = true
        Task { @MainActor in
            let started = await appDelegate.startAudioPipeline()
            isStartingMeeting = false
            guard started else { return }

            // Dismiss any lingering report only after a real session starts.
            MeetingReportService.shared.dismissReport()
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        }
    }
    
    private func controlButton(
        title: String,
        titleVariants: [String] = [],
        icon: String,
        helpText: String,
        action: @escaping () -> Void
    ) -> some View {
        ControlActionButton(title: title, titleVariants: titleVariants, icon: icon, showsTitle: !isCompact, action: action)
            .help(helpText)
            .accessibilityLabel(title)
            .accessibilityHint(helpText)
    }

    private var profileChipButton: some View {
        Button(action: toggleProfilePopover) {
            HStack(spacing: 7) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary.opacity(isHoveringProfile ? 1.0 : 0.85))

                if density.showsProfileName {
                    Text(profileManager.activeProfile.profileName)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary.opacity(isHoveringProfile ? 1.0 : 0.95))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // Cap, don't fix. A hard 140pt frame still reserved the full
                        // width for a short name like "Default Profile", padding the
                        // chip with dead space and widening the gap in the middle of
                        // the bar. The cap is what actually keeps an unusually long
                        // name from pushing the trailing controls off the panel.
                        .frame(maxWidth: 140, alignment: .leading)
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.primary.opacity(isHoveringProfile ? 1.0 : 0.7))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background {
                if #unavailable(macOS 26.0) {
                    ZStack {
                        Capsule()
                            .fill(colorScheme == .dark ? Color.black.opacity(0.34) : Color.white.opacity(0.42))
                        Capsule()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .light ? 0.36 : 0.08),
                                        Color.primary.opacity(isHoveringProfile ? 0.06 : 0.025)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Capsule().fill(.ultraThinMaterial)
                    }
                }
            }
            .overlay {
                if #unavailable(macOS 26.0) {
                    ZStack {
                        Capsule()
                            .stroke(Color.white.opacity(colorScheme == .light ? 0.35 : 0.10), lineWidth: 0.5)
                        Capsule()
                            .strokeBorder(
                                Color.primary.opacity(colorScheme == .dark ? (isHoveringProfile ? 0.10 : 0.05) : (isHoveringProfile ? 0.25 : 0.15)),
                                lineWidth: isHoveringProfile ? 0.8 : 0.4
                            )
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .meetingFlowCapsuleGlass()
        .fixedSize(horizontal: true, vertical: false)
        .help("Active profile: \(profileManager.activeProfile.profileName) — click to switch")
        .accessibilityLabel("Active profile: \(profileManager.activeProfile.profileName)")
        .accessibilityHint("Opens the profile switcher")
    }

    private func toggleProfilePopover() {
        showSettingsPopover = false
        showProfilePopover.toggle()
    }

    private var settingsGearButton: some View {
        Button(action: {
            showProfilePopover = false
            showSettingsPopover.toggle()
        }) {
            Image(systemName: "gearshape.fill")
                .font(.system(size: 15))
                .foregroundStyle(isHoveringSettings ? .primary : .secondary)
                .scaleEffect(isHoveringSettings ? 1.05 : 1.0)
                .animation(.easeOut(duration: 0.12), value: isHoveringSettings)
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .meetingFlowCircleGlass()
        .help("Quick settings")
        .accessibilityLabel("Settings")
        .accessibilityHint("Opens settings menu")
    }
}

/// The logo doubles as the bar's drag handle — press and drag it to move the
/// floating panel, the same way a title bar works. It used to be a dedicated
/// full-width invisible lane between the button clusters; that meant an
/// unexplained empty gap sat in the middle of the bar even when dragging was
/// never the point of looking at that space. Anchoring the drag hit-target to
/// the logo instead frees that space for normal, predictable layout, and
/// clicking the one element that isn't already a button is the discoverable
/// place to expect a drag handle.
private struct DraggableLogoView: View {
    let size: CGFloat

    /// Matches `AppLogoMarkView`'s circular backplate (`size + 12`), so the
    /// drag hit-region lines up with what is actually drawn on screen.
    private var footprint: CGFloat { size + 12 }

    var body: some View {
        AppLogoMarkView(size: size)
            .overlay(
                ControlBarWindowDragLane()
                    .frame(width: footprint, height: footprint)
            )
            .help("Drag to move")
            .accessibilityLabel("Meeting Flow")
            .accessibilityHint("Drag to move the control bar")
    }
}

/// macOS 14-compatible, intentionally narrow window-drag bridge. macOS 15's
/// `WindowDragGesture` has the same role but is not available to this app's
/// macOS 14 deployment target.
private struct ControlBarWindowDragLane: NSViewRepresentable {
    func makeNSView(context: Context) -> DragLaneView {
        DragLaneView()
    }

    func updateNSView(_ nsView: DragLaneView, context: Context) {}

    final class DragLaneView: NSView {
        override var isOpaque: Bool { false }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
    }
}

// MARK: - Start Meeting Button Effects

/// Scales a button down briefly while pressed.
private struct PressScaleButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1.0)
            .animation(OverlayMotion.press, value: configuration.isPressed)
    }
}

/// A soft ring that breathes around the idle Start Meeting button.
private struct StartMeetingHalo: View {
    let isActive: Bool
    @State private var expanded = false

    var body: some View {
        Capsule()
            .stroke(Color.brandOrange.opacity(expanded ? 0 : 0.55), lineWidth: 2)
            .scaleEffect(x: expanded ? 1.14 : 1.0, y: expanded ? 1.45 : 1.0)
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(false)
            .onAppear { restart() }
            .onChange(of: isActive) { _, _ in restart() }
    }

    private func restart() {
        expanded = false
        guard isActive else { return }
        withAnimation(.easeOut(duration: 2.2).repeatForever(autoreverses: false)) {
            expanded = true
        }
    }
}

/// A light sweep across the button while it is hovered.
private struct MeetingButtonSheen: View {
    let isActive: Bool
    @State private var phase: CGFloat = -1

    var body: some View {
        GeometryReader { geometry in
            LinearGradient(
                colors: [.clear, Color.white.opacity(0.16), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: geometry.size.width * 0.45)
            .offset(x: phase * geometry.size.width)
            .opacity(isActive ? 1 : 0)
        }
        .allowsHitTesting(false)
        .onChange(of: isActive) { _, active in
            guard active else { return }
            phase = -0.5
            withAnimation(.easeInOut(duration: 0.9)) { phase = 1.1 }
        }
    }
}

// MARK: - Meeting Elapsed Time

/// Monospaced mm:ss (or h:mm:ss) counter for the active meeting.
///
/// Driven by a `TimelineView` rather than a `Timer` so it stops updating when the
/// control bar is off screen and needs no manual invalidation.
struct MeetingElapsedLabel: View {
    let startedAt: Date

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { context in
            Text(Self.formatted(context.date.timeIntervalSince(startedAt)))
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.7))
                .monospacedDigit()
                .accessibilityLabel("Meeting running for \(Self.spokenDuration(context.date.timeIntervalSince(startedAt)))")
        }
        .help("Time elapsed since the meeting started")
        .fixedSize(horizontal: true, vertical: false)
    }

    static func formatted(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%02d:%02d", minutes, seconds)
    }

    static func spokenDuration(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval))
        let minutes = total / 60
        let seconds = total % 60
        if minutes == 0 { return "\(seconds) seconds" }
        return "\(minutes) minutes \(seconds) seconds"
    }
}

// MARK: - Specialized Buttons

struct ControlActionButton: View {
    let title: String
    /// Every title this button can show. When given, the button keeps the
    /// width of the widest one, and a trailing word they all share stays put
    /// while only the changing word swaps. Without it, "Show Transcript" →
    /// "Hide Transcript" resized the button and slid "Transcript" sideways on
    /// every toggle, which read as jitter.
    var titleVariants: [String] = []
    let icon: String
    /// Stretch to the room the bar has instead of hugging the label.
    var fillsWidth: Bool = false
    var showsTitle: Bool = true
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.primary.opacity(isHovered ? 1.0 : 0.78))

                if showsTitle {
                    label
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary.opacity(isHovered ? 1.0 : 0.88))
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .meetingFlowCapsuleGlass()
        .accessibilityLabel(title)
        .fixedSize(horizontal: !fillsWidth, vertical: false)
        .scaleEffect(isHovered ? 1.01 : 1.0)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .animation(OverlayMotion.swap(), value: title)
        .onHover { h in
            isHovered = h
        }
    }

    /// Splits "Show Transcript" into the word that changes and the shared rest.
    private var splitTitle: (head: String, tail: String)? {
        guard titleVariants.count > 1 else { return nil }
        let parts = titleVariants.map { $0.split(separator: " ", maxSplits: 1).map(String.init) }
        let tails = Set(parts.map { $0.count > 1 ? $0[1] : "" })
        guard tails.count == 1, let tail = tails.first else { return nil }
        let head = title.split(separator: " ", maxSplits: 1).first.map(String.init) ?? title
        return (head, tail)
    }

    @ViewBuilder
    private var label: some View {
        if let split = splitTitle {
            HStack(spacing: 4) {
                // Fixed slot: sized by every variant's first word, so neither
                // the button nor the shared word moves when the word changes.
                // Trailing-aligned so the word always sits against its noun.
                ZStack(alignment: split.tail.isEmpty ? .leading : .trailing) {
                    ForEach(titleVariants, id: \.self) { variant in
                        Text(variant.split(separator: " ", maxSplits: 1).first.map(String.init) ?? variant)
                            .hidden()
                    }
                    Text(split.head)
                        .id(split.head)
                        .transition(.textSwap)
                }
                .clipped()
                if !split.tail.isEmpty {
                    Text(split.tail)
                }
            }
        } else {
            Text(title)
        }
    }
}

// MARK: - Settings Popover

@MainActor
struct ControlBarProfilePopover: View {
    @Binding var isPresented: Bool
    @Environment(\.colorScheme) var colorScheme
    @ObservedObject private var profileManager = ProfileManager.shared
    @AppStorage("isStealthMode") private var isStealthMode: Bool = true
    @State private var profileQuery = ""

    private var matchingProfiles: [UserProfile] {
        let query = profileQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return profileManager.profiles }
        return profileManager.profiles.filter {
            $0.profileName.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Active Profile")
                .font(.system(size: 14, weight: .bold))

            Text("Choose the profile used for live coaching")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)

            Divider().opacity(0.12)

            if profileManager.profiles.count > 6 {
                TextField("Search profiles", text: $profileQuery)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Search profiles")
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(matchingProfiles) { profile in
                        profileSwitchRow(profile: profile)
                    }
                }
            }
            .frame(maxHeight: profileManager.profiles.count > 6 ? 240 : nil)
            .scrollIndicators(.visible)

            if matchingProfiles.isEmpty {
                Text("No matching profiles")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            }

            // Always offered, so a single "Default Profile" is not a dead end:
            // the popover used to be one checked row and nothing else.
            Divider().opacity(0.12)
            VStack(alignment: .leading, spacing: 2) {
                if SubscriptionService.shared.canCreateProfile {
                    SettingsActionRow(title: "New Profile…", icon: "plus.circle", color: .primary) {
                        ProfileUIRequests.shared.wantsNewProfile = true
                        openProfileSettings()
                    }
                }
                SettingsActionRow(title: "Edit Profiles…", icon: "slider.horizontal.3", color: .secondary) {
                    openProfileSettings()
                }
            }
        }
        .padding(16)
        .frame(width: 320)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(colorScheme == .light ? Color.white.opacity(0.4) : Color.black.opacity(0.3))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(.ultraThinMaterial)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(
                    LinearGradient(colors: [Color.primary.opacity(0.15), Color.primary.opacity(0.02)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.75
                )
        )
        .stealthModeWindow(isStealthMode: isStealthMode)
    }

    private func openProfileSettings() {
        isPresented = false
        (NSApp.delegate as? AppDelegate)?.showSettings(tabIdentifier: SettingsView.SettingsTab.interviewSetup.rawValue)
    }

    private func profileSwitchRow(profile: UserProfile) -> some View {
        Button(action: {
            profileManager.setActiveProfile(id: profile.id)
            isPresented = false
        }) {
            HStack(spacing: 8) {
                Image(systemName: profile.id == profileManager.activeProfile.id ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12))
                    .foregroundStyle(profile.id == profileManager.activeProfile.id ? .statusInfo : .secondary)
                    .frame(width: 16, alignment: .center)
                Text(profile.profileName)
                    .font(.system(size: 13, weight: profile.id == profileManager.activeProfile.id ? .semibold : .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: 235, alignment: .leading)
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundColor(profile.id == profileManager.activeProfile.id ? .primary : .secondary)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(profile.id == profileManager.activeProfile.id ? Color.statusInfo.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(profile.profileName)
        .accessibilityValue(profile.id == profileManager.activeProfile.id ? "Active profile" : "")
        .accessibilityHint("Use this profile for live coaching")
    }
}

@MainActor
struct ControlBarSettingsPopover: View {
    @Environment(\.colorScheme) var colorScheme
    @Binding var isPresented: Bool
    @AppStorage("enableSystemAudio") private var enableSystemAudio: Bool = true
    @AppStorage("isStealthMode") private var isStealthMode: Bool = true
    @ObservedObject private var auth = SupabaseService.shared
    @ObservedObject private var systemAudioStatus = SystemAudioStatus.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.system(size: 14, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 10)

            VStack(alignment: .leading, spacing: 2) {
                toggleRow(
                    title: "System Audio",
                    subtitle: systemAudioSubtitle,
                    subtitleColor: systemAudioStatus.needsAttention ? .brandOrange : .secondary,
                    icon: systemAudioStatus.needsAttention ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    isOn: $enableSystemAudio
                )
                .onChange(of: enableSystemAudio) { _, newValue in
                    Task { @MainActor in
                        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
                        guard newValue else {
                            appDelegate.stopSystemAudioCapture()
                            SystemAudioStatus.shared.setDisabled()
                            return
                        }
                        guard STTService.shared.isListening else {
                            if SystemAudioStatus.hasScreenRecordingPermission() {
                                SystemAudioStatus.shared.setIdle()
                            } else {
                                SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
                            }
                            return
                        }
                        await appDelegate.startSystemAudioCapture()
                    }
                }

                // Surfaced here too so the user doesn't have to open full settings
                // to learn that speaker capture silently failed.
                if systemAudioStatus.needsAttention {
                    Button(action: resolveSystemAudioIssue) {
                        HStack(spacing: 6) {
                            Text(speakerStatusActionLabel)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(Color.brandOrange)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.brandOrange.opacity(0.12))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(Color.brandOrange.opacity(0.2), lineWidth: 0.75)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 6)
                    .padding(.bottom, 4)
                    .accessibilityLabel(systemAudioStatus.state == .permissionRequired
                                        ? "Grant Screen Recording permission"
                                        : "Retry speaker audio")
                    .accessibilityHint("Restores the interviewer audio capture")
                    .help("Restore interviewer audio capture")
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                toggleRow(
                    title: "Stealth Mode",
                    subtitle: isStealthMode ? "Hidden from screen shares" : "Visible in screen shares",
                    // Off is a risk the user should notice, not a neutral state.
                    subtitleColor: isStealthMode ? .statusSuccess : .statusWarning,
                    icon: isStealthMode ? "eye.slash.fill" : "eye.fill",
                    isOn: $isStealthMode
                )
            }
            .animation(.easeInOut(duration: 0.2), value: systemAudioStatus.needsAttention)

            sectionDivider

            // Actions
            VStack(alignment: .leading, spacing: 2) {
                actionRow(title: "Full Settings", icon: "slider.horizontal.3", color: .primary) {
                    guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
                    appDelegate.showSettings()
                }

                #if DEBUG
                actionRow(title: "Preview Meeting Recap", icon: "text.bubble", color: .secondary) {
                    MeetingReportService.shared.showSampleMeetingRecap()
                    NotificationCenter.default.post(name: .showTranscript, object: nil)
                }
                actionRow(title: "Generate Sample Recap", icon: "sparkles", color: .secondary) {
                    MeetingReportService.shared.showSampleMeetingRecap(live: true)
                    NotificationCenter.default.post(name: .showTranscript, object: nil)
                }
                #endif

                actionRow(title: "Quit Meeting Flow", icon: "power", color: .secondary) {
                    NSApplication.shared.terminate(nil)
                }
            }

            sectionDivider

            // Auth-aware sign-in / sign-out
            if auth.isAuthenticated {
                VStack(alignment: .leading, spacing: 2) {
                    if let email = auth.currentUser?.email {
                        Text(email)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .padding(.horizontal, 10)
                            .padding(.bottom, 2)
                    }
                    actionRow(title: "Sign Out", icon: "rectangle.portrait.and.arrow.right", color: .statusDanger) {
                        Task { await SupabaseService.shared.signOut() }
                    }
                }
            } else {
                actionRow(title: "Sign In", icon: "person.crop.circle.badge.plus", color: .brandOrange) {
                    if let appDelegate = NSApp.delegate as? AppDelegate {
                        appDelegate.showAuthGate()
                    }
                }
            }
        }
        // The popover already draws its own material, corner radius and border.
        // A second rounded background + stroke here produced the double border.
        .padding(.horizontal, 8)
        .padding(.vertical, 12)
        .frame(width: 270)
        .stealthModeWindow(isStealthMode: isStealthMode)
    }

    private var sectionDivider: some View {
        Divider()
            .opacity(colorScheme == .light ? 0.3 : 0.12)
            .padding(.vertical, 8)
            .padding(.horizontal, 6)
    }

    private var systemAudioSubtitle: String {
        switch systemAudioStatus.state {
        case .permissionRequired: return "Permission needed"
        case .failed:             return "Capture failed"
        case .degraded:           return "Reconnecting…"
        case .active:             return "Capturing speaker"
        case .disabled:           return "Off"
        default:                  return "Speaker's voice"
        }
    }

    /// Icon column + title/subtitle + switch. Shares its insets with
    /// `SettingsActionRow` so every icon and label in the popover lines up.
    private func toggleRow(
        title: String,
        subtitle: String,
        subtitleColor: Color,
        icon: String,
        isOn: Binding<Bool>
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .center)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Text(subtitle)
                    .font(.system(size: 10.5))
                    .foregroundStyle(subtitleColor)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .controlSize(.small)
                .accessibilityLabel(title)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
    }
    
    private func actionRow(title: String, icon: String, color: Color, action: @escaping () -> Void) -> some View {
        SettingsActionRow(title: title, icon: icon, color: color, action: action)
    }

    private func resolveSystemAudioIssue() {
        if systemAudioStatus.state == .permissionRequired {
            if SystemAudioStatus.requestScreenRecordingPermission() {
                SystemAudioStatus.shared.setIdle()
            } else {
                SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
            }
            return
        }

        guard STTService.shared.isListening else {
            SystemAudioStatus.shared.setIdle()
            return
        }

        Task { @MainActor in
            await (NSApp.delegate as? AppDelegate)?.startSystemAudioCapture()
        }
    }

    private var speakerStatusActionLabel: String {
        switch systemAudioStatus.state {
        case .permissionRequired:
            return "Screen Recording permission needed"
        case .degraded:
            return "Reconnecting speaker audio…"
        default:
            return "Retry speaker capture"
        }
    }
}

struct SettingsActionRow: View {
    let title: String
    let icon: String
    let color: Color
    let action: () -> Void
    
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 12))
                    .frame(width: 16, alignment: .center)
                Text(title)
                    .font(.system(size: 13, weight: .medium))
                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(color)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.primary.opacity(isHovered ? (colorScheme == .dark ? 0.08 : 0.045) : 0))
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(isHovered ? 0.06 : 0), lineWidth: 0.5)
                    }
            )
            .contentShape(Rectangle())
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: isHovered)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint("Activates \(title.lowercased())")
        .onHover { h in
            isHovered = h
        }
    }
}

// MARK: - Native Cursor Tracking - Moved to View+Cursor.swift


#Preview {
    ControlBarView(isTranscriptVisible: false)
        .padding()
}


// MARK: - ControlBarDensity

/// How much of the bar fits at a given width.
///
/// The bar used to switch from fully labelled to icon-only at a single 900pt
/// cut-off, so a window only slightly narrower than its 920pt default looked
/// like a different app: "Start" instead of "Start Meeting", icons with no text,
/// no profile name. It now gives things up one at a time, cheapest first:
/// the profile name (the widest optional item), then the action labels, then
/// the elapsed time. The widths come from measuring the bar in a running
/// meeting, where its widest state (Stop, timer, Pause) needs about 920pt with
/// everything and about 830pt without the profile name.
enum ControlBarDensity: Hashable, Sendable {
    /// Everything: labels, profile name, elapsed time.
    case full
    /// Labels and elapsed time stay; the profile shows as an icon.
    case balanced
    /// Icon-only buttons, elapsed time kept.
    case compact
    /// The narrowest bar: icon-only and no elapsed time.
    case minimal

    static let fullMinimumWidth: CGFloat = 900
    static let balancedMinimumWidth: CGFloat = 840
    static let compactMinimumWidth: CGFloat = 680

    init(width: CGFloat) {
        switch width {
        case Self.fullMinimumWidth...: self = .full
        case Self.balancedMinimumWidth...: self = .balanced
        case Self.compactMinimumWidth...: self = .compact
        default: self = .minimal
        }
    }

    var showsProfileName: Bool { self == .full }
    var showsActionLabels: Bool { self == .full || self == .balanced }
    var showsElapsedTime: Bool { self != .minimal }
}
