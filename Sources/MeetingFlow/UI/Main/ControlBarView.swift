import SwiftUI
import AppKit

// MARK: - ControlBarView

@MainActor
struct ControlBarView: View {
    let isTranscriptVisible: Bool
    @State private var barWidth: CGFloat = OverlayWindowLayout.defaultWidth
    /// What fits depends on the meeting state too: a live bar adds Stop, the
    /// timer and Pause, and at the standard width its labels overflowed and
    /// clipped the logo and the gear.
    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue
    private var isRefinedLayout: Bool { OverlayLayoutStyle.resolve(layoutRaw) == .refined }
    private var density: ControlBarDensity { ControlBarDensity(width: densityWidth, isLive: sttService.isListening) }
    /// With only the bar showing, the window is sized to the bar's full
    /// content (`OverlayWindowLayout.idleBarOnlyWidth`), so it keeps its full
    /// labels and keycaps instead of reading the narrow panel as "no room".
    ///
    /// Before a meeting, the single-column overlay uses the same layout as the
    /// bar on its own (keycaps, short name). Showing the transcript used to
    /// swap keycaps for a long profile name, and every button jumped sideways.
    ///
    /// The presets are 600-760pt wide and every label and keycap stays: the bar
    /// is built to fit 600 (see `ControlBarFitTests`), so the density never
    /// steps down on width. Only the profile name gives way (it truncates).
    private var densityWidth: CGFloat {
        max(barWidth, OverlayWindowLayout.defaultWidth)
    }
    /// Icon-only buttons (the labels no longer fit).
    private var isCompact: Bool { !density.showsActionLabels }
    private var showsElapsedTime: Bool { density.showsElapsedTime }
    /// Shortcut keycaps inside the buttons, when the bar has room for them.
    private var showsKeycaps: Bool { ControlBarDensity.showsKeycaps(width: densityWidth, isLive: sttService.isListening) }
    /// In a meeting the keycaps take the profile name's room: the name is the
    /// least needed thing mid-call, and the chip still shows the profile icon.
    /// Screen sits on the signed-in bar before a meeting (in one, it is in the
    /// live bar). It takes the profile name's room, so the keycaps stay; the
    /// name is in the chip's tooltip and popover.
    private var barHoldsOverlayTools: Bool { authService.isAuthenticated && !sttService.isListening }

    private var showsProfileName: Bool {
        !isRefinedLayout && density.showsProfileName && !(sttService.isListening && showsKeycaps) && !barHoldsOverlayTools
    }
    @ObservedObject private var sttService = STTService.shared
    @ObservedObject private var stopConfirmation = StopMeetingConfirmation.shared
    @ObservedObject private var hints = ShortcutHintState.shared
    @ObservedObject private var authService = SupabaseService.shared
    @ObservedObject private var profileManager = ProfileManager.shared
    @ObservedObject private var liveAssist = LiveAssistService.shared
    /// Screen shows only once the plan is known (`isPremiumUser`). The bar did not
    /// observe the plan, so after a launch it stayed without Screen until
    /// something else redrew it.
    @ObservedObject private var subscription = SubscriptionService.shared
    @ObservedObject private var systemAudioStatus = SystemAudioStatus.shared
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showProfilePopover = false
    @State private var showSettingsPopover = false
    @State private var isHoveringProfile = false
    @State private var isHoveringSettings = false
    @State private var isHoveringStart = false
    @ObservedObject private var captureVM = ScreenCaptureViewModel.shared
    @State private var startButtonSize = CGSize(width: 150, height: 32)
    @State private var isHoveringSignIn = false
    @State private var isHoveringMinimize = false
    @State private var isHoveringStop = false
    @State private var isStartingMeeting = false
    @State private var showInterviewPreflight = false
    /// The live bar's "···" (it opens the settings popover).
    @State private var isHoveringMore = false
    @AppStorage("isControlBarMinimized") private var isMinimized: Bool = false

    var body: some View {
        Group {
            if isMinimized {
                minimizedBar
            } else {
                expandedBar
            }
        }
        .onGeometryChange(for: CGFloat.self) { geometry in
            geometry.size.width
        } action: { width in
            barWidth = width
        }
        .animation(Self.minimizeAnimation, value: isMinimized)
        // "Start" on a calendar event: the same start check as the button.
        .onReceive(NotificationCenter.default.publisher(for: .startMeetingRequested)) { _ in
            guard !sttService.isListening else { return }
            // The start check hangs off the full bar's button.
            isMinimized = false
            toggleMeeting()
        }
        // ⌥⌘G: the first press opens the start check, the second one starts.
        .onReceive(NotificationCenter.default.publisher(for: .startMeetingShortcutPressed)) { _ in
            guard !sttService.isListening else { return }
            if showInterviewPreflight {
                showInterviewPreflight = false
                startMeeting()
            } else {
                isMinimized = false
                toggleMeeting()
            }
        }
    }

    /// Matches the native panel's frame animation (duration and ease), so the
    /// bar's content and the window edge move as one surface. A spring here
    /// ran longer than the window and visibly lagged or clipped against it.
    static let minimizeAnimation = OverlayMotion.surface(OverlayWindowLayout.frameAnimationDuration)

    // MARK: - Minimized Pill

    /// Diameter of every circle in the pill. With `pillInset` on each side it
    /// fills the 36 pt pill exactly, so the circles sit concentric with its
    /// 18 pt ends instead of floating in a wider oval of empty glass.
    private static let pillControlSize: CGFloat = 28
    private static let pillInset: CGFloat = 4
    /// The pause and stop circles sit inside the live capsule, which is one
    /// control tall, so they are smaller by its inset on each side.
    private static let capsuleInset: CGFloat = 3
    private static let capsuleControlSize: CGFloat = pillControlSize - 2 * capsuleInset

    /// Ultra-compact pill: logo, the live meeting (when one is running), expand.
    private var minimizedBar: some View {
        HStack(spacing: Self.pillInset) {
            // App logo. Its backplate is `size + 12`, i.e. `pillControlSize`.
            BarLogoView(size: Self.pillControlSize - 12)

            if sttService.isListening {
                liveCapsule
                PillGroupDivider()
            }

            // Expand. A blocked speaker source turns it into an attention badge
            // rather than adding a third circle the pill has no room for; either
            // way the click expands the bar, where the banner explains it.
            PillGlyphButton(
                systemName: needsAttention ? "exclamationmark" : "arrow.up.left.and.arrow.down.right",
                size: needsAttention ? 12 : 11,
                weight: needsAttention ? .black : .semibold,
                tint: needsAttention ? Color.brandOrange : nil,
                hasRestingFill: true,
                help: needsAttention ? "Screen Recording access needed — expand to fix" : "Expand Meeting Flow",
                label: needsAttention ? "Screen Recording access needed. Expand Meeting Flow" : "Expand Meeting Flow",
                action: toggleMinimize
            )
        }
        .padding(Self.pillInset)
        // Minimizing hides the transcript too, so the native panel is always
        // exactly the pill (`OverlayWindowLayout.minimizedWidth(isLive:)`).
        .frame(
            maxWidth: .infinity,
            minHeight: OverlayWindowLayout.visibleBarHeight(isMinimized: true),
            maxHeight: OverlayWindowLayout.visibleBarHeight(isMinimized: true),
            alignment: .center
        )
        // The pill itself had no edge of its own (only the buttons inside it
        // did), so it blended into whatever sat behind it.
        .controlBarEdge(Capsule(), isHovered: false)
        // Press and drag anywhere that isn't a button to move the pill.
        .movesWindowOnDrag()
        // Double-clicking anywhere on the pill also brings the overlay back.
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: toggleMinimize)
        .transition(.opacity.combined(with: .scale(scale: 0.92)))
    }

    /// The running meeting as one tinted capsule — status, pause, stop — so it
    /// reads as a single object beside the logo and the expand button.
    /// Orange while paused or when an answer is waiting, red while recording.
    private var liveCapsule: some View {
        let isAmber = sttService.isPaused || liveAssist.hasUnseenAnswer
        let tint = isAmber ? Color.brandOrange : Color.statusDanger
        return HStack(spacing: 4) {
            // Elapsed time stays reachable while minimized. Collapsing the bar
            // used to remove it, leaving a dot that said "recording" and nothing
            // else.
            HStack(spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 6, height: 6)
                    .shadow(color: tint.opacity(0.8), radius: 3)
                    .symbolEffect(.pulse, isActive: !reduceMotion && !sttService.isPaused)
                if let startedAt = sttService.listeningStartedAt {
                    MeetingElapsedLabel(startedAt: startedAt)
                }
            }
            .allowsHitTesting(false)
            // Takes up the spare width, so the capsule's insets stay even
            // however long the timer reads.
            .frame(maxWidth: .infinity)

            // Same action as the expanded bar's Pause button, so a minimized
            // meeting can be paused without bringing the overlay back.
            PillGlyphButton(
                systemName: sttService.isPaused ? "play.fill" : "pause.fill",
                size: 10,
                diameter: Self.capsuleControlSize,
                hasRestingFill: true,
                help: sttService.isPaused
                    ? "Resume listening to the meeting (\(MeetingShortcut.pauseLabel))"
                    : "Pause audio capture (\(MeetingShortcut.pauseLabel))",
                label: sttService.isPaused ? "Resume listening" : "Pause listening",
                action: togglePauseFromPill
            )

            // Solid red at rest, as the stop action is the one thing here that
            // ends the meeting; it switches to a check while it waits for the
            // confirming second click.
            Button(action: stopMeetingFromPill) {
                Image(systemName: stopConfirmation.isArmed ? "checkmark" : "stop.fill")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: Self.capsuleControlSize, height: Self.capsuleControlSize)
                    .background(Circle().fill(Color.destructiveAction.opacity(isHoveringStop ? 1 : 0.92)))
                    .overlay(StopCountdownRing(isArmed: stopConfirmation.isArmed))
                    .contentShape(Circle())
            }
            .buttonStyle(PillPressStyle())
            .onHover { isHoveringStop = $0 }
            .animation(OverlayMotion.hover, value: isHoveringStop)
            .help(stopConfirmation.isArmed ? "Click again to end the meeting" : "Stop meeting (asks to confirm)")
            .accessibilityLabel(stopConfirmation.isArmed ? "Confirm ending the meeting" : "Stop meeting")
        }
        .padding(.leading, 10)
        .padding(.trailing, Self.capsuleInset)
        .frame(height: Self.pillControlSize)
        .background(Capsule().fill(tint.opacity(0.16)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.75))
        .animation(.easeOut(duration: 0.2), value: isAmber)
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
    }

    private var needsAttention: Bool { systemAudioStatus.state == .permissionRequired }

    private func togglePauseFromPill() {
        if sttService.isPaused {
            sttService.resumeListening()
        } else {
            sttService.pauseListening()
        }
    }

    /// Stop from the minimized pill. Routes through the same `MeetingPipeline.finish()`
    /// as every other stop entry point so the report is still produced.
    private func stopMeetingFromPill() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        guard stopConfirmation.request(settle: StopMeetingConfirmation.pointerSettle) else { return }
        appDelegate.meetingPipeline.finish()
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
    /// Refined (idle and live): the bar is its own floating pill that hugs its
    /// buttons above any separate card (UnifiedView draws the card below it).
    private var isFloatingPill: Bool {
        isRefinedLayout
    }

    @ViewBuilder
    private var expandedBar: some View {
        if isFloatingPill {
            let pillHeight = OverlayWindowLayout.refinedPillHeight
            controlBarContent
                .padding(.horizontal, 5)
                // Hugs its buttons: no empty stretch in the middle.
                .fixedSize(horizontal: true, vertical: false)
                .frame(height: pillHeight)
                // The drag lane sits behind the buttons and above the glass, so
                // the pill's gaps move the window...
                .movesWindowOnDragGesture()
                .clipShape(Capsule())
                .meetingFlowOverlayGlass(cornerRadius: pillHeight / 2)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.75).allowsHitTesting(false))
                .padding(.top, 1)
                .padding(.bottom, 5)
                .frame(maxWidth: .infinity)
                // ...and so does the empty space on either side of it. (No
                // clear SwiftUI shape here: it would take the click before the
                // drag lane behind it.)
                .movesWindowOnDragGesture()
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
        } else {
            classicExpandedBar
        }
    }

    private var classicExpandedBar: some View {
        controlBarContent
            .padding(.horizontal, 4)
            .frame(
                maxWidth: .infinity,
                minHeight: OverlayWindowLayout.visibleBarHeight(isMinimized: false),
                maxHeight: OverlayWindowLayout.visibleBarHeight(isMinimized: false),
                alignment: .leading
            )
            // Press and drag anywhere that isn't a button to move the overlay.
            .movesWindowOnDrag()
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
    }

    /// Gap between bar items. The live bar (Stop, timer, Pause, full labels) is
    /// as wide as the 880pt panel allows, and at 8pt gaps its minimum width
    /// came out a few points over it: the overflow was centred, so the whole bar
    /// sat ~3pt left of its padding until a Show/Hide Transcript resize pinned
    /// the surface to the window, then slid back — a visible side-to-side shift
    /// on every toggle. Keep the live minimum comfortably inside the panel.
    private static let itemSpacing: CGFloat = 2.5
    static let liveItemSpacing: CGFloat = 4
    static let refinedItemSpacing: CGFloat = 5
    /// Screen is the bar's widest-reaching action (area, window or full
    /// screen), so its capsule is a little wider than its neighbours (9pt).
    static let screenButtonPadding: CGFloat = 5

    private var controlBarContent: some View {
        Group {
            if #available(macOS 26.0, *) {
                // 0: only shapes that overlap blend. At 8, any two glass circles
                // within 8pt of each other (the Large text and Key points toggles,
                // 4pt apart) were drawn joined by a liquid bridge.
                GlassEffectContainer(spacing: 0) {
                    controlBarContentBody
                }
            } else {
                controlBarContentBody
            }
        }
    }

    /// During a meeting the bar carries only what the interview needs; New
    /// Session, the profile and settings wait in "···" (see `liveBarContent`).
    @ViewBuilder
    private var controlBarContentBody: some View {
        if sttService.isListening && authService.isAuthenticated && !isStartingMeeting {
            liveBarContent
        } else {
            idleBarContent
        }
    }

    /// The idle bar's gap between items. The compact presets have no room to
    /// spare, so it stays tight there; wider overlays open it up to 8pt (the
    /// stretching Show and Screen buttons absorb whatever the gaps don't use).
    private var idleItemSpacing: CGFloat {
        min(8, max(Self.itemSpacing, Self.itemSpacing + (barWidth - 620) * 0.03))
    }

    /// Show and Screen stretch only when both are on the bar in Classic.
    private var stretchesIdleActions: Bool {
        !isRefinedLayout && barHoldsOverlayTools && ScreenCaptureViewModel.shared.isPremiumUser
    }

    private var idleBarContent: some View {
        HStack(spacing: isRefinedLayout ? Self.refinedItemSpacing : idleItemSpacing) {
            // App logo (14pt glyph -> 26pt backplate in Refined for 4pt pill clearance).
            BarLogoView(size: isRefinedLayout ? 14 : 16)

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
                        .padding(.horizontal, isRefinedLayout ? 10 : 12)
                        // Same height as Start Meeting, which takes this
                        // slot once signed in, so the bar doesn't change
                        // height when the user signs in.
                        .padding(.vertical, isRefinedLayout ? 0 : 5)
                        .frame(height: isRefinedLayout ? 26 : nil)
                        .background(
                            ZStack {
                                Capsule().fill(Color.brandOrange)
                                Capsule().fill(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(isHoveringSignIn ? 0.22 : 0.16),
                                            .clear,
                                            Color.black.opacity(0.10)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                            }
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isHoveringSignIn ? 0.55 : 0.42),
                                        Color.white.opacity(0.06),
                                        Color.black.opacity(0.18)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                        )
                        .foregroundColor(.white)
                        .shadow(color: Color.brandOrange.opacity(isHoveringSignIn ? 0.32 : 0.20),
                                radius: isHoveringSignIn ? 6 : 2,
                                y: isHoveringSignIn ? 3 : 2)
                        .scaleEffect(isHoveringSignIn ? 1.02 : 1.0)
                        .animation(OverlayMotion.hover, value: isHoveringSignIn)
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .onHover { h in isHoveringSignIn = h }
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("Sign in")
                    .accessibilityHint("Opens the Meeting Flow sign-in window")
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                } else {
                    // Start/Stop Meeting Button
                    Button(action: toggleMeeting) {
                        HStack(spacing: 5) {
                            if isStartingMeeting {
                                ProgressView()
                                    .controlSize(.small)
                                    .scaleEffect(0.7)
                                    .frame(width: 14, height: 14)
                            } else {
                                Image(systemName: sttService.isListening ? "stop.circle.fill" : "play.circle.fill")
                                    .font(.system(size: 14, weight: .bold))
                                    .symbolEffect(.bounce, value: isHoveringStart && !reduceMotion)
                            }
                            meetingActionLabel
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                            if showsKeycaps && !sttService.isListening && !isStartingMeeting {
                                Keycap(ShortcutCatalog.label("startStop"), tone: hints.isShowing ? .hintOnAccent : .onAccent)
                            }
                        }
                        .frame(minWidth: stretchesIdleActions ? 150 : nil)
                        .padding(.horizontal, isRefinedLayout ? 9 : 7)
                        .padding(.vertical, isRefinedLayout ? 0 : 5)
                        .frame(height: isRefinedLayout ? 26 : nil)
                        .background(
                            ZStack {
                                Capsule().fill(sttService.isListening ? Color.destructiveAction : Color.brandOrange)
                                // Light from above, a touch of depth below; the
                                // top brightens on hover.
                                Capsule().fill(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(isHoveringStart ? 0.22 : 0.16),
                                            .clear,
                                            Color.black.opacity(0.10)
                                        ],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                MeetingButtonSheen(isActive: isHoveringStart && !reduceMotion)
                                if sttService.isListening {
                                    StopCountdownFill(isArmed: stopConfirmation.isArmed)
                                }
                            }
                            .clipShape(Capsule())
                        )
                        // Inset hairline: bright where the light hits, a faint
                        // dark edge below. A flat 0.5pt white stroke straddled
                        // the edge and read as a ragged halo on the glass.
                        .overlay(
                            Capsule().strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(isHoveringStart ? 0.55 : 0.42),
                                        Color.white.opacity(0.06),
                                        Color.black.opacity(0.18)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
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
                    .accessibilityLabel(isStartingMeeting ? "Starting meeting" : (sttService.isListening ? (stopConfirmation.isArmed ? "Confirm ending the meeting" : "Stop Meeting") : "Start Meeting"))
                    .accessibilityHint(sttService.isListening ? "Stops the current meeting session" : "Starts a new meeting session")
                    // No tooltip while the readiness check is open: it floated
                    // over the top of that popover.
                    .help(showInterviewPreflight ? "" : sttService.isListening
                          ? (stopConfirmation.isArmed
                             ? "Click again to end the meeting and build the report"
                             : "Stop the meeting and build the report (asks to confirm; \(MeetingShortcut.startStopLabel) twice)")
                          : "Start a meeting (\(MeetingShortcut.startStopLabel))")
                    .shortcutHint("startStop", inline: sttService.isListening || showsKeycaps)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { startButtonSize = $0 }
                    .transition(.opacity.combined(with: .scale(scale: 0.95)))
                    .popover(
                        isPresented: $showInterviewPreflight,
                        attachmentAnchor: .rect(.rect(PreflightPopoverAnchor.rect(forButtonSize: startButtonSize))),
                        arrowEdge: .bottom
                    ) {
                        InterviewPreflightView(
                            isPresented: $showInterviewPreflight,
                            service: .shared,
                            onStart: startMeeting
                        )
                        .followsStealthMode()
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
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }

            // No New Session here: starting a meeting begins a fresh one, and
            // the overlay's trash clears the transcript (with undo).

            // Outside a meeting Screen lives on the bar too; Large text and Glance
            // are meeting tools and join the bar only in a meeting.
            if isRefinedLayout {
                Color.clear.frame(width: 0, height: 1)
            }
            if barHoldsOverlayTools {
                if ScreenCaptureViewModel.shared.isPremiumUser {
                    // A refusal ("Start a meeting first") is said on the button
                    // that was pressed, not in a badge across the window.
                    let refusal = captureVM.captureStatusIsNotice ? captureVM.captureStatus : nil
                    if isRefinedLayout && refusal == nil {
                        liveCameraButton
                    } else {
                        ControlActionButton(
                            title: refusal ?? "Screen",
                            icon: refusal == nil ? "camera.viewfinder" : "video.slash",
                            fillsWidth: !isRefinedLayout,
                            horizontalPadding: Self.screenButtonPadding
                        ) {
                            ScreenCaptureViewModel.shared.beginCapture()
                        }
                        .animation(.easeOut(duration: 0.15), value: refusal)
                        .help("Read the screen: drag an area, click a window, or F for full screen (\(MeetingShortcut.captureLabel))")
                    }
                }
            }

            // Transcript visibility
            // Answer-ready cue. An answer takes ten to twenty seconds, and
            // watching a blank panel for that is worse than not looking at
            // all — so the overlay can stay closed and this says when there
            // is something in it. It sits on the icon, inside the button: a dot
            // hung off the button's corner was half hidden behind the glass edge.
            controlButton(
                title: isTranscriptVisible ? "Hide" : "Show",
                titleVariants: ["Show", "Hide"],
                icon: isTranscriptVisible ? "text.bubble.fill" : "text.bubble",
                helpText: "\(isTranscriptVisible ? "Hide" : "Show") the live transcript and AI answers (\(ShortcutCatalog.label("toggle")))",
                badge: liveAssist.hasUnseenAnswer && !isTranscriptVisible ? "An AI answer is ready" : nil,
                keycap: showsKeycaps ? ShortcutCatalog.label("toggle") : nil,
                fillsWidth: stretchesIdleActions
            ) {
                NotificationCenter.default.post(name: .toggleTranscript, object: nil)
            }
            .shortcutHint("toggle", inline: showsKeycaps)
            .animation(.easeInOut(duration: 0.18), value: isTranscriptVisible)

            // Pause keeps the meeting open but stops hearing it: no transcript,
            // no answers, and no credits until it is resumed.
            if sttService.isListening {
                let pauseHelp = sttService.isPaused
                    ? "Resume listening to the meeting (\(MeetingShortcut.pauseLabel))"
                    : "Pause audio capture (\(MeetingShortcut.pauseLabel))"
                // Sized to its label like its neighbours: the overlay has one
                // fixed width, so there is no gap to fill, and a stretched glass
                // capsule drew taller than the other buttons.
                ControlActionButton(
                    title: sttService.isPaused ? "Resume" : "Pause",
                    titleVariants: ["Pause", "Resume"],
                    icon: sttService.isPaused ? "play.fill" : "pause.fill",
                    showsTitle: !isCompact,
                    keycap: showsKeycaps ? MeetingShortcut.pauseLabel : nil
                ) {
                    if sttService.isPaused {
                        sttService.resumeListening()
                    } else {
                        sttService.pauseListening()
                    }
                }
                .help(pauseHelp)
                .accessibilityHint(pauseHelp)
                .shortcutHint("pause", inline: showsKeycaps)
                // Wins the free space over the spacer that follows, which
                // otherwise splits it and leaves the gap half-filled.
                .layoutPriority(1)
                .transition(.opacity.combined(with: .scale(scale: 0.95)))
            }

            // Show and Screen share the bar's spare width (they stretch), so
            // there is no hole before the trailing cluster; only a small gap
            // separates the clusters. Without both of them (signed out, still
            // connecting, or no Screen) Show alone would balloon across the bar,
            // so the old flexible gap stays instead.
            if isRefinedLayout {
                Color.clear.frame(width: 0, height: 1)
            } else if stretchesIdleActions {
                Color.clear.frame(width: 6, height: 1)
            } else {
                Spacer(minLength: 0)
            }

            // (No divider here: at the 600pt preset the bar has no points to
            // spare, and the spacer already separates the two clusters.)

            // Ready / Writing / Offline, in the bar: it used to take a row of its
            // own under it.
            BarStatusChip()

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

            // Minimize / collapse button (Refined omits Minimize from the floating pill)
            if !isRefinedLayout {
                minimizeButton
            }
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
                .foregroundStyle(isHoveringMinimize ? OverlayInk.primary(colorScheme) : OverlayInk.secondary(colorScheme))
                .frame(width: 22, height: 22)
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
        // Short labels in every density: the button's colour and icon already
        // say "meeting", and the shorter bar leaves the call more room.
        if sttService.isListening { return "Stop" }
        return "Start"
    }

    /// While a meeting runs, Stop and its confirmation sit in one ZStack so the
    /// button keeps the wider label's width — the live bar has no room to grow.
    @ViewBuilder
    private var meetingActionLabel: some View {
        if sttService.isListening && !isStartingMeeting {
            let armed = stopConfirmation.isArmed
            let showsKey = hints.isShowing
            ZStack {
                Text(meetingActionTitle).opacity(armed || showsKey ? 0 : 1)
                Text(isCompact ? "Sure?" : "End now?").opacity(armed && !showsKey ? 1 : 0)
                // ⌥⌘ held: the key takes the label's place. Instant — it is
                // keyboard-driven and seen many times a day.
                Keycap(ShortcutCatalog.label("startStop"), tone: .hintOnAccent).opacity(showsKey ? 1 : 0)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: armed)
        } else {
            Text(meetingActionTitle)
        }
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
            // A stray click must not end the interview: the first press only
            // arms, the second confirms (see `StopMeetingConfirmation`).
            guard stopConfirmation.request(settle: StopMeetingConfirmation.pointerSettle) else { return }
            // Snapshotting, report generation and teardown all live in
            // `MeetingPipeline.finish()` so the menu-bar stop behaves identically.
            appDelegate.meetingPipeline.finish()
        } else {
            showInterviewPreflight = true
        }
    }

    private func startMeeting() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        guard !isStartingMeeting, !sttService.isListening else { return }

        isStartingMeeting = true
        Task { @MainActor in
            let started = await appDelegate.meetingPipeline.start()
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
        badge: String? = nil,
        keycap: String? = nil,
        fillsWidth: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        ControlActionButton(title: title, titleVariants: titleVariants, icon: icon, fillsWidth: fillsWidth,
                            showsTitle: !isCompact, badge: badge, keycap: keycap, action: action)
            .help(helpText)
            .accessibilityLabel(badge.map { "\(title), \($0)" } ?? title)
            .accessibilityHint(helpText)
    }

    private var profileChipButton: some View {
        Button(action: toggleProfilePopover) {
            HStack(spacing: 5) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(OverlayInk.primary(colorScheme))

                if showsProfileName {
                    Text(profileManager.activeProfile.profileName)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(OverlayInk.primary(colorScheme))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        // Cap, don't fix. A hard 140pt frame still reserved the full
                        // width for a short name like "Default Profile", padding the
                        // chip with dead space and widening the gap in the middle of
                        // the bar. The cap is what actually keeps an unusually long
                        // name from pushing the trailing controls off the panel.
                        //
                        // With keycaps showing, the idle bar is already within a few
                        // points of the 880pt panel; a 140pt name pushed it over, and
                        // overflow is centred, so BOTH ends (logo and collapse button)
                        // were clipped. The name takes a smaller cap then, and the
                        // lowest priority so it gives way before any button does.
                        .frame(maxWidth: showsKeycaps ? 80 : 140, alignment: .leading)
                        .layoutPriority(-1)
                }

                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(OverlayInk.secondary(colorScheme))
            }
            .padding(.horizontal, isRefinedLayout ? 7 : 4)
            .padding(.vertical, isRefinedLayout ? 0 : 5)
            .frame(height: isRefinedLayout ? 26 : nil)
            // Flat quiet fill (no glass): the bar's secondary buttons sit back
            // so Start / Stop stays the one loud thing.
            .background(Capsule().fill(OverlayInk.quietFill(colorScheme, hovered: isHoveringProfile)))
        }
        .buttonStyle(.plain)
        .controlBarEdge(Capsule(), isHovered: isHoveringProfile)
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
            // A solid gear at 50% grey blurred into a faded flower on the light
            // glass. The system symbol keeps its crisp teeth and hole at this size.
            // In Refined, both idle and live bars share the same 26pt outline gear.
            let gearSize: CGFloat = isRefinedLayout ? 26 : 24
            Image(systemName: isRefinedLayout ? "gearshape" : "gearshape.fill")
                .font(.system(size: isRefinedLayout ? 12.5 : 13, weight: isRefinedLayout ? .bold : .semibold))
                .foregroundStyle(OverlayInk.primary(colorScheme))
                .animation(.easeOut(duration: 0.12), value: isHoveringSettings)
                .frame(minWidth: gearSize, minHeight: gearSize)
                .background(Circle().fill(OverlayInk.quietFill(colorScheme, hovered: isHoveringSettings)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controlBarEdge(Circle(), isHovered: isHoveringSettings)
        .help("Quick settings")
        .accessibilityLabel("Settings")
        .accessibilityHint("Opens settings menu")
    }
}

/// "Ready" (or Writing / Offline) as a small dot and a label in the bar, in
/// place of the status row that used to sit under it. Its own view, so only
/// the chip re-renders while an answer streams.
private struct BarStatusChip: View {
    @ObservedObject private var responseManager = ResponseManager.shared
    @Environment(\.colorScheme) private var colorScheme

    private var state: (label: String, dot: Color) {
        if responseManager.isGenerating { return ("Writing", Color.statusInfo) }
        if !responseManager.isOnline { return ("Offline", Color.statusDanger) }
        return ("Ready", Color.statusSuccess)
    }

    var body: some View {
        let state = state
        // "Ready" says nothing: the chip appears only for Writing and Offline.
        if state.label != "Ready" {
        HStack(spacing: 4) {
            Circle()
                .fill(state.dot)
                .frame(width: 6, height: 6)
            Text(state.label)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(OverlayInk.secondary(colorScheme))
                .lineLimit(1)
        }
        .fixedSize()
        .animation(.easeOut(duration: 0.15), value: state.label)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(state.label)")
        }
    }
}

/// Press feedback for the pill's circles: a small dip on mouse-down, so the
/// click registers before the panel starts resizing.
private struct PillPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

/// A flat icon button for the pill: no resting fill, so the row reads as one
/// toolbar. Hover fades a circle in, and `isSelected` draws the ring the full
/// bar's active tool uses. A `tint` (the attention state) colours glyph and fill.
private struct PillGlyphButton: View {
    let systemName: String
    var size: CGFloat = 11
    var weight: Font.Weight = .semibold
    var tint: Color? = nil
    var diameter: CGFloat = 28
    /// A faint disc at rest, as the full bar's circular buttons have.
    var hasRestingFill = false
    let help: String
    let label: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: size, weight: weight))
                .foregroundStyle(tint.map(AnyShapeStyle.init)
                                 ?? AnyShapeStyle(.primary.opacity(isHovered ? 1 : 0.8)))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: diameter, height: diameter)
                .background(Circle().fill((tint ?? Color.primary).opacity(fillOpacity)))
                .controlBarEdge(Circle(), isHovered: isHovered)
                .contentShape(Circle())
        }
        .buttonStyle(PillPressStyle())
        .onHover { isHovered = $0 }
        .animation(OverlayMotion.hover, value: isHovered)
        .help(help)
        .accessibilityLabel(label)
    }

    private var fillOpacity: Double {
        if tint != nil { return isHovered ? 0.26 : 0.18 }
        if hasRestingFill { return isHovered ? 0.2 : 0.12 }
        return isHovered ? 0.12 : 0
    }
}

/// Hairline between the pill's groups, like the toolbar's section dividers.
private struct PillGroupDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.16))
            .frame(width: 1, height: 16)
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}

/// The logo is a drag handle like the rest of the bar (see `movesWindowOnDrag`).
/// The mark itself takes the hit-test, so the bar's background lane can't see a
/// press on it; it carries its own lane over its footprint.
private struct BarLogoView: View {
    let size: CGFloat

    /// Matches `AppLogoMarkView`'s circular backplate (`size + 12`), so the
    /// drag hit-region lines up with what is actually drawn on screen.
    private var footprint: CGFloat { size + 12 }

    var body: some View {
        AppLogoMarkView(size: size)
            .overlay(
                WindowDragLane()
                    .frame(width: footprint, height: footprint)
            )
            .help("Drag to move")
            .accessibilityLabel("Meeting Flow")
            .accessibilityHint("Drag to move the control bar")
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

/// A hairline edge for glass controls. Glass over a mid-tone wallpaper had
/// almost no outline, so the buttons' shapes dissolved into the bar; this
/// catches light along the top and fades out below, brightening on hover.
private extension View {
    func controlBarEdge<S: InsettableShape>(_ shape: S, isHovered: Bool) -> some View {
        overlay {
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isHovered ? 0.34 : 0.22),
                            Color.white.opacity(0.04)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
                .allowsHitTesting(false)
        }
    }
}

/// Orange answer-ready dot. The ring is bright so the dot holds its own on
/// both light and dark glass, where plain orange on orange-brown vanished.
private struct NotificationDot: View {
    var body: some View {
        Circle()
            .fill(Color.brandOrange)
            .frame(width: 9, height: 9)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.95), lineWidth: 1.5))
            .shadow(color: Color.brandOrange.opacity(0.6), radius: 3)
            .accessibilityHidden(true)
    }
}

/// A soft ring that breathes around the idle Start Meeting button.
private struct StartMeetingHalo: View {
    let isActive: Bool
    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue
    @State private var expanded = false

    private var isRefined: Bool { OverlayLayoutStyle.resolve(layoutRaw) == .refined }

    var body: some View {
        // Grows by padding rather than scaling, so the ring keeps an even
        // line width and a true capsule shape; scaling stretched it 1.45x
        // taller than the bar, which clipped it into a boxy outline.
        Capsule()
            .stroke(Color.brandOrange.opacity(expanded ? 0 : 0.40), lineWidth: 1.5)
            .padding(expanded ? (isRefined ? -2.5 : -4) : 0)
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
/// Ticks from a main-actor task, not a `TimelineView`. The `TimelineView`
/// content closure is main-actor isolated and passed to a nonisolated SwiftUI
/// parameter, so every redraw ran Swift's dynamic "am I on the main actor?"
/// check. On macOS 27.0.1 that check jumped to a bad address from this
/// timeline's update, crashing the app ~10–50 s into every meeting. A task
/// started by `.task` is already on the main actor, so nothing is checked,
/// and SwiftUI still cancels it when the bar leaves the screen.
struct MeetingElapsedLabel: View {
    let startedAt: Date
    @State private var now = Date()
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Text(Self.formatted(now.timeIntervalSince(startedAt)))
            .font(.system(size: 12, weight: .semibold, design: .monospaced))
            .foregroundStyle(OverlayInk.secondary(colorScheme))
            .monospacedDigit()
            .accessibilityLabel("Meeting running for \(Self.spokenDuration(now.timeIntervalSince(startedAt)))")
            .help("Time elapsed since the meeting started")
            .fixedSize(horizontal: true, vertical: false)
            .task(id: startedAt) {
                while !Task.isCancelled {
                    now = Date()
                    // Wake just after the next whole second, so the counter
                    // turns over in step with the clock.
                    let intoSecond = now.timeIntervalSince(startedAt).truncatingRemainder(dividingBy: 1)
                    try? await Task.sleep(for: .seconds(max(0.05, 1 - intoSecond + 0.01)))
                }
            }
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
    /// Accessibility text for a notification dot drawn on the icon; nil hides it.
    var badge: String? = nil
    /// The shortcut, drawn as a keycap after the label; nil hides it.
    var keycap: String? = nil
    /// Side padding inside the capsule; wider for a primary action.
    var horizontalPadding: CGFloat = 5
    let action: () -> Void

    @State private var isHovered = false
    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue
    @ObservedObject private var hints = ShortcutHintState.shared
    @Environment(\.colorScheme) private var colorScheme

    private var isRefined: Bool { OverlayLayoutStyle.resolve(layoutRaw) == .refined }

    var body: some View {
        Button(action: action) {
            HStack(spacing: isRefined ? 5 : 3) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(OverlayInk.primary(colorScheme))
                    .overlay(alignment: .topTrailing) {
                        if badge != nil {
                            NotificationDot()
                                .offset(x: 5, y: -4)
                                .transition(.scale(scale: 0.4).combined(with: .opacity))
                        }
                    }
                    .animation(.spring(response: 0.32, dampingFraction: 0.7), value: badge != nil)

                if showsTitle {
                    label
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(OverlayInk.primary(colorScheme))
                    if let keycap {
                        Keycap(keycap, tone: hints.isShowing ? .hint : .neutral)
                    }
                }
            }
            .padding(.horizontal, isRefined ? max(horizontalPadding, 8) : horizontalPadding)
            .padding(.vertical, isRefined ? 0 : 5)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: isRefined ? 26 : nil)
            // Flat quiet fill, not glass: only Start / Stop is loud.
            .background(Capsule().fill(OverlayInk.quietFill(colorScheme, hovered: isHovered)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controlBarEdge(Capsule(), isHovered: isHovered)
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
                // Leading-aligned so the word starts where the icon's gap ends
                // in both states: trailing alignment pushed the shorter word
                // ("Hide") about 5pt to the right of "Show", so the label
                // wobbled sideways on every toggle.
                ZStack(alignment: .leading) {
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
        .frame(width: 264)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(colorScheme == .light ? Color.white.opacity(0.4) : Color.black.opacity(0.3))
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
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
                    .frame(maxWidth: .infinity, alignment: .leading)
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
    @AppStorage("isStealthMode") private var isStealthMode: Bool = true
    @AppStorage(STTService.transcribeMicrophoneKey) private var transcribeMicrophone: Bool = true
    @ObservedObject private var systemAudioStatus = SystemAudioStatus.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Settings")
                .font(.system(size: 14, weight: .bold))
                .padding(.horizontal, 10)
                .padding(.top, 2)
                .padding(.bottom, 10)

            VStack(alignment: .leading, spacing: 2) {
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

                toggleRow(
                    title: "Transcribe My Voice",
                    subtitle: transcribeMicrophone ? "You and the speaker" : "Speaker only",
                    subtitleColor: .secondary,
                    icon: transcribeMicrophone ? "text.bubble.fill" : "text.bubble",
                    isOn: $transcribeMicrophone
                )
                .onChange(of: transcribeMicrophone) { _, _ in
                    STTService.shared.refreshTranscriptionConfiguration()
                }
            }
            .animation(.easeInOut(duration: 0.2), value: systemAudioStatus.needsAttention)

            sectionDivider

            // Actions
            VStack(alignment: .leading, spacing: 2) {
                actionRow(title: "Full Settings", icon: "slider.horizontal.3", color: .primary) {
                    guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
                    appDelegate.showSettings()
                }
            }

            // Quit and Sign Out are not here: this popover is opened mid-meeting
            // for the toggles above, and one stray click ended the meeting or the
            // session. Both live in the menu bar item and Settings.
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
            if SystemAudioStatus.requestMissingSpeakerAccess() {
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
            await (NSApp.delegate as? AppDelegate)?.meetingPipeline.startSpeakerCapture()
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

    /// The widths each level needs, measured from the bar's real content
    /// ("Default Profile", the icon row below the bar). Both meeting states
    /// fit everything at the standard overlay width (880).
    static let fullMinimumWidth: CGFloat = 780
    static let balancedMinimumWidth: CGFloat = 680
    static let compactMinimumWidth: CGFloat = 560
    static let liveFullMinimumWidth: CGFloat = 860
    static let liveBalancedMinimumWidth: CGFloat = 760
    static let liveCompactMinimumWidth: CGFloat = 620

    init(width: CGFloat, isLive: Bool = false) {
        let full = isLive ? Self.liveFullMinimumWidth : Self.fullMinimumWidth
        let balanced = isLive ? Self.liveBalancedMinimumWidth : Self.balancedMinimumWidth
        let compact = isLive ? Self.liveCompactMinimumWidth : Self.compactMinimumWidth
        switch width {
        case full...: self = .full
        case balanced...: self = .balanced
        case compact...: self = .compact
        default: self = .minimal
        }
    }

    var showsProfileName: Bool { self == .full }

    /// Keycaps add about 80pt (two caps). Idle: Start + Transcript fit beside
    /// the full bar from 860pt. Live: Transcript + Pause fit from 840pt once
    /// the profile name steps aside (see ControlBarView.showsProfileName).
    static let keycapMinimumWidth: CGFloat = 860
    static let liveKeycapMinimumWidth: CGFloat = 840

    static func showsKeycaps(width: CGFloat, isLive: Bool) -> Bool {
        width >= (isLive ? liveKeycapMinimumWidth : keycapMinimumWidth)
    }
    var showsActionLabels: Bool { self == .full || self == .balanced }
    var showsElapsedTime: Bool { self != .minimal }
}

// MARK: - Stop confirmation countdown

/// Drains left to right across the armed Stop button, so the three seconds the
/// second click has are visible instead of a surprise timeout. Linear, because
/// it is a clock, not a movement; it snaps clear when the stop disarms.
private struct StopCountdownFill: View {
    let isArmed: Bool
    @State private var drained = false

    var body: some View {
        Rectangle()
            .fill(Color.black.opacity(0.22))
            .scaleEffect(x: drained ? 0 : 1, anchor: .trailing)
            .opacity(isArmed ? 1 : 0)
            .allowsHitTesting(false)
            .onChange(of: isArmed, initial: true) { _, armed in
                var reset = Transaction()
                reset.disablesAnimations = true
                withTransaction(reset) { drained = false }
                guard armed else { return }
                withAnimation(.linear(duration: StopMeetingConfirmation.window)) { drained = true }
            }
    }
}

/// The same countdown for the minimized pill's round Stop: a ring that unwinds.
private struct StopCountdownRing: View {
    let isArmed: Bool
    @State private var progress: CGFloat = 0

    var body: some View {
        Circle()
            .trim(from: 0, to: progress)
            .stroke(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(1.5)
            .opacity(isArmed ? 1 : 0)
            .allowsHitTesting(false)
            .onChange(of: isArmed, initial: true) { _, armed in
                var reset = Transaction()
                reset.disablesAnimations = true
                withTransaction(reset) { progress = armed ? 1 : 0 }
                guard armed else { return }
                withAnimation(.linear(duration: StopMeetingConfirmation.window)) { progress = 0 }
            }
    }
}


// MARK: - Live bar

/// The bar while a meeting runs. The competitors' live bars hold three or four
/// things; ours held nine, and New Session, the profile and settings are
/// rarely wanted mid-interview (New Session is a risk there). The bar keeps
/// what a candidate reaches for — answer, read the screen, pause, hide, stop —
/// and the rest sits one click away in "···".
extension ControlBarView {
    @ViewBuilder
    var liveBarContent: some View {
        if isRefinedLayout { refinedLiveBar } else { classicLiveBar }
    }

    /// Refined: the status capsule, Answer, a camera, then Hide, settings and
    /// stop. Reading toggles moved into the answer header, Minimize is gone.
    private var refinedLiveBar: some View {
        HStack(spacing: Self.refinedItemSpacing) {
            LiveMeetingStatusCapsule(sttService: sttService, isAmber: sttService.isPaused || liveAssist.hasUnseenAnswer)
            Color.clear.frame(width: 0, height: 1)
            LiveAnswerButton()
                .shortcutHint("answerNow", inline: true)
            if ScreenCaptureViewModel.shared.isPremiumUser {
                liveCameraButton
            }
            Color.clear.frame(width: 0, height: 1)
            ControlActionButton(
                title: isTranscriptVisible ? "Hide" : "Show",
                titleVariants: ["Hide", "Show"],
                icon: isTranscriptVisible ? "eye.slash" : "eye",
                fillsWidth: false,
                badge: liveAssist.hasUnseenAnswer && !isTranscriptVisible ? "An AI answer is ready" : nil
            ) {
                NotificationCenter.default.post(name: .toggleTranscript, object: nil)
            }
            .help("\(isTranscriptVisible ? "Hide" : "Show") the answers (\(ShortcutCatalog.label("toggle")))")
            .shortcutHint("toggle", inline: true)
            liveSettingsButton
                .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                    ControlBarSettingsPopover(isPresented: $showSettingsPopover)
                }
            liveStopButton
        }
    }

    private var liveCameraButton: some View {
        let diameter: CGFloat = isRefinedLayout ? 26 : 28
        return Button { ScreenCaptureViewModel.shared.beginCapture() } label: {
            Image(systemName: "camera.viewfinder")
                .font(.system(size: isRefinedLayout ? 12 : 13, weight: .semibold))
                .foregroundStyle(OverlayInk.primary(colorScheme))
                .frame(minWidth: diameter, minHeight: diameter)
                .background(Circle().fill(OverlayInk.quietFill(colorScheme, hovered: false)))
                .contentShape(Circle())
        }
        .buttonStyle(PillPressStyle())
        .controlBarEdge(Circle(), isHovered: false)
        .help("Read the screen: drag an area, click a window, or F for full screen (\(MeetingShortcut.captureLabel))")
        .shortcutHint("capture", inline: true)
        .accessibilityLabel("Read the screen")
    }

    private var classicLiveBar: some View {
        // The live bar's natural width is ~761pt with its 12pt side padding, a
        // hair over the 760pt overlay; the overflow was centred, so the bar sat
        // ~1pt off until a Hide/Show resize re-pinned it. The live bar's side
        // padding is 8pt (see expandedBar), which leaves ~7pt of slack at 7pt gaps.
        // Status, Answer, Screen, Hide, "···", Stop and Minimize. The logo moved
        // out; only Answer, the action used most, keeps its keycap.
        HStack(spacing: Self.liveItemSpacing) {
            LiveMeetingStatusCapsule(sttService: sttService, isAmber: sttService.isPaused || liveAssist.hasUnseenAnswer)

            Divider()
                .frame(height: 20)
                .opacity(0.55)
                .allowsHitTesting(false)

            // The one thing a candidate does most: answer what was just said.
            // Its colour says whether there is something to answer.
            LiveAnswerButton(fillsWidth: true)
                .shortcutHint("answerNow", inline: true)

            if ScreenCaptureViewModel.shared.isPremiumUser {
                ControlActionButton(
                    title: "Screen",
                    icon: "camera.viewfinder",
                    fillsWidth: true,
                    horizontalPadding: Self.screenButtonPadding
                ) {
                    ScreenCaptureViewModel.shared.beginCapture()
                }
                .help("Read the screen: drag an area, click a window, or F for full screen (\(MeetingShortcut.captureLabel))")
                .shortcutHint("capture", inline: true)
            }

            ControlActionButton(
                title: isTranscriptVisible ? "Hide" : "Show",
                titleVariants: ["Hide", "Show"],
                icon: isTranscriptVisible ? "eye.slash" : "eye",
                fillsWidth: true,
                badge: liveAssist.hasUnseenAnswer && !isTranscriptVisible ? "An AI answer is ready" : nil
            ) {
                NotificationCenter.default.post(name: .toggleTranscript, object: nil)
            }
            .help("\(isTranscriptVisible ? "Hide" : "Show") the answers (\(ShortcutCatalog.label("toggle")))")
            .shortcutHint("toggle", inline: true)

            Divider()
                .frame(height: 20)
                .opacity(0.55)
                .allowsHitTesting(false)

            // How the answer reads, one click away during the meeting (they
            // used to sit on the overlay's own toolbar).
            LiveReadingToggles()

            // Answer, Screen and Hide stretch into the spare width, so the
            // trailing cluster only needs a small gap.
            Color.clear.frame(width: 6, height: 1)

            // Settings straight away: the meeting needs nothing else from here.
            liveSettingsButton
                #if DEBUG
                .onReceive(NotificationCenter.default.publisher(for: .debugOpenLiveMore)) { _ in
                    showSettingsPopover = true
                }
                #endif
                .popover(isPresented: $showSettingsPopover, arrowEdge: .bottom) {
                    ControlBarSettingsPopover(isPresented: $showSettingsPopover)
                }

            liveStopButton

            minimizeButton
        }
    }

    private var liveSettingsButton: some View {
        let size: CGFloat = isRefinedLayout ? 26 : 28
        return Button {
            showProfilePopover = false
            showSettingsPopover.toggle()
        } label: {
            Image(systemName: isRefinedLayout ? "gearshape" : "ellipsis")
                .font(.system(size: isRefinedLayout ? 12.5 : 14, weight: .bold))
                .foregroundStyle(OverlayInk.primary(colorScheme))
                .frame(minWidth: size, minHeight: size)
                .background(Circle().fill(OverlayInk.quietFill(colorScheme, hovered: isHoveringMore || showSettingsPopover)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .controlBarEdge(Circle(), isHovered: isHoveringMore)
        .onHover { isHoveringMore = $0 }
        .animation(.easeOut(duration: 0.12), value: isHoveringMore)
        .help("Settings: stealth mode, transcribe my voice, all settings")
        .accessibilityLabel("Settings")
    }

    /// A small red stop: the meeting's last action, not its biggest button.
    /// Same two-step confirmation as everywhere else.
    private var liveStopButton: some View {
        let size: CGFloat = isRefinedLayout ? 26 : 28
        return Button(action: stopMeetingFromPill) {
            Image(systemName: stopConfirmation.isArmed ? "checkmark" : "stop.fill")
                .font(.system(size: isRefinedLayout ? 10 : 11, weight: .black))
                .foregroundStyle(.white)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .background(Circle().fill(Color.destructiveAction.opacity(isHoveringStop ? 1 : 0.9)))
                .overlay(StopCountdownRing(isArmed: stopConfirmation.isArmed))
                .contentShape(Circle())
        }
        .buttonStyle(PillPressStyle())
        .onHover { isHoveringStop = $0 }
        .animation(OverlayMotion.hover, value: isHoveringStop)
        .help(stopConfirmation.isArmed
              ? "Click again to end the meeting and build the report"
              : "Stop the meeting (asks to confirm; \(MeetingShortcut.startStopLabel) twice)")
        .accessibilityLabel(stopConfirmation.isArmed ? "Confirm ending the meeting" : "Stop meeting")
    }
}

/// Recording dot, elapsed time, a small level meter and pause, as one object:
/// the meeting is running, it is hearing sound, and it can be paused.
private struct LiveMeetingStatusCapsule: View {
    @ObservedObject var sttService: STTService
    let isAmber: Bool
    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHoveringPause = false

    private var isRefined: Bool { OverlayLayoutStyle.resolve(layoutRaw) == .refined }

    var body: some View {
        let tint = isAmber ? Color.brandOrange : Color.statusDanger
        HStack(spacing: 7) {
            // One live signal instead of a pulse plus three level bars: the
            // dot's glow follows how loud the meeting is, so it moves only
            // when there is sound, and holds still while paused.
            LiveLevelDot(sttService: sttService, tint: tint)
            if let startedAt = sttService.listeningStartedAt {
                MeetingElapsedLabel(startedAt: startedAt)
            }

            Button {
                if sttService.isPaused { sttService.resumeListening() } else { sttService.pauseListening() }
            } label: {
                // A real button, not a tint on a tint: a solid neutral chip
                // with a full-ink glyph while live, and brand orange while
                // paused so "press here to resume" is the loudest thing in
                // the capsule.
                let paused = sttService.isPaused
                HStack(spacing: 6) {
                    Image(systemName: paused ? "play.fill" : "pause.fill")
                        .font(.system(size: isRefined ? 11 : 12, weight: .heavy))
                        .foregroundStyle(paused ? Color.white : Color.primary)
                        .frame(width: 12)
                        .contentTransition(.symbolEffect(.replace))
                }
                // The key is in the tooltip and the hold-⌥⌘ hints: the bar keeps
                // one keycap, on Answer.
                .padding(.horizontal, isRefined ? 8 : 9)
                .frame(height: isRefined ? 20 : 24)
                .background(Capsule().fill(paused ? Color.brandOrange : Color.primary.opacity(isHoveringPause ? 0.24 : 0.17)))
                .overlay(Capsule().strokeBorder(Color.primary.opacity(paused ? 0 : 0.12), lineWidth: 0.5))
                .contentShape(Capsule())
            }
            .buttonStyle(.overlayPress)
            .onHover { isHoveringPause = $0 }
            .animation(.easeOut(duration: 0.15), value: isHoveringPause)
            .animation(.easeOut(duration: 0.18), value: sttService.isPaused)
            .help(sttService.isPaused
                  ? "Resume listening to the meeting (\(MeetingShortcut.pauseLabel))"
                  : "Pause audio capture (\(MeetingShortcut.pauseLabel))")
            .accessibilityLabel(sttService.isPaused ? "Resume listening" : "Pause listening")
        }
        .padding(.leading, 9)
        .padding(.trailing, isRefined ? 3 : 4)
        .frame(height: isRefined ? 26 : 30)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.30), lineWidth: 0.75))
        .animation(.easeOut(duration: 0.2), value: isAmber)
        .fixedSize()
    }
}

/// The live dot, glowing with the louder of the two sources: proof, at a
/// glance, that the meeting is being heard, without a second moving part.
private struct LiveLevelDot: View {
    @ObservedObject var sttService: STTService
    let tint: Color

    var body: some View {
        let level = sttService.isPaused ? 0 : CGFloat(min(1, max(sttService.micLevel, sttService.systemAudioLevel) * 4))
        Circle()
            .fill(tint)
            .frame(width: 8, height: 8)
            .shadow(color: tint.opacity(0.35 + 0.55 * level), radius: 1.5 + 4 * level)
            .opacity(0.7 + 0.3 * level)
            .frame(width: 14, height: 14)
            // Levels change many times a second: no animation to fall behind.
            .transaction { $0.animation = nil }
            .accessibilityHidden(true)
    }
}

/// Large text and Glance on the live bar: the same toggles as the overlay's
/// toolbar outside a meeting. Glance keeps its ⌥⌘B (shown while ⌥⌘ is held).
private struct LiveReadingToggles: View {
    @AppStorage("isFocusMode") private var isLargeText: Bool = false
    @AppStorage("isGlanceMode") private var isGlanceMode: Bool = false

    var body: some View {
        // The bar's own gap between controls: at 4pt the two circles touched.
        HStack(spacing: ControlBarView.liveItemSpacing) {
            TranscriptActionButton(icon: "textformat.size",
                                   color: isLargeText ? .statusInfo : .secondary,
                                   tooltip: isLargeText ? "Large text: on" : "Large text",
                                   isActive: isLargeText,
                                   isStandalone: true) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { isLargeText.toggle() }
            }
            .accessibilityValue(isLargeText ? "On" : "Off")
            TranscriptActionButton(icon: isGlanceMode ? "list.bullet.rectangle.fill" : "list.bullet.rectangle",
                                   color: isGlanceMode ? .statusInfo : .secondary,
                                   tooltip: "Key points only (\(MeetingShortcut.glanceLabel))",
                                   isActive: isGlanceMode,
                                   isStandalone: true) {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { isGlanceMode.toggle() }
            }
            .accessibilityValue(isGlanceMode ? "On" : "Off")
        }
    }
}

/// The live bar's Answer, coloured by what it can do right now. Its own view so
/// the bar does not re-render on every streamed word.
private struct LiveAnswerButton: View {
    /// Stretch to the room the bar has instead of hugging the label.
    var fillsWidth = false
    @ObservedObject private var responseManager = ResponseManager.shared
    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue
    @AppStorage(ReplyMode.defaultsKey) private var modeRaw = ReplyMode.questions.rawValue
    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var isRefined: Bool { OverlayLayoutStyle.resolve(layoutRaw) == .refined }

    private enum Phase { case writing, waiting, ready, idle }



    /// writing: an answer is being written. waiting: something was said that
    /// will not be answered on its own (skipped, or answers only on request).
    /// ready: something new to answer. idle: nothing new since the last answer.
    private var state: Phase {
        if responseManager.isGenerating || responseManager.isGeneratingIntent { return .writing }
        guard responseManager.canAnswerLatestSpeech else { return .idle }
        let onRequest = ReplyMode(rawValue: modeRaw) == .onRequest
        return onRequest || responseManager.skippedReplyNotice != nil ? .waiting : .ready
    }

    private var fill: Color {
        switch state {
        case .waiting: Color.brandOrange
        case .writing: Color.statusInfo.opacity(0.22)
        case .ready: Color.primary.opacity(isHovered ? 0.14 : 0.09)
        case .idle: Color.primary.opacity(isHovered ? 0.09 : 0.05)
        }
    }

    private var ink: Color {
        switch state {
        case .waiting: .white
        case .writing: Color.statusInfo
        case .ready: OverlayInk.primary(colorScheme)
        case .idle: OverlayInk.secondary(colorScheme)
        }
    }

    private var help: String {
        switch state {
        case .writing: "Writing the answer. Esc stops it."
        case .waiting: "They said something that was not answered. Answer it now (\(MeetingShortcut.answerNowLabel))"
        case .ready: "Answer what was just said (\(MeetingShortcut.answerNowLabel))"
        case .idle: "Nothing new to answer yet (\(MeetingShortcut.answerNowLabel) answers the latest speech)"
        }
    }

    var body: some View {
        Button { UnifiedWindowController.shared.perform(19) } label: {
            HStack(spacing: 5) {
                ZStack {
                    if state == .writing {
                        ProgressView().controlSize(.mini).scaleEffect(0.75).tint(ink)
                    } else {
                        Image(systemName: "sparkles").font(.system(size: 12, weight: .bold))
                    }
                }
                .frame(width: 14)
                // The label stays "Answer" so the bar never changes width; the
                // spinner and the blue say it is writing.
                Text("Answer")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Keycap(MeetingShortcut.answerNowLabel, tone: state == .waiting ? .onAccent : .neutral)
            }
            .foregroundStyle(ink)
            .padding(.horizontal, isRefined ? 8 : 7)
            .padding(.vertical, isRefined ? 0 : 5)
            .frame(maxWidth: fillsWidth ? .infinity : nil)
            .frame(height: isRefined ? 26 : nil)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(state == .waiting ? Color.white.opacity(0.35) : Color.primary.opacity(0.14),
                                            lineWidth: 0.6))
            .contentShape(Capsule())
        }
        .buttonStyle(.overlayPress)
        .disabled(state == .writing)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.2), value: state)
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .fixedSize(horizontal: !fillsWidth, vertical: true)
        .help(help)
        .accessibilityLabel(state == .writing ? "Answering" : "Answer")
        .accessibilityValue(state == .waiting ? "Something is waiting for an answer" : "")
    }
}


/// Where the readiness card hangs. Anchored to the Start button alone, the card
/// opened a few points under it, on top of the glass bar's lower edge. Growing
/// the anchor past the bar's bottom padding puts the card clear of the bar.
enum PreflightPopoverAnchor {
    /// Space between the Start button and the bottom of the glass bar.
    static let barBottomInset: CGFloat = 14
    /// A little air between the bar and the card.
    static let gap: CGFloat = 4

    static func rect(forButtonSize size: CGSize) -> CGRect {
        CGRect(x: 0, y: 0, width: size.width, height: size.height + barBottomInset + gap)
    }
}
