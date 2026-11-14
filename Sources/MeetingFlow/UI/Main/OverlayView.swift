import SwiftUI

// MARK: - OverlayView

/// Floating stealth overlay showing real-time speech transcript + concurrent AI response.
/// Layout:
///   ┌─────────────────────────────────┐
///   │ ● Meeting Flow        [⎘][✕]   │  ← header
///   ├─────────────────────────────────┤
///   │ 🎤  "Tell me about yourself…"  │  ← live STT transcript
///   ├─────────────────────────────────┤
///   │  AI Response                   │
///   │  Start by framing your story…  │  ← streaming AI answer
///   ├─────────────────────────────────┤
///   │ [Technical]  92%  •  230ms     │  ← footer metadata
///   └─────────────────────────────────┘
@MainActor
struct OverlayView: View {

    @ObservedObject private var responseManager    = ResponseManager.shared
    @ObservedObject private var sttService        = STTService.shared
    @ObservedObject private var contextManager    = ConversationContextManager.shared
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @ObservedObject private var captureVM        = ScreenCaptureViewModel.shared
    @ObservedObject private var meetingWarmup    = MeetingWarmupService.shared
    @ObservedObject private var reportService    = MeetingReportService.shared
    @ObservedObject private var whisperState     = WhisperState.shared
    @ObservedObject private var systemAudioStatus = SystemAudioStatus.shared
    @ObservedObject private var liveAssist       = LiveAssistService.shared
    @ObservedObject private var muteMonitor      = MicrophoneMuteMonitor.shared
    @ObservedObject private var deliveryCoach    = SpeechConfidenceAnalyzer.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var shortcutFeedback = ShortcutFeedback.shared
    @ObservedObject private var cheatSheet       = ShortcutCheatSheetState.shared
    @ObservedObject private var shortcutHints    = ShortcutHintState.shared
    @State private var copyConfirm   = false
    @State private var clearConfirm  = false
    @State private var showUndoToast = false
    @State private var undoSnapshot: (history: [ConversationTurn], responses: [AIResponse])? = nil
    @State private var undoDismissTask: DispatchWorkItem? = nil
    @State private var undoCountdown: CGFloat = 1
    @State private var hovering      = false
    @State private var showReasoningHints = false
    @State private var showCaptureUpgradePrompt = false
    @State private var cachedFollowUps: [SilenceSuggestion] = []
    @State private var isLoadingFollowUps = false
    @State private var followUpRequestID = UUID()
    /// A recognizer clears partial text between chunks. Once a human transcript
    /// pane has appeared, keep the same view mounted through those short gaps.
    @State private var hasShownTranscriptPane = false
    /// Trial: "ticker" folds the transcript into one line above the answer so
    /// the answer gets the full width; "column" is the side-by-side layout.
    @AppStorage("overlayTranscriptMode") private var transcriptMode = TranscriptLayoutMode.ticker.rawValue

    // Answer controls: stepping back through answers, fixing a misheard
    // question, and the ⌥⌘N note opened before any answer exists.
    @State private var browsedResponseID: UUID?
    @State private var isComposingNote = false

    // Transcript Search & Pin
    @State private var searchQuery: String = ""
    @State private var isSearching: Bool = false

    @AppStorage("transcriptFontSize")      private var transcriptFontSize: Double = OverlaySurface.defaultFontSize
    @AppStorage("isTeleprompterMode")       private var isTeleprompterMode: Bool = false
    @AppStorage("isMetronomeEnabled")       private var isMetronomeEnabled: Bool = true
    /// The pace cue as shown: it follows `deliveryCue` only once that has held
    /// for a moment. Driven straight from the voice detector it appeared and
    /// vanished every second or two and reflowed the status row each time.
    @State private var shownDelivery: STTService.DeliveryState?
    @State private var deliveryCueTask: Task<Void, Never>?
    @AppStorage("isFocusMode")              private var isFocusMode: Bool = false
    @AppStorage("isGlanceMode")             private var isGlanceMode: Bool = false
    @AppStorage(OverlayLayoutStyle.defaultsKey) private var layoutRaw = OverlayLayoutStyle.classic.rawValue
    private var isRefinedLayout: Bool { OverlayLayoutStyle.resolve(layoutRaw) == .refined }

    /// Glance mode compresses the answer to fragments for reading while you
    /// speak — which is the wrong trade when you're muted and can read properly.
    /// Muted is a reliable signal in one direction only (see
    /// `MicrophoneMuteMonitor`), so it may only ever *expand* what's shown.
    private var showGlanceBullets: Bool {
        isGlanceMode && !muteMonitor.isMuted && !liveAssist.glanceBullets.isEmpty
    }
    @Environment(\.colorScheme) var colorScheme
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity
    
    @State private var responseAutoScrollTask: Task<Void, Never>?

    // Orb state derived from combined service states
    private var orbState: PulsingOrb.OrbState {
        if responseManager.isGenerating { return .processing }
        if sttService.isListening       { return .listening  }
        if !responseManager.isOnline    { return .offline    }
        return .idle
    }

    // Whether we have anything to show
    /// Only counts human turns (interviewer + candidate) to stay consistent
    /// with the `filteredHistory` filter in TranscriptPanelView (which excludes .ai).
    private var hasPersistentHistory: Bool {
        contextManager.history.contains { $0.speaker == .candidate || $0.speaker == .interviewer }
    }
    private var hasTranscript: Bool {
        !sttService.partialTranscript.isEmpty
    }
    private var hasInterviewerTranscript: Bool {
        !sttService.speakerPartialTranscript.isEmpty
    }
    private var hasHumanTranscript: Bool {
        hasPersistentHistory || hasTranscript || hasInterviewerTranscript
    }
    private var showsTranscriptPane: Bool {
        (hasHumanTranscript || hasShownTranscriptPane) && !usesTranscriptTicker
    }
    /// The ticker needs the answer column to sit in; with no answer column
    /// (after a meeting, nothing answered) the transcript is all there is.
    /// Search results need the column too.
    private var usesTranscriptTicker: Bool {
        transcriptMode == TranscriptLayoutMode.ticker.rawValue && hasResponse && !isSearching
    }
    /// The transcript column arriving beside the answer: it eases in from its
    /// own edge (a short 12pt, ease-out) and leaves with a plain fade, so the
    /// answer column it makes room for does the moving. Reduce Motion: fade only.
    static func transcriptPaneTransition(reduceMotion: Bool, stacked: Bool) -> AnyTransition {
        if reduceMotion { return .opacity }
        let from = stacked ? AnyTransition.offset(y: -10) : AnyTransition.offset(x: -12)
        return .asymmetric(insertion: from.combined(with: .opacity), removal: .opacity)
    }

    private func setTranscriptMode(_ mode: TranscriptLayoutMode) {
        withAnimation(OverlayMotion.surface()) { transcriptMode = mode.rawValue }
    }
    /// The answer column also stays up for a whole live meeting: it holds the
    /// composer, where Answer now and Select area live before any answer exists.
    private var hasResponse: Bool {
        !responseManager.streamingText.isEmpty || 
        responseManager.isGenerating || 
        !responseManager.responseHistory.isEmpty ||
        isComposingNote ||
        sttService.isListening
    }

    private var hasActiveResponse: Bool {
        !responseManager.streamingText.isEmpty
            || responseManager.isGenerating
            || responseManager.currentResponse != nil
            || browsedResponse != nil
    }

    /// The earlier answer being re-read, if any. A new answer always wins.
    private var browsedResponse: AIResponse? {
        guard let browsedResponseID, !responseManager.isGenerating, !responseManager.isGeneratingIntent else { return nil }
        return responseManager.responseHistory.first { $0.id == browsedResponseID }
    }

    /// 1-based position of the answer on screen among all answers so far.
    private var answerPosition: Int {
        let history = responseManager.responseHistory
        if let browsed = browsedResponse, let index = history.firstIndex(where: { $0.id == browsed.id }) { return index + 1 }
        if let shown = responseManager.displayedResponse, let index = history.firstIndex(where: { $0.id == shown.id }) { return index + 1 }
        return history.count
    }

    private var showsAnswerPager: Bool {
        responseManager.responseHistory.count > 1 && !responseManager.isGenerating && !responseManager.isGeneratingIntent
    }

    private func stepAnswer(_ delta: Int) {
        guard showsAnswerPager else { return }
        let history = responseManager.responseHistory
        let target = min(max(answerPosition - 1 + delta, 0), history.count - 1)
        withAnimation(OverlayMotion.swap(OverlayMotion.fast)) {
            let latestID = responseManager.displayedResponse?.id ?? history.last?.id
            browsedResponseID = history[target].id == latestID ? nil : history[target].id
        }
    }
    
    // Whether there is any content to clear
    private var hasTranscriptContent: Bool {
        hasPersistentHistory || hasTranscript || hasInterviewerTranscript || hasResponse || responseManager.currentResponse != nil
    }

    /// Whether `copyResponse()` would actually put something on the pasteboard.
    ///
    /// Must stay in step with the text `copyResponse()` selects. The button sat
    /// at full opacity with nothing to copy, so clicking it silently did nothing
    /// — no checkmark, no pasteboard change — directly beside a Clear button
    /// that correctly dims itself when there is nothing to clear.
    private var hasCopyableResponse: Bool {
        !streamingText.isEmpty
            || !(responseManager.currentResponse?.text ?? "").isEmpty
            || !(responseManager.responseHistory.last?.text ?? "").isEmpty
    }

    /// Whether there is anything at all to draw in the main content area.
    ///
    /// Deliberately does NOT include `isListening`. Keying the content area on
    /// "a meeting is running" meant that starting a meeting swapped the empty
    /// state for a `TranscriptPanelView` that had no turns yet and therefore
    /// drew nothing — several hundred points of blank glass at exactly the
    /// moment the user needs to know the app is hearing them.
    private var hasAnyContent: Bool {
        hasPersistentHistory || hasTranscript || hasInterviewerTranscript || hasResponse
    }
    private var streamingText: String {
        responseManager.streamingText
    }
    private var silenceCoachHeading: String {
        if cachedFollowUps.allSatisfy({ $0.kind == .question }) {
            return "SUGGESTED FOLLOW-UPS"
        }
        return "YOU MIGHT EXPLORE"
    }

    @State private var usesStackedColumns = false
    @State private var maximumInsightContentHeight: CGFloat = 340

    var body: some View {
        let insightReservedHeight: CGFloat = (hasAnyContent || hasShownTranscriptPane) ? 340 : 180
        VStack(alignment: .leading, spacing: 0) {
            // In a meeting the bar carries the status, Large text and Glance, and
            // Screen; the composer adds screenshots. So this row returns only when
            // something needs attention.
            if showsHeaderRow {
                headerBar
                    .padding(.horizontal, 14)
                    .padding(.top, 6)
                    .padding(.bottom, 2)
                    .transition(.opacity)
            } else {
                // Keeps the answer surface off the window's top edge, and stays a
                // drag handle like the header it replaces.
                Color.clear
                    .frame(height: 4)
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .movesWindowOnDragGesture()
            }

                // ── Undo Toast ──────────────────────────────────
                if showUndoToast {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Session cleared")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                        Spacer()
                        Button(action: undoClear) {
                            Text("Undo")
                                .font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Color.brandOrange))
                        }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        }
                        // Neutral: clearing was the user's own choice, not an
                        // error, so the toast must not look like a warning.
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.primary.opacity(0.12), lineWidth: 0.5)
                        )
                    )
                    // How long Undo stays available.
                    .overlay(alignment: .bottomLeading) {
                        GeometryReader { geo in
                            Capsule()
                                .fill(Color.brandOrange.opacity(0.55))
                                .frame(width: max(0, geo.size.width - 20) * undoCountdown, height: 2)
                                .offset(x: 10, y: geo.size.height - 3)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                ModelRecoveryNotice().padding(.horizontal, 12)

                // ── Whisper Model Download Banner ────────────────
                if whisperState.isDownloading {
                    whisperDownloadBanner
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                // ── Credit top-up (live meeting running low) ─────
                MeetingTopUpStrip()

                // The conversation and Screen insight share one constrained region.
                // The conversation takes the flexible space above the panel, while
                // the panel keeps its lower edge docked. Growing from the top handle
                // therefore moves the top edge instead of pushing the bottom down.
                VStack(alignment: .leading, spacing: 0) {
                    Group {
                        // ── Post-Meeting Report (replaces main content) ──────────
                        if reportService.currentReport != nil && !sttService.isListening {
                            MeetingReportView(report: reportService.currentReport!)
                                .transition(.opacity.combined(with: .scale(scale: 0.97)))
                                .animation(.spring(response: 0.5, dampingFraction: 0.8), value: reportService.currentReport != nil)
                        } else {
                            VStack(alignment: .leading, spacing: 0) {
                                // ── Main Content Area (Side-by-Side) ──────────
                                if hasAnyContent || hasShownTranscriptPane {
                                    let columns = usesStackedColumns
                                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
                                        : AnyLayout(HStackLayout(alignment: .top, spacing: 0))
                                    columns {
                                        // ── Live Transcript Panel ─────────────
                                        if showsTranscriptPane {
                                            TranscriptPanelView(
                                                sttService: sttService,
                                                contextManager: contextManager,
                                                searchQuery: $searchQuery,
                                                isSearching: $isSearching
                                            )
                                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                                            .transition(Self.transcriptPaneTransition(reduceMotion: reduceMotion,
                                                                                      stacked: usesStackedColumns))
                                        }

                                        if showsTranscriptPane && hasResponse {
                                            Divider()
                                                .opacity(0.12)
                                                .padding(.vertical, 12)
                                                .transition(.opacity)
                                        }

                                        if hasResponse {
                                            responsePanel
                                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                                .transition(.opacity)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                                    .frame(minHeight: 160)
                                    // The second column opens and closes on the
                                    // overlay's surface timing, so the answer
                                    // column glides over instead of jumping.
                                    .animation(OverlayMotion.surface(OverlayMotion.fast), value: showsTranscriptPane)
                                }

                                reasoningHintsSection

                                if !hasAnyContent && !hasShownTranscriptPane && !captureVM.showCodePanel {
                                    emptyState
                                        .frame(maxHeight: .infinity)
                                }
                            }
                        }
                    }
                    // When Screen insight is docked below, this region yields to
                    // it (layoutPriority 0 against the panel's 2), so the
                    // capture result is never pushed under the bottom edge. It
                    // must still take whatever height is left: capping it left
                    // the window's spare height as an empty band above it.
                    .frame(
                        maxWidth: .infinity,
                        maxHeight: .infinity,
                        alignment: .top
                    )
                    // ⌥⌘N before any answer: open the answer column with just
                    // the note field, so a question can be typed at any time.
                    .onReceive(NotificationCenter.default.publisher(for: .answerNoteFocusRequested)) { _ in
                        withAnimation(OverlayMotion.surface()) { isComposingNote = true }
                    }
                    #if DEBUG
                    .onReceive(NotificationCenter.default.publisher(for: .debugTranscriptSearch)) { note in
                        isSearching = true
                        searchQuery = note.object as? String ?? ""
                    }
                    #endif
                    .layoutPriority(0)

                    // ── Screen insight ───────────────────────────────
                    if captureVM.showCodePanel {
                        CodePanelView(viewModel: captureVM, maximumContentHeight: maximumInsightContentHeight)
                            .fixedSize(horizontal: false, vertical: true)
                            .layoutPriority(2)
                            .padding(.top, 4)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 6)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                // Keyboard and menu dismissals have no `withAnimation`; without
                // this the conversation above jumped to its new height.
                .animation(
                    reduceMotion ? nil : OverlayMotion.surface(OverlayWindowLayout.frameAnimationDuration),
                    value: captureVM.showCodePanel
                )

                // ── Live Facts ─────────────────────────────────────
                // Directly above the footer so it stays in the same place all
                // meeting — this is a glance target, and a glance target that
                // moves is no use.
                if sttService.isListening && !liveAssist.liveFacts.isEmpty && !answerHoldsFocus {
                    LiveFactsStrip(facts: liveAssist.liveFacts)
                        .padding(.top, 4)
                        .padding(.bottom, 10)
                        .transition(.opacity)
                }

                // ── Silence Coach ──────────────────────────────────
                silenceCoachSection

                // ── Footer ────────────────────────────────────────
                // `currentResponse` survives the end of a meeting, so without the
                // report check the category chip and "Generate alternates" button
                // stayed on screen underneath the session report — leftover chrome
                // from a screen the user had already left.
                // No footer: Regenerate (⌥⌘6) sits in the moment row now.
            }
        // The window controller owns the panel's size; the overlay only asks not
        // to be squeezed below a readable minimum inside it.
        // Side by side at the standard overlay width (720); stacked only when
        // the panel is squeezed well below it.
        .onGeometryChange(for: Bool.self) { $0.size.width < 600 } action: { usesStackedColumns = $0 }
        .onGeometryChange(for: CGFloat.self) { geometry in
            max(130, geometry.size.height - insightReservedHeight)
        } action: { maximumInsightContentHeight = $0 }
        .frame(minHeight: 200, maxHeight: .infinity, alignment: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        // ⌥⌘/ lists every shortcut over the answer; a key press that has no
        // button to flash ("Answer copied") confirms itself with a toast.
        .overlay {
            if cheatSheet.isPresented {
                ShortcutCheatSheetView { cheatSheet.isPresented = false }
                    .padding(8)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .top) {
            if let message = shortcutFeedback.message, !cheatSheet.isPresented {
                ShortcutToastView(message: message)
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .offset(y: -OverlayMotion.enterDistance)))
                    .allowsHitTesting(false)
            }
        }
        // Holding ⌥⌘ lists the keys for what can be done right now.
        .overlay(alignment: .bottom) {
            if shortcutHints.isShowing, !cheatSheet.isPresented {
                ShortcutHintStrip(isMeeting: sttService.isListening,
                                  isWriting: responseManager.isGenerating || responseManager.isGeneratingIntent)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 10)
                    .transition(.opacity.combined(with: .offset(y: OverlayMotion.enterDistance)))
                    .allowsHitTesting(false)
            }
        }
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: cheatSheet.isPresented)
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: shortcutFeedback.message)
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: shortcutHints.isShowing)
        .onReceive(NotificationCenter.default.publisher(for: .newSessionRequested)) { _ in
            // Auto-dismiss report on new session
            MeetingReportService.shared.dismissReport()
            clearTranscript()
        }
        // Deliberately NOT keyed to `hasTranscript`. That flips every time live
        // text goes empty and non-empty again — once at each end of every
        // utterance — and a spring here animates the whole transcript subtree,
        // so the words that just arrived spring into place instead of appearing.
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: transcriptFontSize)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: whisperState.isDownloading)
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: showsHeaderStatus)
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: answerHoldsFocus)
        .onAppear {
            if hasHumanTranscript { hasShownTranscriptPane = true }
        }
        .onChange(of: hasHumanTranscript) { _, hasHumanTranscript in
            if hasHumanTranscript { hasShownTranscriptPane = true }
        }
        .modifier(FollowUpCacheModifier(
            isProlongedSilence: sttService.isProlongedSilence,
            contextManager: contextManager,
            cachedFollowUps: $cachedFollowUps,
            isLoadingFollowUps: $isLoadingFollowUps,
            followUpRequestID: $followUpRequestID
        ))
        .onDisappear {
            responseAutoScrollTask?.cancel()
            responseAutoScrollTask = nil
        }
    }


    // ── Header ───────────────────────────────────────────────────────

    /// Outside a meeting the header is the overlay's status line and toolbar. In
    /// a meeting the bar says live / paused / writing and holds the tools, so
    /// the header returns only when something needs attention.
    ///
    /// The plain "Ready" / "Writing" / "Offline" status now lives in the bar
    /// (a dot and a label before the profile), so outside a meeting this row
    /// only appears when it has something else to say.
    private var showsHeaderStatus: Bool {
        sttService.isListening && headerNeedsAttention
    }

    /// Whether the row under the bar has anything to show at all.
    private var showsHeaderRow: Bool {
        if sttService.isListening { return headerNeedsAttention }
        return !captureVM.screenContext.isEmpty
            || (!captureVM.captureStatus.isEmpty && !captureVM.showCodePanel)
    }

    private var headerNeedsAttention: Bool {
        if muteMonitor.isMuted || sttService.isDeviceFallingBehind { return true }
        if !sttService.isSystemAudioServiceRunning { return true }
        if case .failed = meetingWarmup.state { return true }
        if shownDelivery != nil { return true }
        if deliveryCoach.hasEnoughData && deliveryCoach.actionableTip != nil { return true }
        if !captureVM.captureStatus.isEmpty { return true }
        if !captureVM.screenContext.isEmpty { return true }
        return false
    }

    /// While an answer is being written, or is up and nobody has spoken since,
    /// the answer is the one thing to read: the moving transcript line and the
    /// facts strip step aside (the same moment the refine chips show).
    private var answerHoldsFocus: Bool {
        guard sttService.isListening, browsedResponse == nil else { return false }
        if responseManager.isGenerating || responseManager.isGeneratingIntent { return true }
        guard let answer = responseManager.displayedResponse else { return false }
        guard let lastHeard = contextManager.history.last(where: { $0.speaker == .interviewer })?.timestamp else {
            return true
        }
        return lastHeard <= answer.timestamp
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            if showsHeaderStatus {
            ZStack {
                // Liquid organic soft glow behind orb
                Circle()
                    .fill(orbStateColor)
                    .frame(width: 16, height: 16)
                    .blur(radius: 8)
                    .opacity(orbState == .idle ? 0 : 0.6)
                
                PulsingOrb(state: orbState, size: 7)
                    .frame(width: 22, height: 22)
            }

            statusText
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .transition(.opacity)
            }

            // Live Confidence Coach — appears when delivery quality drops
            ConfidenceCoachView(isListening: sttService.isListening)

            // Screen context badge
            if !captureVM.screenContext.isEmpty {
                ScreenContextBadge(context: captureVM.screenContext)
                    .transition(.badge)
            }

            // Muted chip. Worth showing on its own — people talk into a muted
            // mic constantly — and it explains why the answer panel just became
            // more verbose.
            if muteMonitor.isMuted && sttService.isListening {
                HStack(spacing: 4) {
                    Image(systemName: "mic.slash.fill")
                        .font(.system(size: 9, weight: .bold))
                    Text("Muted")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                }
                .foregroundStyle(.brandOrange)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.brandOrange.opacity(0.12), in: Capsule())
                .transition(.badge)
                .help("Your microphone is muted at the system level — the answer panel is showing full detail.")
            }

            // Sustained audio lag only (about 15 s); clears itself on recovery.
            if sttService.isListening && sttService.isDeviceFallingBehind {
                DeviceLagChip()
            }

            Spacer()

            // The post-meeting report brings its own actions; text size,
            // search, capture and clear only belong to a live answer panel.
            if !isShowingReport {
                headerActions
            }
        }
        // On the row, not the status text: the cue must keep steadying while
        // the status line is hidden in a meeting.
        .onChange(of: deliveryCue) { _, cue in steadyDeliveryCue(cue) }
        // The transcript header is a title bar too: empty space in it drags
        // the whole overlay.
        .movesWindowOnDragGesture()
        .animation(OverlayMotion.surface(), value: sttService.isDeviceFallingBehind)
    }

    private var isShowingReport: Bool {
        reportService.currentReport != nil && !sttService.isListening
    }

    private var headerActions: some View {
        // One flat capsule, not a glass circle per button: neighbouring glass
        // melted together on hover (the toolbar's old flicker), and a row of
        // seven outlines reads as noise next to the one pill that groups them.
        headerActionsBody
        .captureStackDecorations(captureVM)
        .opacity(hovering ? 1.0 : 0.96)
    }

    @ViewBuilder
    private var headerActionsBody: some View {
        if sttService.isListening {
            // Large text and Glance are on the bar, Screen is the bar's Screen
            // button, and the composer adds screenshots: in a meeting the row
            // only reports a capture that is under way.
            if !captureVM.captureStatus.isEmpty && !captureVM.showCodePanel && !captureVM.captureStatusIsNotice {
                CaptureStatusBadge(
                    status: captureVM.captureStatus,
                    isBusy: captureVM.isCapturing || captureVM.isAnalyzing || captureVM.isSolving,
                    isNotice: captureVM.captureStatusIsNotice
                )
                .transition(.badge)
            }
        } else {
            idleHeaderActions
        }
    }

    private var idleHeaderActions: some View {
        HStack(spacing: 10) {
            // No toolbar capsule: Large text, Glance and Screen sit on the bar
            // (in a meeting and out of one), and search went with the toolbar.
                // Capture status badge — only when the code panel isn't already
                // carrying the same text a few points below it.
                if !captureVM.captureStatus.isEmpty && !captureVM.showCodePanel && !captureVM.captureStatusIsNotice {
                    CaptureStatusBadge(
                        status: captureVM.captureStatus,
                        isBusy: captureVM.isCapturing || captureVM.isAnalyzing || captureVM.isSolving,
                        isNotice: captureVM.captureStatusIsNotice
                    )
                    .transition(.badge)
                }

                // No clear button: starting a meeting begins a fresh session.

            }
    }

    // ── Whisper Download Banner ──────────────────────────────────────

    /// Compact chip shown in the overlay while the on-device Whisper model
    /// downloads/loads, so the user knows transcription isn't ready yet.
    private var whisperDownloadBanner: some View {
        let progress = whisperState.downloadProgress
        let isLoadingPhase = progress >= 1.0
        return HStack(spacing: 8) {
            ZStack {
                Circle()
                    .stroke(Color.brandOrange.opacity(0.2), lineWidth: 2)
                if isLoadingPhase {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.45)
                } else {
                    Circle()
                        .trim(from: 0, to: max(0.03, min(progress, 1.0)))
                        .stroke(Color.brandOrange, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.easeOut(duration: 0.25), value: progress)
                }
            }
            .frame(width: 15, height: 15)

            Text(isLoadingPhase ? "Loading model…" : "Downloading model")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.9))
                .lineLimit(1)

            if !isLoadingPhase {
                Text("\(Int(progress * 100))%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(Color.brandOrange)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            ZStack {
                Capsule().fill(Color.brandOrange.opacity(0.10))
                Capsule().fill(Color.primary.opacity(0.06))
            }
            .overlay(
                Capsule().strokeBorder(Color.brandOrange.opacity(0.30), lineWidth: 0.75)
            )
        )
        .fixedSize(horizontal: true, vertical: false)
        .help(whisperState.downloadMessage.isEmpty ? "Downloading the on-device transcription model" : whisperState.downloadMessage)
    }

    private var orbStateColor: Color {
        switch orbState {
        case .listening: return Color(hue: 0.36, saturation: 0.75, brightness: 0.85)
        case .processing: return Color(hue: 0.60, saturation: 0.70, brightness: 0.95)
        case .offline: return Color(red: 0.65, green: 0.62, blue: 0.58)
        default: return .clear
        }
    }

    /// Meeting-start readiness: the server's account checks and model warm-up
    /// (see `MeetingWarmupService`). A problem shows here at start, not as a
    /// failed first answer.
    ///
    /// Only a problem. Answers never wait for the warm-up, which only primes
    /// the model's cache: "Preparing AI…" sat beside a working meeting for up
    /// to 15s, and an "AI ready" after it implied the meeting had not been.
    @ViewBuilder
    private var warmupStatus: some View {
        switch meetingWarmup.state {
        case .idle, .checking, .ready:
            EmptyView()
        case .failed(let message):
            Button(action: { meetingWarmup.retry() }) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.orange)
            .help("AI is not ready: \(message). Click to check again.")
            .transition(.opacity)
        }
    }

    /// What the pace cue would say right now, before it is held steady.
    private var deliveryCue: STTService.DeliveryState? {
        guard isMetronomeEnabled, sttService.isListening, !sttService.isPaused,
              !sttService.isCandidateLiveTranscriptSuppressed, !sttService.isCandidateAttributionPending,
              sttService.voiceDeliveryState != .good else { return nil }
        return sttService.voiceDeliveryState
    }

    /// A cue must hold for a second to appear and a second and a half to go.
    private func steadyDeliveryCue(_ cue: STTService.DeliveryState?) {
        deliveryCueTask?.cancel()
        guard cue != shownDelivery else { return }
        deliveryCueTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(cue == nil ? 1.5 : 1.0))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { shownDelivery = cue }
        }
    }

    /// Identifies which status line is showing, so a change swaps the line
    /// (old one up and away, new one rising in) instead of cutting.
    private var statusKey: String {
        if responseManager.isGenerating { return "generating" }
        if sttService.isListening && sttService.isPaused { return "paused" }
        if sttService.isListening {
            if sttService.isSystemAudioServiceRunning { return "listening" }
            return systemAudioStatus.needsAttention ? "attention" : "mic-only"
        }
        return responseManager.isOnline ? "ready" : "offline"
    }

    /// ⌥⌘6 runs More responses / Generate alternates during a meeting.
    private var alternatesNumber: Int? { sttService.isListening ? MeetingShortcut.alternatesNumber : nil }

    private var statusText: some View {
        ZStack(alignment: .leading) {
            statusTextContent
                .id(statusKey)
                .transition(.textSwap)
        }
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: statusKey)
        // Dark text straight on a translucent light panel has little to stand on;
        // a soft capsule gives the status a surface of its own. Dark mode is unchanged.
        .padding(.horizontal, colorScheme == .light ? 10 : 0)
        .padding(.vertical, colorScheme == .light ? 4 : 0)
        .background {
            if colorScheme == .light {
                Capsule().fill(Color.white.opacity(0.55))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
            }
        }
    }

    @ViewBuilder
    private var statusTextContent: some View {
        HStack(spacing: 6) {
            if responseManager.isGenerating {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.statusInfo)
                ShimmerText(text: "Writing your answer")
            } else if sttService.isListening && sttService.isPaused {
                Image(systemName: "pause.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("Audio paused")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
            } else if sttService.isListening {
                if sttService.isSystemAudioServiceRunning {
                    Image(systemName: "ear.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.statusSuccess)
                    Text("Listening to meeting")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary)
                    warmupStatus
                } else if systemAudioStatus.needsAttention {
                    // "speaker capture off" read like a deliberate setting even when
                    // the start had actually failed. Say what went wrong and make it
                    // one click to fix.
                    Button(action: retrySystemAudioCapture) {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10, weight: .semibold))
                            Text(speakerStatusMessage)
                                .font(.system(size: 11, weight: .semibold, design: .rounded))
                            Image(systemName: "arrow.up.forward.square")
                                .font(.system(size: 9, weight: .bold))
                        }
                        .foregroundStyle(.brandOrange)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(systemAudioStatus.state == .permissionRequired
                                        ? "Grant Screen Recording permission"
                                        : "Retry speaker audio")
                    .accessibilityHint("Restores interviewer audio capture")
                    .help("Grant Screen Recording access for speaker audio")
                } else {
                    Image(systemName: "mic.fill")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.statusSuccess)
                    Text("Microphone only — speaker capture off")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.primary)
                }
            } else if !responseManager.isOnline {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.statusDanger)
                Text("Offline")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("Ready")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            
            // Metronome indicator for voice delivery feedback
            if let delivery = shownDelivery {
                MetronomeDot(state: delivery)
                    .padding(.leading, 4)
                    .transition(.opacity)
            }
        }
    }

    private func retrySystemAudioCapture() {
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

    private var speakerStatusMessage: String {
        switch systemAudioStatus.state {
        case .permissionRequired:
            return systemAudioStatus.missingAccess == .systemAudio
                ? "Speaker capture blocked — grant System Audio Recording"
                : "Speaker capture blocked — grant Screen Recording"
        case .degraded:
            return "Speaker audio paused — reconnecting"
        default:
            return "Speaker capture failed — click to fix"
        }
    }



    // ── AI Response Panel ─────────────────────────────────────────────

    private var responsePanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                // The panel needs no title: what it holds says what it is. One
                // row: the toggle on the left, the transcript folded to one
                // line (cut in the middle) after it, the pager on the right.
                TranscriptLayoutToggle(isColumn: !usesTranscriptTicker) {
                    setTranscriptMode(usesTranscriptTicker ? .column : .ticker)
                }
                if usesTranscriptTicker && !answerHoldsFocus {
                    TranscriptTicker(sttService: sttService, contextManager: contextManager) {
                        setTranscriptMode(.column)
                    }
                    .frame(height: 20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(-1)
                    .transition(.opacity)
                } else {
                    Spacer(minLength: 8)
                }
                if showsAnswerPager {
                    AnswerPager(
                        position: answerPosition,
                        count: responseManager.responseHistory.count,
                        isBrowsing: browsedResponse != nil,
                        onStep: stepAnswer,
                        onLatest: { withAnimation(OverlayMotion.swap(OverlayMotion.fast)) { browsedResponseID = nil } },
                        // The key is in the hold-⌥⌘ hints and the tooltip; a
                        // keycap here was one more thing above the answer.
                        shortcutLabel: nil
                    )
                    .transition(.opacity)
                }
                // The question type belongs to the answer it describes. In the
                // footer it sat alone in the window's bottom corner, far from
                // the text it labels.
                // Not in a meeting: the type of question changes nothing about
                // what to say, and the row stays calm above the answer.
                if browsedResponse == nil, !sttService.isListening,
                   let category = responseManager.currentResponse?.questionCategory,
                   reportService.currentReport == nil {
                    CategoryBadge(category: category)
                        .transition(.badge)
                }
                // ↻ at the top right: a new version of the answer on screen
                // (⌥⌘6). Only for the latest finished answer.
                if isRefinedLayout {
                    RefinedReadingPills()
                }
                if browsedResponse == nil, !responseManager.isGenerating, !responseManager.isGeneratingIntent,
                   responseManager.displayedResponse != nil, reportService.currentReport == nil {
                    RegenerateControl(responseManager: responseManager, showsNumber: sttService.isListening)
                        .transition(.opacity)
                }
            }
            // One height with or without the pager and badge, so the answer
            // below does not drop 3pt when they arrive with a finished answer.
            .frame(height: 26)
            .padding(.horizontal, 22)
            // Air between the bar and the Transcript chip / regenerate button.
            .padding(.top, 10)
            // The header row is the card's title bar: its empty space, and the
            // air around it, drags the whole overlay.
            .padding(.bottom, 4)
            .movesWindowOnDragGesture()
            .animation(OverlayMotion.swap(OverlayMotion.fast), value: responseManager.currentResponse?.questionCategory)
            .animation(OverlayMotion.swap(OverlayMotion.fast), value: showsAnswerPager)

            Group {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        // The answer the candidate is about to say always sits
                        // first, directly under the header: the same place every
                        // time, and nearest the webcam, so reading it looks like
                        // eye contact. Past answers and the checklist used to sit
                        // above it and pushed it below the fold as a meeting went on.
                        VStack(alignment: .leading, spacing: 0) {
                            // Only the current answer and its controls size the
                            // window; earlier answers below them just scroll.
                            VStack(alignment: .leading, spacing: 0) {
                                if !hasActiveResponse && responseManager.responseHistory.isEmpty {
                                    AnswerEmptyState()
                                        .transition(.opacity)
                                }
                                activeResponseSection
                                    .id("active-response")
                                    // 280ms, the overlay's surface timing: the answer
                                    // block is the one thing to read, so it lands fast.
                                    .animation(OverlayMotion.surface(OverlayMotion.fast), value: hasActiveResponse)

                                // Coverage describes the answer being given now,
                                // not the earlier one being re-read. The refine
                                // chips moved to the moment row above the composer.
                                if browsedResponse == nil {
                                    LiveInterviewGuidanceView()
                                        .padding(.top, 8)
                                }

                                // Refined: the chips follow the answer directly
                                // instead of waiting at the panel's bottom edge.
                                if isRefinedLayout && browsedResponse == nil && (sttService.isListening || isComposingNote) {
                                    InteractionBubblesView(
                                        responseManager: responseManager,
                                        subscriptionService: SubscriptionService.shared,
                                        isListening: sttService.isListening
                                    )
                                    .padding(.top, 10)
                                }
                            }
                            .padding(.bottom, 10)
                            .measuresScrollContentHeight()

                            // No list of earlier answers under the answer: the
                            // pager and ⌥← / ⌥→ step through them in place.
                            Color.clear.frame(height: 1).id("response-bottom")
                        }
                        // ⌥⌘J / ⌥⌘K page a long answer without the mouse.
                        .scrollsFromKeyboard(on: .answerScrollRequested)
                        .padding(.horizontal, 22)
                        .padding(.bottom, 10)
                    }
                    .reportsScrollOverflow(.response)
                    .onChange(of: streamingText) {
                        // Preserve the beginning of a normal response. Forced bottom
                        // scrolling made short answers overflow on purpose and clipped
                        // their first line. Teleprompter mode is the explicit opt-in to
                        // continuously follow newly streamed words.
                        if isTeleprompterMode {
                            scheduleResponseAutoScroll {
                                proxy.scrollTo("response-bottom", anchor: .bottom)
                            }
                        }
                    }
                    .onChange(of: responseManager.responseHistory.count) {
                        withAnimation(OverlayMotion.surface()) {
                            proxy.scrollTo("active-response", anchor: .top)
                        }
                    }
                    .onChange(of: responseManager.isGenerating) {
                        if responseManager.isGenerating {
                            browsedResponseID = nil
                            isComposingNote = false
                            withAnimation(OverlayMotion.surface()) {
                                proxy.scrollTo("active-response", anchor: .top)
                            }
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: .answerBrowseRequested)) { note in
                        stepAnswer(note.object as? Int ?? 0)
                        proxy.scrollTo("active-response", anchor: .top)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                // Scroll indicators alone are easy to miss on a dark translucent
                // panel, and Focus Mode makes overflow far more likely — an
                // enlarged answer clipped mid-sentence read as the whole answer.
                // A fade on the bottom edge says "there is more" without adding
                // chrome.
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.94),
                            .init(color: .black.opacity(0.12), location: 1.0)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            // Same curve and timing as the answer's own hand-over, so the scroll
            // area and the text inside it never move on two different clocks.
            .animation(OverlayMotion.surface(OverlayMotion.fast), value: streamingText.isEmpty)

            // Pinned under the answer, not inside its scroll: always in the same
            // place, however long the answer is. It steers the latest answer, so
            // it steps aside while an earlier one is being re-read.
            // One row of actions for this moment of the meeting, right above the
            // field (Stop while writing; refine chips and regenerate once an
            // answer is up; Catch me up and Ask them while listening).
            // Only while the meeting is live (or a note is being written), like the
            // composer below: after Stop, the last answer stays readable but its
            // refine chips are gone, so nothing clickable spends a request on a
            // meeting that has ended.
            if !isRefinedLayout && browsedResponse == nil && (sttService.isListening || isComposingNote) {
                InteractionBubblesView(
                    responseManager: responseManager,
                    subscriptionService: SubscriptionService.shared,
                    isListening: sttService.isListening
                )
                .padding(.horizontal, 22)
                .padding(.bottom, 10)
            }

            if browsedResponse == nil && (sttService.isListening || isComposingNote) {
                AnswerComposer(responseManager: responseManager,
                               isListening: sttService.isListening,
                               focusOnAppear: isComposingNote,
                               onDismiss: { isComposingNote = false })
                    .padding(.horizontal, 22)
                    .padding(.bottom, 14)
                    .transition(.opacity)
            }
        }
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: browsedResponse == nil)
        // The same flat reading surface as the transcript side: no blur, no
        // tinted outline, so the two halves read as one calm panel.
        .background {
            // One surface: in the single-column overlay the panel itself carries
            // the reading backing (see `MeetingFlowOverlayGlass.readsText`), so
            // no rounded card sits inside the rounded panel. Only the two-column
            // layout keeps its cards, inset to follow the 18pt panel corners.
            // Two columns used to add a second, darker reading card here. The
            // panel already carries the reading backing (`readsText`), so one
            // and two columns now share one opacity.
        }
    }

    private var responseHistoryList: some View {
        let visibleHistory: ArraySlice<AIResponse>
        if let currentResponseID = responseManager.currentResponse?.id,
           responseManager.responseHistory.last?.id == currentResponseID {
            visibleHistory = responseManager.responseHistory.dropLast()
        } else {
            visibleHistory = responseManager.responseHistory[...]
        }
        
        // Keep history compact and secondary. When the active request fails,
        // the last successful answer stays here instead of being misrepresented
        // as the failed request's current answer.
        let earlier = Array(visibleHistory.suffix(2).reversed())
        return VStack(alignment: .leading, spacing: 6) {
            if !earlier.isEmpty {
                Text("EARLIER ANSWERS")
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .tracking(1.0)
                    .padding(.horizontal, 4)
                    .padding(.top, 14)
            }
            // Newest first, below the current answer.
            ForEach(earlier, id: \.id) { pastResponse in
                CompactResponseCard(
                    response: pastResponse,
                    isLatest: false,
                    fontSize: CGFloat(transcriptFontSize) + (isFocusMode ? 8.0 : 0.0)
                )
                .transition(.revealRise)
            }
        }
        // A finished answer settles into the history as a card rather than
        // appearing there with a cut when the next question starts.
        .animation(OverlayMotion.surface(OverlayMotion.medium), value: earlier.map(\.id))
    }

    private struct CompactResponseCard: View {
        @Environment(\.colorScheme) var colorScheme
        let response: AIResponse
        let isLatest: Bool
        let fontSize: CGFloat
        
        @State private var isExpanded = false
        
        var body: some View {
            Button {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                    isExpanded.toggle()
                }
            } label: {
                VStack(alignment: .leading, spacing: isExpanded ? 10 : 6) {
                    if let questionText = response.questionText, !questionText.isEmpty {
                        HStack(spacing: 4) {
                            Text("Q:")
                                .font(.system(size: max(9, fontSize - 3), weight: .bold, design: .rounded))
                                .foregroundStyle(.secondary.opacity(0.6))
                            Text(questionText)
                                .font(.system(size: max(9, fontSize - 3), weight: .medium, design: .default))
                                .foregroundStyle(.secondary.opacity(0.5))
                                .lineLimit(1)
                            Spacer()
                        }
                    }
                    
                    if isExpanded {
                        // Full response with markdown formatting
                        FormattedResponseText(text: response.text, fontSize: fontSize)
                            .lineSpacing(4)
                    } else {
                        // Truncated answer preview with markdown stripped for clean display
                        let plainText = response.text
                            .replacingOccurrences(of: "**", with: "")
                            .replacingOccurrences(of: "*", with: "")
                            .replacingOccurrences(of: "__", with: "")
                            .replacingOccurrences(of: "_", with: "")
                            .replacingOccurrences(of: "`", with: "")
                        
                        Text(plainText.prefix(100) + (plainText.count > 100 ? "…" : ""))
                            .font(.system(size: max(10, fontSize - 2), weight: .regular, design: .rounded))
                            .foregroundStyle(.primary.opacity(0.75))
                            .lineLimit(2)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, isExpanded ? 14 : 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)
            .background(
                RoundedRectangle(cornerRadius: isExpanded ? 14 : 10, style: .continuous)
                    .fill(colorScheme == .dark
                        ? Color.white.opacity(isExpanded ? 0.08 : 0.035)
                        : Color.black.opacity(isExpanded ? 0.045 : 0.018))
            )
            .overlay(
                RoundedRectangle(cornerRadius: isExpanded ? 14 : 10, style: .continuous)
                    .stroke(Color.statusInfo.opacity(isExpanded ? 0.22 : 0.08), lineWidth: isExpanded ? 0.8 : 0.5)
            )
            .padding(.bottom, 6)
        }
    }

    @ViewBuilder
    private var activeResponseSection: some View {
        if hasActiveResponse {
            if isRefinedLayout {
                refinedAnswerCard
            } else {
            VStack(alignment: .leading, spacing: 6) {
                // Which question this answer is for, in the line that used to
                // repeat the panel title. The transcript may be hidden, scrolled
                // or already on the next question.
                activeQuestionLine
                    .padding(.horizontal, 4)

                // The answer is the one thing to read: its own raised card, with
                // the question above it as a caption and the rest dimmed.
                activeResponseBlock
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Color.primary.opacity(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.6)
                    )
            }
            // Reduce Motion: a fade only, no rise or blur.
            .transition(reduceMotion ? .opacity : .revealRise)
            }
        }
    }

    /// Refined: the question and its Copy button sit inside the answer's card,
    /// as in the reference layout.
    private var refinedAnswerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let question = activeQuestionText {
                    (Text("Q: ").fontWeight(.bold) + Text(question))
                        .font(.system(size: 12.5, design: .rounded))
                        .foregroundStyle(OverlayInk.secondary(colorScheme))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(question)
                }
                Spacer(minLength: 8)
                if hasCopyableResponse {
                    Button(action: copyResponse) {
                        Text(copyConfirm ? "Copied" : "Copy")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(OverlayInk.secondary(colorScheme))
                            .padding(.horizontal, 10)
                            .frame(height: 24)
                            .background(Capsule().fill(Color.primary.opacity(0.09)))
                    }
                    .buttonStyle(.overlayPress)
                    .help("Copy the answer")
                }
            }
            activeResponseBlock
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.07)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.75))
        .transition(reduceMotion ? .opacity : .revealRise)
    }

    private var activeQuestionText: String? {
        if browsedResponse == nil,
           let question = responseManager.streamingQuestionText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !question.isEmpty {
            return question
        }
        let question = (browsedResponse ?? responseManager.displayedResponse)?.questionText?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (question?.isEmpty ?? true) ? nil : question
    }

    /// Up to two lines, cut in the middle: the ask is often at the end of a question
    /// ("…how would you handle that?"), so the end must stay visible.
    private var activeQuestionLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            if let question = activeQuestionText {
                Text("Q")
                    .font(.system(size: 11, weight: .heavy, design: .rounded))
                    .foregroundStyle(OverlayInk.secondary(colorScheme))
                // One line: a reminder of what is being answered, not something
                // to read. The middle is cut, so the ask at the end still shows;
                // the whole question is in the tooltip.
                Text(question)
                    .font(.system(size: 11.5, weight: .regular, design: .rounded))
                    .foregroundStyle(OverlayInk.secondary(colorScheme))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(question)
                // Misheard words are fixed on the speaker's own line in the
                // transcript, where they were said (TranscriptRow's pencil).
            } else {
                Text("CURRENT ANSWER")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(OverlayInk.secondary(colorScheme))
                    .tracking(1.0)
            }
        }
        .frame(minHeight: 14, alignment: .leading)
        .transition(.textSwap)
        .id(activeQuestionText ?? "")
        .animation(OverlayMotion.swap(OverlayMotion.fast), value: activeQuestionText)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(activeQuestionText.map { "Answer to: \($0)" } ?? "Current answer")
    }

    /// Extracted into a separate struct so SwiftUI only re-evaluates this body
    /// on each streaming token change — the rest of OverlayView is untouched.
    @ViewBuilder
    private var activeResponseBlock: some View {
        if showGlanceBullets && !responseManager.isGenerating && browsedResponse == nil {
            GlanceBulletsView(
                bullets: liveAssist.glanceBullets,
                fontSize: CGFloat(transcriptFontSize) + (isFocusMode ? 8.0 : 2.0)
            )
        } else {
            // One point above the transcript: the answer is what gets read.
            StreamingResponseView(
                responseManager: responseManager,
                fontSize: CGFloat(transcriptFontSize) + (isFocusMode ? 8.0 : 2.0),
                browsedResponse: browsedResponse
            )
        }
    }

    // ── Reasoning Hints ───────────────────────────────────────────────

    private var hasReasoningHints: Bool {
        guard let response = responseManager.currentResponse else { return false }
        return !response.reasoningHints.isEmpty
    }

    @ViewBuilder
    private var reasoningHintsSection: some View {
        if hasReasoningHints, !sttService.isListening, let hints = responseManager.currentResponse?.reasoningHints {
            VStack(alignment: .leading, spacing: 8) {
                // Toggle button
                Button {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                        showReasoningHints.toggle()
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "lightbulb.fill")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Color.brandOrange)
                        Text("REASONING HINTS")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary.opacity(0.9))
                            .tracking(1.0)
                        Spacer()
                        Image(systemName: showReasoningHints ? "chevron.up" : "chevron.down")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    // Neutral: orange is for what needs attention now, and these
                    // are optional reading beside the answer.
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )
                }
                .buttonStyle(.plain)

                // Collapsible hints list
                if showReasoningHints {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(hints.enumerated()), id: \.offset) { index, hint in
                            HStack(alignment: .top, spacing: 8) {
                                Text("\(index + 1).")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundStyle(Color(red: 1.0, green: 0.62, blue: 0.04).opacity(0.8))
                                    .frame(width: 18, alignment: .trailing)

                                Text(hint)
                                    .font(.system(size: CGFloat(transcriptFontSize) - 1, weight: .regular, design: .rounded))
                                    .foregroundStyle(.primary.opacity(0.75))
                                    .lineSpacing(3)
                            }
                            .transition(.asymmetric(
                                insertion: .move(edge: .top).combined(with: .opacity),
                                removal: .opacity
                            ))
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(Color.primary.opacity(0.05))
                    )
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }
            .padding(.horizontal, 22)
            .padding(.bottom, 12)
        }
    }
    
    // ── Silence Coach ──────────────────────────────────────────────────

    @ViewBuilder
    private var silenceCoachSection: some View {
        if sttService.isProlongedSilence && !responseManager.isGenerating && (isLoadingFollowUps || !cachedFollowUps.isEmpty) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "ear")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.brandOrangeSoft)
                    Text(silenceCoachHeading)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(colorScheme == .light ? Color.primary.opacity(0.62) : Color.secondary.opacity(0.9))
                        .tracking(1.2)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)

                if isLoadingFollowUps && cachedFollowUps.isEmpty {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.7)
                            .tint(.brandOrangeSoft)
                        Text("Finding suggestions…")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(cachedFollowUps, id: \.self) { suggestion in
                                Text(suggestion.text)
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(.primary.opacity(colorScheme == .light ? 0.92 : 0.85))
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    // The control bar's own glass capsule and top-lit edge: no
                                    // orange outline. A tint of the text colour sank into the
                                    // panel in light mode, and the orange edge read as an error.
                                    .meetingFlowCapsuleGlass(isInteractive: false)
                                    .topLitEdge(Capsule())
                                    .shadow(color: Color.black.opacity(0.03), radius: 2, x: 0, y: 1)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 6)
                    }
                }
            }
            .background(
                ZStack {
                    // "Liquid" glass effect: heavier material but lower contrast
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(colorScheme == .light ? Color.white.opacity(0.5) : Color.primary.opacity(0.06))
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(colorScheme == .light ? 0.12 : 0), lineWidth: 0.75)
                    
                    // Very faint organic purple tint (almost gray/neutral)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.brandOrangeSoft.opacity(colorScheme == .light ? 0.015 : 0.03))
                    
                    // Specular top edge for the whole container
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [.white.opacity(0.12), .clear],
                                startPoint: .topLeading,
                                endPoint: .center
                            ),
                            lineWidth: 0.5
                        )
                }
            )
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: sttService.isProlongedSilence)
        }
    }

    // ── Empty State ───────────────────────────────────────────────────

    private var emptyState: some View {
        // Keep this compact enough to fit the controller's idle panel even
        // while the model-loading chip is present above it. The previous
        // spacing pushed the keyboard tip below the native window edge.
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(sttService.isListening ? Color.brandOrange.opacity(0.12) : Color.primary.opacity(0.03))
                    .frame(width: 54, height: 54)
                
                BreathingMicIcon(isListening: sttService.isListening && !sttService.isPaused)
            }
            
            // The overlay sits on a user-adjustable translucent backdrop that can
            // go down to 50% — whatever is behind the window reads straight
            // through it. Text alpha and backdrop alpha multiply, so sub-60%
            // styling on 10–11pt type left this copy genuinely unreadable over a
            // busy desktop. These now sit on `.primary`/`.secondary` at full
            // strength and rely on weight and size for hierarchy instead.
            VStack(spacing: 4) {
                Text(sttService.isPaused ? "Paused" : (sttService.isListening ? "Listening for your question…" : "Ready to start"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)

                Text(sttService.isPaused
                     ? "Not listening and not using credits. Click Resume to continue."
                     : (sttService.isListening ? "Speak naturally to generate real-time AI answers" : "Click 'Start Meeting' above to begin transcription"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)

                if !sttService.isListening {
                    // The key as a keycap, not inline text, so it reads as a key to press.
                    HStack(spacing: 5) {
                        Text("Tip: Press")
                        Keycap(ShortcutCatalog.label("toggle"))
                        Text("to show or hide the overlay")
                    }
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
    }

    // ── Supporting UI Elements ───────────────────────────────────────

    private struct BreathingMicIcon: View {
        let isListening: Bool
        @State private var breathe = false

        var body: some View {
            Image(systemName: "waveform.and.mic")
                .font(.system(size: 24))
                .foregroundStyle(isListening ? .brandOrange : .secondary)
                .scaleEffect(breathe ? 1.15 : 1.0)
                // Was 0.6–0.8 on top of an already-faded colour, which left the
                // glyph invisible on a translucent backdrop.
                .opacity(breathe ? 1.0 : 0.85)
                .onAppear { setBreathing(isListening) }
                // The animation used to latch on first appear and never restart.
                // The overlay is normally already on screen showing "Ready to
                // start", so by the time a meeting began `breathe` was stuck at
                // its end value and the icon sat perfectly still. Driving it from
                // `isListening` also stops the repeating animation when idle.
                .onChange(of: isListening) { _, listening in setBreathing(listening) }
        }

        private func setBreathing(_ listening: Bool) {
            guard listening else {
                withAnimation(.easeOut(duration: 0.2)) { breathe = false }
                return
            }
            withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                breathe = true
            }
        }
    }

    // ── Footer ────────────────────────────────────────────────────────

    /// The footer now only carries answer alternatives. With the category chip
    /// moved into the answer header, an answer without alternates would leave a
    /// divider over an empty row.
    private var footerHasContent: Bool {
        guard responseManager.currentResponse != nil else { return false }
        return !responseManager.alternatives.isEmpty
            || responseManager.isGeneratingAlternatives
            || responseManager.canLoadAlternativesOnDemand
            || responseManager.alternativeErrorMessage != nil
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            if responseManager.currentResponse != nil {
                Spacer()

                // More responses button (consolidates alternatives + regenerate)
                if !responseManager.alternatives.isEmpty {
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                            responseManager.cycleToNextAlternative()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            ZStack {
                                Circle()
                                    .fill(Color.statusInfo.opacity(0.12))
                                    .frame(width: 18, height: 18)
                                Image(systemName: "square.stack.3d.up.fill")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.statusInfo)
                            }
                            .numberedSlot(alternatesNumber, size: 16)
                            
                            Text("More responses")
                            
                            Text("\(responseManager.selectedAlternativeIndex + 1)/\(responseManager.alternatives.count + 1)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(.statusInfo)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.statusInfo.opacity(0.08)))
                        }
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.leading, 4)
                        .padding(.trailing, 6)
                        .padding(.vertical, 4)
                        .background(
                            ZStack {
                                Capsule()
                                    .fill(Color.primary.opacity(0.06))
                                Capsule()
                                    .fill(Color.primary.opacity(0.05))
                            }
                            .overlay(Capsule().stroke(
                                LinearGradient(colors: [Color.primary.opacity(0.15), Color.clear], startPoint: .topLeading, endPoint: .bottomTrailing),
                                lineWidth: 0.5
                            ))
                        )
                    }
                    .buttonStyle(.plain)
                    .help("View alternative AI responses (\(MeetingShortcut.alternatesLabel))")
                } else if responseManager.isGeneratingAlternatives {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.55)
                            .tint(.statusInfo)
                        Text("Exploring variants…")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        ZStack {
                            Capsule().fill(colorScheme == .dark ? Color.black.opacity(0.3) : Color.white.opacity(0.4))
                            Capsule().fill(Color.primary.opacity(0.06))
                        }
                    )
                } else if responseManager.canLoadAlternativesOnDemand {
                    GenerateAlternatesButton(number: alternatesNumber) {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                            responseManager.loadAlternativesForCurrentResponse()
                        }
                    }
                }

                // `alternativeErrorMessage` was assigned in three places and
                // rendered in none, so a failed or empty generation was
                // completely silent: the user pressed "Generate alternates",
                // nothing happened, and nothing said why.
                if let alternativeError = responseManager.alternativeErrorMessage {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 10))
                        Text(alternativeError)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(.brandOrange.opacity(0.9))
                    .padding(.leading, 8)
                    .transition(.opacity)
                    .accessibilityLabel("Alternates unavailable: \(alternativeError)")
                }
            } else if responseManager.isGenerating {
                // Intentionally silent. The header already says "Generating
                // response" and the response panel already says "Composing…";
                // a third label here made one operation look like three
                // different things happening at once.
                Spacer()
            } else if streamingText.isEmpty && hasTranscript {
                HStack(spacing: 4) {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(colorScheme == .light ? Color(red: 0.8, green: 0.5, blue: 0) : .brandOrange)
                    Text("Paused (Candidate Speaking)")
                        .font(.system(size: 10))
                        .foregroundStyle(colorScheme == .light ? Color(red: 0.8, green: 0.5, blue: 0).opacity(0.9) : .brandOrange.opacity(0.8))
                }
                Spacer()
            }
        }
    }

    // ── Helpers ───────────────────────────────────────────────────────

    private func scheduleResponseAutoScroll(action: @escaping @MainActor () -> Void) {
        responseAutoScrollTask?.cancel()
        responseAutoScrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            guard !Task.isCancelled else { return }
            action()
        }
    }

    private func copyResponse() {
        // Find best text to copy: current streaming or last successful history item
        guard responseManager.copyAnswerToPasteboard() else { return }

        withAnimation(.spring(response: 0.25)) { copyConfirm = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { copyConfirm = false }
        }
    }

    private func clearTranscript() {
        guard hasTranscriptContent else {
            // Just a tiny visual bump if clicked while randomly active
            withAnimation(.spring(response: 0.2)) { clearConfirm = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                withAnimation { clearConfirm = false }
            }
            return
        }

        // Store snapshot for undo
        undoSnapshot = (
            history: contextManager.history,
            responses: responseManager.responseHistory
        )

        undoCountdown = 1
        withAnimation(.spring(response: 0.25)) {
            clearConfirm = true
            showUndoToast = true
        }
        withAnimation(.linear(duration: 5.0)) { undoCountdown = 0 }
        ResponseManager.shared.startNewSession()
        hasShownTranscriptPane = false

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            withAnimation { clearConfirm = false }
        }

        // Auto-dismiss undo toast after 5 seconds
        undoDismissTask?.cancel()
        let dismissTask = DispatchWorkItem { [self] in
            withAnimation(.easeOut(duration: 0.3)) {
                showUndoToast = false
                undoSnapshot = nil
            }
        }
        undoDismissTask = dismissTask
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0, execute: dismissTask)
    }

    private func undoClear() {
        guard let snapshot = undoSnapshot else { return }
        undoDismissTask?.cancel()

        // Restore history and responses
        contextManager.restoreHistory(snapshot.history)
        responseManager.restoreResponses(snapshot.responses)

        withAnimation(.spring(response: 0.3)) {
            showUndoToast = false
            undoSnapshot = nil
        }
    }

    // Removed helper in favor of specialized component

}

// MARK: - Specialized Components

struct TranscriptActionButtonStyle: ButtonStyle {
    let color: Color
    let isHovered: Bool
    let isActive: Bool
    @Environment(\.colorScheme) var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            // Keep the hover hit region stationary. Scaling on hover changes
            // the region under the pointer, causing AppKit/SwiftUI to toggle
            // hover repeatedly and visibly flash these toolbar icons. Hover
            // is represented by the stable foreground/background colors; only
            // an intentional click gets a small press response.
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .animation(OverlayMotion.press, value: configuration.isPressed)
    }
}

/// The pill that groups the header's controls. Flat on purpose: see
/// `headerActions` and the overlay's no-Liquid-Glass rule.
struct HeaderActionCapsule<Content: View>: View {
    @ViewBuilder var content: Content

    /// The same surface as the control bar above it (the profile pill, the
    /// Hide Transcript pill): its glass and its top-lit edge. A separate flat
    /// fill here read as a different object sitting under the bar.
    var body: some View {
        HStack(spacing: 2) { content }
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .meetingFlowCapsuleGlass(isInteractive: false)
            .topLitEdge(Capsule())
    }
}

extension View {
    /// A button outside the capsule gets the control bar's own circle surface.
    @ViewBuilder
    func standaloneSurface(_ isOn: Bool, isHovered: Bool) -> some View {
        if isOn {
            meetingFlowCircleGlass(isInteractive: false).topLitEdge(Circle(), isHovered: isHovered)
        } else {
            self
        }
    }

    /// The control bar's hairline: catches light along the top, fades below.
    func topLitEdge<S: InsettableShape>(_ shape: S, isHovered: Bool = false) -> some View {
        overlay {
            shape
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(isHovered ? 0.34 : 0.22), Color.white.opacity(0.04)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75)
                .allowsHitTesting(false)
        }
    }
}

/// The hairline between groups inside a `HeaderActionCapsule`.
struct ActionDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.24))
            .frame(width: 1, height: 14)
            .padding(.horizontal, 5)
            .accessibilityHidden(true)
    }
}

struct TranscriptActionButton: View {
    let icon: String
    let color: Color
    let tooltip: String
    let isActive: Bool
    /// Optional corner glyph, e.g. a padlock on a plan-gated action. Makes the
    /// gate visible before the click rather than only after it.
    var badge: String? = nil
    /// Sits on its own, outside a `HeaderActionCapsule`: draws its own disc.
    var isStandalone = false
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) var colorScheme

    // Hover must blend between concrete colours. Most buttons pass the
    // hierarchical `.secondary` style, and animating from a concrete white to
    // it passed through near-transparent — the icon blinked out under the
    // pointer. Neutral buttons now brighten to a concrete white/black instead.
    private var isNeutral: Bool { color == .secondary }
    private var accent: Color {
        isNeutral ? (colorScheme == .dark ? .white : .black) : color
    }
    private var restingIcon: Color {
        colorScheme == .dark ? Color.white.opacity(0.7) : Color.black.opacity(0.75)
    }
    private var hoverIcon: Color {
        isNeutral ? (colorScheme == .dark ? Color.white.opacity(0.98) : Color.black.opacity(0.88)) : color
    }

    /// The disc behind the icon. Resting buttons inside the capsule have none:
    /// the capsule is the surface, the icon is the control.
    private var disc: Color {
        if isActive { return color.opacity(0.22) }
        if isHovered { return accent.opacity(isNeutral ? 0.10 : 0.16) }
        return .clear
    }

    private var ring: Color {
        if isActive { return color.opacity(0.4) }
        return .clear
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(disc)
                Circle().strokeBorder(ring, lineWidth: 0.75)

                Image(systemName: icon)
                    // Standalone (the live bar's Large text and Key points): the same
                    // 28pt disc and 14pt glyph as the "···" and Stop buttons beside it.
                    .font(.system(size: isStandalone ? 14 : 13, weight: isActive ? .semibold : .medium))
                    .foregroundStyle(isActive ? color : (isHovered ? hoverIcon : restingIcon))

                if let badge {
                    Image(systemName: badge)
                        .font(.system(size: 7, weight: .black))
                        .foregroundStyle(Color.brandOrange)
                        .padding(2)
                        .background(
                            Circle().fill(colorScheme == .dark ? Color.black : Color.white)
                        )
                        .offset(x: 9, y: 8)
                }
            }
            .frame(width: 28, height: 28)
            .standaloneSurface(isStandalone, isHovered: isHovered)
        }
        .buttonStyle(TranscriptActionButtonStyle(color: color, isHovered: isHovered, isActive: isActive))
        .contentShape(Circle())
        .help(tooltip)
        .accessibilityLabel(tooltip)
        .onHover { hovering in
            // Paint only (disc, ring, icon colour) — never size, layout or a
            // shadow. Quick in, softer out, so a pointer passing along the row
            // reads as a light sweep rather than a strobe.
            withAnimation(hovering
                          ? OverlayMotion.surface(OverlayMotion.quick)
                          : .easeOut(duration: OverlayMotion.fast)) {
                isHovered = hovering
            }
        }
    }
}

// MARK: - Glance Bullets

/// The answer reduced to the few words per point that carry it.
///
/// Full prose is unreadable while you are the one speaking, so this trades
/// completeness for something that can be taken in at a glance. The prose is
/// always one toggle away — this replaces the reading, not the answer.
struct GlanceBulletsView: View {
    let bullets: [String]
    let fontSize: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(bullets.enumerated()), id: \.offset) { _, bullet in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Circle()
                        .fill(Color.brandOrange)
                        .frame(width: 5, height: 5)
                        .offset(y: -2)
                    Text(bullet)
                        .font(.system(size: fontSize, weight: .regular, design: .rounded))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Key points: \(bullets.joined(separator: ". "))")
    }
}

// MARK: - Live Facts Strip

/// Numbers, names, dates and terms from the last minute of conversation.
///
/// The most frequent thing a person loses mid-meeting is not the argument, it's
/// a figure or a name from thirty seconds ago — and scrolling the transcript to
/// find it is not something anyone can do while talking. Pinning them costs
/// nothing: they are extracted from the transcript that already exists.
struct LiveFactsStrip: View {
    let facts: [LiveAssistService.LiveFactItem]
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(facts) { fact in
                    HStack(spacing: 4) {
                        Image(systemName: fact.kind.iconName)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(colorScheme == .light ? Color.primary.opacity(0.62) : Color.secondary)
                        Text(fact.text)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    // Light mode: a real white chip with a firmer edge. An 8% tint
                    // of the text colour sank into the translucent panel.
                    .background(
                        Capsule().fill(colorScheme == .light ? Color.white.opacity(0.78) : Color.primary.opacity(0.08))
                    )
                    .overlay(
                        Capsule().strokeBorder(Color.primary.opacity(colorScheme == .light ? 0.18 : 0.10),
                                               lineWidth: colorScheme == .light ? 0.75 : 0.5)
                    )
                    .textSelection(.enabled)
                }
            }
            .padding(.horizontal, 14)
        }
        .frame(height: 28)
        .accessibilityLabel("Mentioned recently: \(facts.map(\.text).joined(separator: ", "))")
    }
}

// MARK: - Capture Upgrade Prompt

/// Explains the screen-capture plan gate in place.
///
/// Clicking the locked camera used to publish `.settingsOpenRequested` directly,
/// which threw the full Settings window over a live meeting with no sentence
/// anywhere saying what had happened. Opening Settings is still available — it's
/// just now a choice the user makes after reading why.
struct CaptureUpgradePrompt: View {
    @Binding var isPresented: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: "camera.viewfinder")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Color.brandOrange)
                Text("Screen capture isn't included in your plan")
                    .font(.system(size: 13, weight: .semibold))
            }

            Text("Capture a window during a meeting and Meeting Flow reads the problem on screen, then works the solution out with you. Free accounts get 5 captures a month; paid plans have no cap beyond their credits.")
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Spacer()
                Button("Not now") { isPresented = false }
                    .buttonStyle(.pill)
                Button("See plans") {
                    isPresented = false
                    EventBus.shared.publish(.settingsOpenRequested(tab: "Subscription"))
                }
                .buttonStyle(.borderedProminent)
                .tint(Color.brandOrange)
            }
        }
        .padding(16)
        .frame(width: 320)
    }
}

// MARK: - Capture Status Badge

/// Stepper-style badge showing the screen capture pipeline progress.
/// Shows phase dots + icon + label so the user always knows the current step.
struct CaptureStatusBadge: View {
    let status: String
    let isBusy: Bool
    /// A refusal rather than progress: quiet tint, no success check.
    var isNotice = false

    @State private var pulseState = false
    @State private var spinState = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Current step index: 0 = capture, 1 = analyze, 2 = generate, 3 = done, -1 = other.
    private var currentStep: Int {
        if status.contains("Capturing") { return 0 }
        if status.contains("Analyzing") { return 1 }
        if status.contains("Generating") { return 2 }
        if status.contains("Done") { return 3 }
        return -1
    }

    private let stepIcons = ["camera.viewfinder", "sparkle.magnifyingglass", "cpu", "checkmark.circle.fill"]

    var body: some View {
        let activeColor = isNotice ? Color.secondary : (isBusy ? Color.statusInfo : Color.statusSuccess)

        HStack(spacing: 8) {
            if isNotice {
                Image(systemName: "video.slash")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(activeColor)
            } else if currentStep >= 0, currentStep < 3 {
                // Step dots — filled = completed, pulsing = current, dim = pending
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(i < currentStep ? activeColor : (i == currentStep ? activeColor : Color.primary.opacity(0.15)))
                            .frame(width: 5, height: 5)
                            .overlay(
                                Circle()
                                    .stroke(activeColor.opacity(0.5), lineWidth: 1)
                                    .frame(width: 9, height: 9)
                                    .scaleEffect(i == currentStep && pulseState ? 1.3 : 1.0)
                                    .opacity(i == currentStep ? (pulseState ? 0.2 : 1) : 0)
                            )
                            .overlay(
                                Circle()
                                    .stroke(activeColor.opacity(1.0), lineWidth: 1)
                                    .frame(width: 14, height: 14)
                                    .scaleEffect(i == currentStep ? (pulseState ? 1.6 : 0.6) : 0.6)
                                    .opacity(i == currentStep && pulseState ? 0.0 : (i == currentStep ? 0.5 : 0))
                            )
                    }
                }
                .padding(.trailing, 2)

                Image(systemName: stepIcons[currentStep])
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(activeColor)
                    .scaleEffect(pulseState ? 1.05 : 0.95)
                    .opacity(pulseState ? 0.8 : 1.0)
                    .shadow(color: activeColor.opacity(pulseState ? 0.4 : 0), radius: 2)
            } else if currentStep == 3 {
                Image(systemName: stepIcons[3])
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.statusSuccess)
            } else {
                Image(systemName: isBusy ? "arrow.triangle.2.circlepath" : "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(activeColor)
                    .rotationEffect(.degrees(isBusy ? spinState : 0))
            }

            Text(status)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(activeColor)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: 170, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
                .opacity(isBusy && pulseState ? 0.85 : 1.0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(activeColor.opacity(0.1))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(activeColor.opacity(pulseState ? 0.35 : 0.15), lineWidth: 1)
                )
                .shadow(color: activeColor.opacity(pulseState ? 0.3 : 0.05), radius: pulseState ? 5 : 2, x: 0, y: 0)
        )
        .animation(OverlayMotion.surface(), value: currentStep)
        .onAppear { setBusyLoops(isBusy) }
        .onChange(of: isBusy) { _, newlyBusy in setBusyLoops(newlyBusy) }
    }

    private func setBusyLoops(_ busy: Bool) {
        guard busy, !reduceMotion else {
            // The glow settles. The spin angle resets outside any transaction,
            // so the next busy run starts from zero instead of animating back.
            withAnimation(OverlayMotion.swap()) { pulseState = false }
            spinState = 0
            return
        }
        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
            pulseState = true
        }
        withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
            spinState = 360
        }
    }
}

// MARK: - Audio Level Bars

struct AudioLevelBars: View {
    /// Normalised RMS energy (raw value from STTService — typically 0.0–0.05 for speech).
    let level: Float
    let color: Color
    var barCount: Int = 8
    var barWidth: CGFloat = 2.5
    var spacing: CGFloat = 3

    /// Maps the level and bar index to a display height.
    /// Even at zero level we show a minimal baseline so bars don't vanish.
    private func barHeight(index: Int) -> CGFloat {
        // Normalise against expected speech RMS range (0–0.05)
        let normalised = min(1.0, CGFloat(level) / 0.04)
        // Stagger bars with a sine offset so they form a natural-looking wave shape
        let wave = CGFloat(sin(Double(index) * 0.75) * 0.4 + 0.6)
        return max(3, normalised * wave * 18)
    }

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<barCount, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(color.opacity(0.55))
                    .frame(width: barWidth, height: barHeight(index: i))
                    .animation(.spring(response: 0.15, dampingFraction: 0.55), value: level)
            }
        }
        .frame(height: 22)
    }
}

// MARK: - Shimmer Line

struct ShimmerLine: View {
    let width: CGFloat
    @State private var offset: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(Color.primary.opacity(0.06))
            .frame(width: width, height: 9)
            .overlay(
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(
                        colors: [.clear, .white.opacity(0.09), .clear],
                        startPoint: .leading, endPoint: .trailing))
                    .offset(x: offset * width)
            )
            .clipShape(RoundedRectangle(cornerRadius: 3))
            .onAppear {
                // Reduce Motion keeps the static placeholder bar, without the sweep.
                guard !reduceMotion else { return }
                withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) {
                    offset = 2
                }
            }
    }
}

#Preview {
    OverlayView()
        .frame(width: 500, height: 320)
        .padding()
}

// MARK: - State Extension for Follow-up Caching
extension OverlayView {
    // We add this to OverlayView to handle the caching
    struct FollowUpCacheModifier: ViewModifier {
        let isProlongedSilence: Bool
        let contextManager: ConversationContextManager
        @Binding var cachedFollowUps: [SilenceSuggestion]
        @Binding var isLoadingFollowUps: Bool
        @Binding var followUpRequestID: UUID
        
        func body(content: Content) -> some View {
            content
                .onChange(of: isProlongedSilence) {
                    if isProlongedSilence {
                        let requestID = UUID()
                        followUpRequestID = requestID
                        cachedFollowUps = []
                        isLoadingFollowUps = true

                        let profile = ProfileManager.shared.activeProfile
                        let snapshot = FollowUpContextAnalyzer.snapshot(from: contextManager.history)
                        if !snapshot.hasCandidateParticipation {
                            cachedFollowUps = []
                            isLoadingFollowUps = false
                            return
                        }

                        Task {
                            let suggestions = await PrefetchManager.shared.suggestionsForSilence(
                                snapshot: snapshot,
                                profile: profile,
                                maxResults: 3
                            )

                            await MainActor.run {
                                guard followUpRequestID == requestID else { return }
                                cachedFollowUps = suggestions
                                isLoadingFollowUps = false
                            }
                        }
                    } else {
                        followUpRequestID = UUID()
                        cachedFollowUps = []
                        isLoadingFollowUps = false
                    }
                }
        }
    }
}

// MARK: - Metronome Component

struct MetronomeDot: View {
    let state: STTService.DeliveryState
    
    @Environment(\.colorScheme) var colorScheme
    
    var color: Color {
        let isLight = colorScheme == .light
        switch state {
        case .good: return isLight ? Color(red: 0, green: 0.6, blue: 0.2) : .statusSuccess
        case .tooFast: return isLight ? Color(red: 0.8, green: 0, blue: 0) : .statusDanger
        case .monotone: return isLight ? Color(red: 0, green: 0.3, blue: 0.8) : .statusInfo
        }
    }
    
    var label: String {
        switch state {
        case .good: return "PACE: GOOD"
        case .tooFast: return "SLOW DOWN"
        case .monotone: return "VARY TONE"
        }
    }
    
    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.5), radius: 3)
                // Still: the colour and label carry the cue. A pulse that never
                // stops is motion the eye keeps returning to mid-answer.
            
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(colorScheme == .light ? 1.0 : 0.8))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            ZStack {
                Capsule().fill(Color.primary.opacity(0.06))
                Capsule().fill(color.opacity(colorScheme == .light ? 0.08 : 0.06))
                
                // Liquid Specular Highlight
                Capsule()
                    .stroke(
                        LinearGradient(
                            colors: [Color.white.opacity(colorScheme == .light ? 0.8 : 0.4), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 0.6
                    )
            }
        )
        .overlay(
            Capsule()
                .strokeBorder(color.opacity(colorScheme == .light ? 0.4 : 0.15), lineWidth: 0.5)
        )
        .clipShape(Capsule())
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: state)
        .transition(.badge)
    }
}

// MARK: - Generate alternates

/// The blue glass pill under an answer. Hover deepens the tint and border and
/// lifts the sparkle, so the pointer gets an answer before the click; the press
/// scales it down (`overlayPress`).
private struct GenerateAlternatesButton: View {
    /// ⌥⌘6, shown in place of the sparkle while ⌥⌘ is held.
    var number: Int? = nil
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.statusInfo)
                    .scaleEffect(isHovered && !reduceMotion ? 1.12 : 1)
                    .rotationEffect(.degrees(isHovered && !reduceMotion ? -10 : 0))
                    .numberedSlot(number, size: 14)
                Text("Generate alternates")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(colorScheme == .light
                                     ? Color.statusInfo
                                     : Color.primary.opacity(isHovered ? 1 : 0.85))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                ZStack {
                    Capsule()
                        .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.50))
                    Capsule()
                        .fill(Color.statusInfo.opacity(isHovered ? 0.16 : 0.05))
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                }
            )
            .overlay(
                ZStack {
                    Capsule()
                        .stroke(Color.white.opacity(colorScheme == .light ? 0.25 : 0.10), lineWidth: 0.5)
                    Capsule()
                        .strokeBorder(Color.statusInfo.opacity(isHovered ? 0.5 : 0.25), lineWidth: isHovered ? 0.8 : 0.5)
                }
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.overlayPress)
        .onHover { hovering in
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : OverlayMotion.hover) {
                isHovered = hovering
            }
        }
        .modifier(PointingHandCursor())
        .help("Show other ways to say this answer")
    }
}

/// The link cursor where macOS supports it, so the pill reads as clickable.
private struct PointingHandCursor: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.pointerStyle(.link)
        } else {
            content
        }
    }
}


// MARK: - Refined layout pieces

/// Glance as one icon in the answer header (it used to be a circle on the bar).
private struct RefinedReadingPills: View {
    @AppStorage("isGlanceMode") private var isGlanceMode: Bool = false

    var body: some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { isGlanceMode.toggle() }
        } label: {
            Image(systemName: isGlanceMode ? "list.bullet.rectangle.fill" : "list.bullet.rectangle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(isGlanceMode ? Color.statusInfo : Color.primary.opacity(0.85))
                .frame(width: 26, height: 26)
                .background(Circle().fill(isGlanceMode ? Color.statusInfo.opacity(0.16) : Color.primary.opacity(0.09)))
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6))
        }
        .buttonStyle(.overlayPress)
        .help("Key points only (\(MeetingShortcut.glanceLabel))")
        .accessibilityLabel("Glance")
        .accessibilityValue(isGlanceMode ? "On" : "Off")
    }
}
