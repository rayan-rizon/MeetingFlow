import AppKit
import SwiftUI

// MARK: - TranscriptPanelView

enum TranscriptTimelineItem: Identifiable {
    case committed(ConversationTurn)
    case liveInterviewer(startedAt: Date)
    case liveCandidate(startedAt: Date)


    var id: String {
        switch self {
        case .committed(let turn):
            return "committed-\(turn.id)"
        case .liveInterviewer:
            return "live-interviewer"
        case .liveCandidate:
            return "live-candidate"
        }
    }

    var timestamp: Date {
        switch self {
        case .committed(let turn):
            return turn.timestamp
        case .liveInterviewer(let startedAt), .liveCandidate(let startedAt):
            return startedAt
        }
    }

    static func chronological(_ items: [Self]) -> [Self] {
        items.sorted {
            if $0.timestamp == $1.timestamp {
                return $0.id < $1.id
            }
            return $0.timestamp < $1.timestamp
        }
    }

    var isLive: Bool {
        switch self {
        case .committed:                    return false
        case .liveInterviewer, .liveCandidate: return true
        }
    }

    /// Builds the display order: finalised lines in speech-time order, then the
    /// lines being spoken right now.
    ///
    /// Live rows are deliberately pinned below every committed row rather than
    /// sorted in among them. Sorting them chronologically means a live row moves
    /// whenever its turn restarts — its `startedAt` is re-stamped when a lane
    /// re-opens — so rows visibly swapped places mid-sentence. A line still being
    /// spoken is by definition the newest thing in the meeting, so the bottom is
    /// also where it belongs.
    static func ordered(committed: [Self], live: [Self]) -> [Self] {
        chronological(committed.filter { !$0.isLive })
            + chronological(live.filter { $0.isLive })
    }
}

enum CandidateLiveTranscriptPresentation {
    static func shouldShowBubble(
        isListening: Bool,
        suppressionActive: Bool,
        liveText: String,
        latestCommittedText: String,
        justCommitted: Bool
    ) -> Bool {
        guard isListening else { return false }
        guard !suppressionActive else { return false }

        let normalizedLiveText = liveText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCommittedText = latestCommittedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let handedOffToHistory = justCommitted &&
            !normalizedLiveText.isEmpty &&
            normalizedLiveText == normalizedCommittedText

        return !normalizedLiveText.isEmpty && !handedOffToHistory
    }
}

enum SpeakerLiveTranscriptPresentation {
    /// Whether the speaker lane is *doing* anything right now.
    ///
    /// This deliberately includes VAD and transcription states, not just text.
    /// Visibility is no longer decided by this value alone — `LiveTranscriptPresence`
    /// holds the bubble through the gaps between chunks — so reporting activity
    /// early lets the bubble open with level bars and then fill with words,
    /// instead of popping into existence once the first partial lands.
    static func hasActivity(
        isListening: Bool,
        liveText: String,
        isCloudProcessing: Bool,
        isSpeechDetected: Bool,
        hasRecentEnergy: Bool
    ) -> Bool {
        guard isListening else { return false }

        if !liveText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }

        return isCloudProcessing || isSpeechDetected || hasRecentEnergy
    }
}

// MARK: - Scroll tracking

/// Geometry of the transcript's scrolled content, reported from inside the
/// scroll view so the panel can tell "the user is reading history" apart from
/// "the user is following the live conversation".
private struct TranscriptScrollMetrics: Equatable {
    var contentHeight: CGFloat = 0
    /// Content top relative to the viewport. 0 at the top, negative once scrolled.
    var contentTop: CGFloat = 0
}

private struct TranscriptScrollMetricsKey: PreferenceKey {
    static let defaultValue = TranscriptScrollMetrics()
    static func reduce(value: inout TranscriptScrollMetrics, nextValue: () -> TranscriptScrollMetrics) {
        value = nextValue()
    }
}

/// Decides whether the transcript should stay glued to the newest words.
///
/// Deliberately an object rather than view state: the raw geometry changes on
/// every scrolled frame, and storing that in `@State` would re-evaluate the
/// whole transcript list — every bubble — while the user is dragging. Only the
/// follow decision is published, and that flips a handful of times per session.
@MainActor
final class TranscriptScrollTracker: ObservableObject {
    /// How far from the bottom still counts as "following the conversation".
    /// Generous enough that a partial growing by a line or two mid-update does
    /// not read as the user deliberately scrolling away.
    static let followThreshold: CGFloat = 120

    @Published private(set) var isFollowingLive = true

    /// Auto-scroll is a live-conversation behaviour. Reading a search result or
    /// the pinned list is a deliberate, stationary act.
    var isEnabled = true {
        didSet {
            guard isEnabled != oldValue else { return }
            if isEnabled { isFollowingLive = true }
        }
    }

    private var contentHeight: CGFloat = 0
    private var contentTop: CGFloat = 0
    private var viewportHeight: CGFloat = 0
    /// Programmatic scrolls move the content themselves; the geometry they
    /// produce must never be mistaken for the user scrolling away.
    private var ignoreUpdatesUntil: Date = .distantPast

    var distanceFromBottom: CGFloat {
        max(0, contentHeight + contentTop - viewportHeight)
    }

    func updateViewport(height: CGFloat) {
        guard viewportHeight != height else { return }
        viewportHeight = height
        refresh()
    }

    /// - Parameters:
    ///   - height: total height of the scrolled content.
    ///   - top: the content's top edge relative to the viewport — `0` at the top
    ///     of the transcript, increasingly negative as it is scrolled down.
    func updateContent(height: CGFloat, top: CGFloat) {
        contentHeight = height
        contentTop = top
        refresh()
    }

    /// Called around every programmatic scroll.
    func beginProgrammaticScroll(settleSeconds: TimeInterval = 0.4) {
        ignoreUpdatesUntil = Date().addingTimeInterval(settleSeconds)
    }

    func resumeFollowing() {
        beginProgrammaticScroll()
        isFollowingLive = true
    }

    /// A real scroll gesture is an explicit request to read history. Mark it
    /// immediately, before the next streaming partial can call `scrollTo` and
    /// pull the reader back to the bottom.
    func pauseFollowingForManualScroll() {
        ignoreUpdatesUntil = .distantPast
        isFollowingLive = false
    }

    private func refresh() {
        guard isEnabled else { return }
        guard Date() >= ignoreUpdatesUntil else { return }

        let shouldFollow = distanceFromBottom <= Self.followThreshold
        guard shouldFollow != isFollowingLive else { return }
        isFollowingLive = shouldFollow
    }
}

/// Passive AppKit bridge for real macOS scroll input. A SwiftUI `DragGesture`
/// does not reliably fire for mouse wheels or two-finger trackpad scrolling, so
/// streaming partials could immediately pull the reader back to the bottom.
/// This monitor observes only events inside the transcript viewport and returns
/// every event untouched to the native scroll view.
private struct TranscriptScrollWheelObserver: NSViewRepresentable {
    let onScroll: () -> Void

    func makeNSView(context: Context) -> ScrollWheelObservationView {
        ScrollWheelObservationView(onScroll: onScroll)
    }

    func updateNSView(_ nsView: ScrollWheelObservationView, context: Context) {
        nsView.onScroll = onScroll
    }

    static func dismantleNSView(_ nsView: ScrollWheelObservationView, coordinator: ()) {
        nsView.stopMonitoring()
    }
}

private final class ScrollWheelObservationView: NSView {
    var onScroll: () -> Void
    private var monitor: Any?

    init(onScroll: @escaping () -> Void) {
        self.onScroll = onScroll
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.window === self.window else { return event }
            let point = self.convert(event.locationInWindow, from: nil)
            guard self.bounds.contains(point), abs(event.scrollingDeltaY) > 0 else { return event }
            self.onScroll()
            return event
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func stopMonitoring() {
        guard let monitor else { return }
        NSEvent.removeMonitor(monitor)
        self.monitor = nil
    }

    deinit {
        stopMonitoring()
    }
}


/// Feeds every engine state that can hold a live row open back into the presence
/// model.
///
/// Extracted from the panel's body purely for the compiler: ten chained
/// `onChange` modifiers on top of the rest of the view pushed the body past what
/// the type checker will solve. Activity signals only ever *hold* a row open,
/// never open one, so none of them move the scroll position.
private struct EngineActivitySync: ViewModifier {
    @ObservedObject var sttService: STTService
    let sync: () -> Void
    let reset: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: sttService.isSpeakerSpeechActive) { _, _ in sync() }
            .onChange(of: sttService.isSpeechDetected) { _, _ in sync() }
            .onChange(of: sttService.isSystemCloudTranscribing) { _, _ in sync() }
            .onChange(of: sttService.isSystemTranscribing) { _, _ in sync() }
            .onChange(of: sttService.isMicCloudTranscribing) { _, _ in sync() }
            .onChange(of: sttService.isMicTranscribing) { _, _ in sync() }
            .onChange(of: sttService.isCandidateLiveTranscriptSuppressed) { _, _ in sync() }
            .onChange(of: sttService.isCandidateAttributionPending) { _, _ in sync() }
            .onChange(of: sttService.isListening) { _, listening in
                if listening { sync() } else { reset() }
            }
    }
}

struct TranscriptPanelView: View {
    @ObservedObject var sttService: STTService
    @ObservedObject var contextManager: ConversationContextManager
    @Binding var searchQuery: String
    @Binding var isSearching: Bool

    @AppStorage("transcriptFontSize") private var transcriptFontSize: Double = 13.0
    @Environment(\.colorScheme) private var colorScheme

    @State private var showingOnlyPinned = false
    /// Holds live bubbles on screen across the gaps STT engines leave between
    /// chunks, so a speaker's row no longer vanishes and reappears mid-sentence.
    @StateObject private var presence = LiveTranscriptPresence()

    // MARK: - Scroll state

    private static let bottomAnchorID = "transcript-bottom"
    private static let scrollSpace = "transcript-scroll"

    /// Keeps the newest words in sight while the user is following the
    /// conversation, and gets out of the way the moment they scroll up to read
    /// back — live text no longer yanks the page out from under them.
    @StateObject private var scrollTracker = TranscriptScrollTracker()

    /// Auto-scroll is a live-conversation behaviour. Reading a search result or
    /// the pinned list is a deliberate, stationary act.
    private var autoScrollEnabled: Bool {
        !isSearching && !showingOnlyPinned
    }

    /// History filtered by active search query and pinned state.
    private var filteredHistory: [ConversationTurn] {
        var results = contextManager.history.filter { $0.speaker != .ai }
        
        if showingOnlyPinned {
            results = results.filter { contextManager.pinnedTurnIDs.contains($0.id) }
        }
        
        if isSearching && !searchQuery.isEmpty {
            results = results.filter { $0.text.localizedCaseInsensitiveContains(searchQuery) }
        }
        
        return results
    }

    /// Live partials and committed turns share one speech-time timeline. Keeping
    /// live bubbles in a fixed footer made a slower candidate final appear after
    /// a later speaker final until recognition completed.
    private var timelineItems: [TranscriptTimelineItem] {
        let committed = filteredHistory.map(TranscriptTimelineItem.committed)

        // Search and pinned-only modes intentionally remain stable snapshots.
        guard !isSearching, !showingOnlyPinned else {
            return TranscriptTimelineItem.chronological(committed)
        }

        var live: [TranscriptTimelineItem] = []
        if presence.speaker.isVisible {
            live.append(.liveInterviewer(startedAt: presence.speaker.startedAt))
        }
        if presence.candidate.isVisible {
            live.append(.liveCandidate(startedAt: presence.candidate.startedAt))
        }

        return TranscriptTimelineItem.ordered(committed: committed, live: live)
    }

    // MARK: - Presence inputs

    private var speakerHasActivity: Bool {
        SpeakerLiveTranscriptPresentation.hasActivity(
            isListening: sttService.isListening,
            liveText: sttService.speakerPartialTranscript,
            isCloudProcessing: sttService.isSystemCloudTranscribing || sttService.isSystemTranscribing,
            isSpeechDetected: sttService.isSpeakerSpeechActive,
            hasRecentEnergy: sttService.systemAudioLevel > (AppConfig.systemAudioEnergyThreshold * 0.85)
        )
    }

    private var candidateSuppressed: Bool {
        sttService.isCandidateLiveTranscriptSuppressed || sttService.isCandidateAttributionPending
    }

    private var candidateHasActivity: Bool {
        guard sttService.isListening, !candidateSuppressed else { return false }
        if !sttService.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        return sttService.isMicCloudTranscribing || sttService.isMicTranscribing || sttService.isSpeechDetected
    }

    /// Push the current engine state into the presence model. Called from every
    /// `onChange` that can move a lane, so visibility is decided in one place.
    private func syncPresence() {
        presence.update(
            .speaker,
            hasActivity: speakerHasActivity,
            text: sttService.speakerPartialTranscript,
            turnStartedAt: sttService.systemTurn.startedAt
        )

        presence.update(
            .candidate,
            hasActivity: candidateHasActivity,
            // Suppressed candidate audio must never occupy the lane, even if a
            // stale partial is still hanging around.
            text: candidateSuppressed ? "" : sttService.partialTranscript,
            turnStartedAt: sttService.micTurn.startedAt
        )
    }

    // MARK: - Scrolling

    /// Keep the newest words in view.
    ///
    /// Live partials arrive several times a second, so they scroll without an
    /// animation — an animated scroll per partial never finishes before the next
    /// one starts, which is what made the transcript feel like it was sliding
    /// around instead of streaming. Committed turns are rarer and get a short
    /// ease so the hand-off reads as movement rather than a jump.
    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard autoScrollEnabled, scrollTracker.isFollowingLive else { return }
        scrollTracker.beginProgrammaticScroll()

        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
        }
    }

    private func jumpToLatest(_ proxy: ScrollViewProxy) {
        scrollTracker.resumeFollowing()
        withAnimation(.easeOut(duration: 0.28)) {
            proxy.scrollTo(Self.bottomAnchorID, anchor: .bottom)
        }
    }


    // MARK: - Content

    // Extracted from `body`: SwiftUI type-checks a view's whole body as one
    // expression, and inlining these pushed it past what the compiler will solve.

    @ViewBuilder
    private var filterEmptyState: some View {
        if filteredHistory.isEmpty && isSearching && !searchQuery.isEmpty {
            emptyState(
                icon: "magnifyingglass",
                title: "No matches found",
                actionTitle: "Clear search",
                action: { withAnimation { searchQuery = ""; isSearching = false } }
            )
        } else if filteredHistory.isEmpty && showingOnlyPinned {
            emptyState(icon: "pin.slash", title: "No pinned lines")
        }
    }

    private func emptyState(
        icon: String,
        title: String,
        actionTitle: String? = nil,
        action: (() -> Void)? = nil
    ) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 20))
                .foregroundStyle(.secondary.opacity(0.4))
            Text(title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary.opacity(0.7))
            if let actionTitle, let action {
                Button(action: action) {
                    Text(actionTitle)
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.blue)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    @ViewBuilder
    private var timelineRows: some View {
            ForEach(timelineItems) { item in
                switch item {
                case .committed(let turn):
                    TranscriptRow(
                        turn: turn,
                        fontSize: CGFloat(transcriptFontSize),
                        isPinned: contextManager.pinnedTurnIDs.contains(turn.id),
                        searchHighlight: isSearching ? searchQuery : nil,
                        onTogglePin: { contextManager.togglePin(turn.id) }
                    )
                    .id(item.id)

                case .liveInterviewer:
                    LiveTranscriptRow(
                        speaker: .interviewer,
                        // Retained text, not the raw partial: the engine
                        // blanks the partial between chunks and the row
                        // must not flash empty while it is still shown.
                        text: presence.speaker.text,
                        fontSize: CGFloat(transcriptFontSize),
                        level: sttService.systemAudioLevel,
                        isModelLoading: sttService.isModelLoading,
                        isCloudProcessing: sttService.isSystemCloudTranscribing || sttService.isSystemTranscribing
                    )
                    .id(item.id)
                    .transition(.identity)

                case .liveCandidate:
                    LiveTranscriptRow(
                        speaker: .candidate,
                        text: presence.candidate.text,
                        fontSize: CGFloat(transcriptFontSize),
                        level: sttService.micLevel,
                        isModelLoading: sttService.isModelLoading,
                        isCloudProcessing: sttService.isMicCloudTranscribing || sttService.isMicTranscribing,
                        isMicrophoneOnly: !sttService.isSystemAudioServiceRunning
                    )
                    .id(item.id)
                    .transition(.identity)
                }
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            // ── Transcript Search Bar ──────────────────────────────
            if isSearching {
                TranscriptSearchBar(
                    searchQuery: $searchQuery,
                    isSearching: $isSearching,
                    pinnedCount: contextManager.pinnedTurnIDs.count
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            // ── Pinned Turns Badge ─────────────────────────────────
            if !contextManager.pinnedTurnIDs.isEmpty && !isSearching {
                HStack(spacing: 0) {
                    // A chip, not a full-width row: the whole strip used to be
                    // clickable, so a click anywhere near the top of the
                    // transcript silently filtered it down to pinned lines.
                    Button(action: {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showingOnlyPinned.toggle()
                        }
                    }) {
                        HStack(spacing: 4) {
                            Image(systemName: showingOnlyPinned ? "pin.fill" : "pin")
                                .font(.system(size: 8, weight: .semibold))
                            Text("\(contextManager.pinnedTurnIDs.count) pinned")
                                .font(.system(size: 9, weight: .semibold, design: .rounded))
                                .contentTransition(.numericText())
                            if showingOnlyPinned {
                                Image(systemName: "xmark")
                                    .font(.system(size: 7, weight: .bold))
                            }
                        }
                        .foregroundStyle(Color.brandOrange)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(
                            Capsule().fill(Color.brandOrange.opacity(showingOnlyPinned ? 0.18 : 0.08))
                        )
                        .overlay(
                            Capsule().strokeBorder(
                                Color.brandOrange.opacity(showingOnlyPinned ? 0.5 : 0.2),
                                lineWidth: showingOnlyPinned ? 1 : 0.5
                            )
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help(showingOnlyPinned ? "Show the whole transcript" : "Show pinned lines only")
                    .animation(.easeInOut(duration: 0.2), value: showingOnlyPinned)

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 6)
                .transition(.opacity)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 2) {
                        filterEmptyState

                        timelineRows

                        // Scroll anchor
                        Color.clear.frame(height: 1).id(Self.bottomAnchorID)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .background(
                        GeometryReader { contentGeometry in
                            Color.clear.preference(
                                key: TranscriptScrollMetricsKey.self,
                                value: TranscriptScrollMetrics(
                                    contentHeight: contentGeometry.size.height,
                                    contentTop: contentGeometry.frame(in: .named(Self.scrollSpace)).minY
                                )
                            )
                        }
                    )
                }
                .coordinateSpace(name: Self.scrollSpace)
                // Reading surface. Rows carry no card of their own any more, so
                // this is what separates the words from the desktop behind the
                // panel — the overlay's own glass is user-dimmable and cannot be
                // relied on to keep the transcript legible.
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(colorScheme == .dark
                              ? Color.black.opacity(0.42)
                              : Color.white.opacity(0.62))
                )
                .background(
                    GeometryReader { viewportGeometry in
                        Color.clear
                            .onAppear { scrollTracker.updateViewport(height: viewportGeometry.size.height) }
                            .onChange(of: viewportGeometry.size.height) { _, height in
                                scrollTracker.updateViewport(height: height)
                            }
                    }
                )
                .background(
                    TranscriptScrollWheelObserver {
                        scrollTracker.pauseFollowingForManualScroll()
                    }
                )
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                .onPreferenceChange(TranscriptScrollMetricsKey.self) { metrics in
                    scrollTracker.updateContent(
                        height: metrics.contentHeight,
                        top: metrics.contentTop
                    )
                }
                // ── Jump to latest ────────────────────────────────────
                // Only offered while the user is genuinely reading back; the
                // transcript otherwise stays glued to the newest words.
                .overlay(alignment: .bottom) {
                    if !scrollTracker.isFollowingLive && autoScrollEnabled {
                        JumpToLatestButton { jumpToLatest(proxy) }
                            .padding(.bottom, 12)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.easeOut(duration: 0.18), value: scrollTracker.isFollowingLive)
                .onChange(of: contextManager.history) { _, history in
                    // Hand the live row off to its committed bubble the moment the
                    // turn lands in history, so the same sentence is never on
                    // screen twice.
                    if let lastSpeaker = history.last(where: { $0.speaker == .interviewer })?.text {
                        presence.commit(.speaker, committedText: lastSpeaker)
                    }
                    if let lastCandidate = history.last(where: { $0.speaker == .candidate })?.text {
                        presence.commit(.candidate, committedText: lastCandidate)
                    }

                    scrollToLatest(proxy, animated: true)
                }
                // Live partials arrive several times a second, so they move the
                // view without an animation: an animated scroll never settles
                // before the next partial restarts it, which is what made the
                // transcript feel like it was sliding rather than streaming.
                .onChange(of: sttService.partialTranscript) { _, _ in
                    syncPresence()
                    if presence.candidate.isVisible {
                        scrollToLatest(proxy, animated: false)
                    }
                }
                .onChange(of: sttService.speakerPartialTranscript) { _, _ in
                    syncPresence()
                    if presence.speaker.isVisible {
                        scrollToLatest(proxy, animated: false)
                    }
                }
                .modifier(EngineActivitySync(
                    sttService: sttService,
                    sync: syncPresence,
                    reset: presence.reset
                ))
                .onChange(of: contextManager.pinnedTurnIDs) { _, pinnedIDs in
                    if pinnedIDs.isEmpty {
                        showingOnlyPinned = false
                    }
                }
                // Leaving search or the pinned filter returns to the live tail —
                // otherwise the panel silently keeps a stale reading position.
                .onChange(of: autoScrollEnabled) { _, enabled in
                    scrollTracker.isEnabled = enabled
                    guard enabled else { return }
                    scrollToLatest(proxy, animated: false)
                }
                .onAppear {
                    syncPresence()
                    scrollTracker.isEnabled = autoScrollEnabled
                    scrollTracker.resumeFollowing()
                    scrollToLatest(proxy, animated: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: isSearching)
    }
}

// ── Transcript Components ──────────────────────────────────────────

/// Shown only while the user has scrolled away from the live tail.
private struct JumpToLatestButton: View {
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "arrow.down")
                    .font(.system(size: 9, weight: .bold))
                Text("Jump to latest")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(Color.accentColor.opacity(isHovered ? 1.0 : 0.88))
            )
            .overlay(
                Capsule().stroke(Color.white.opacity(colorScheme == .light ? 0.4 : 0.16), lineWidth: 0.5)
            )
            .shadow(color: Color.black.opacity(0.18), radius: 6, x: 0, y: 3)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .accessibilityLabel("Scroll to the latest transcript")
    }
}

// MARK: - Speaker identity

/// Everything the transcript needs to know about who is talking, in one place,
/// so a live row and its committed row look identical the moment the sentence
/// is finalised.
private struct TranscriptSpeaker {
    let title: String
    let icon: String
    let color: Color
    /// Candidate turns sit on the right, while the meeting speaker and any
    /// unattributed microphone audio stay on the left.
    let isTrailing: Bool

    static func committed(_ turn: ConversationTurn, colorScheme: ColorScheme) -> TranscriptSpeaker {
        if turn.speaker == .interviewer {
            return TranscriptSpeaker(
                title: "Speaker",
                icon: "person.fill",
                color: .speakerBlue(colorScheme),
                isTrailing: false
            )
        }
        if turn.transcriptSource == .microphoneOnly {
            // Unattributed microphone audio is not proven to be the candidate,
            // so it must not occupy the candidate's side.
            return TranscriptSpeaker(
                title: "Microphone",
                icon: "mic.fill",
                color: .orange,
                isTrailing: false
            )
        }
        return TranscriptSpeaker(
            title: "You",
            icon: "person.wave.2.fill",
            color: .candidateGreen(colorScheme),
            isTrailing: true
        )
    }

    static func live(
        speaker: SpeakerLabel,
        isMicrophoneOnly: Bool,
        colorScheme: ColorScheme
    ) -> TranscriptSpeaker {
        if speaker == .interviewer {
            return TranscriptSpeaker(
                title: "Speaker",
                icon: "dot.radiowaves.left.and.right",
                color: .speakerBlue(colorScheme),
                isTrailing: false
            )
        }
        if isMicrophoneOnly {
            return TranscriptSpeaker(
                title: "Microphone",
                icon: "mic.fill",
                color: .orange,
                isTrailing: false
            )
        }
        return TranscriptSpeaker(
            title: "You",
            icon: "waveform",
            color: .candidateGreen(colorScheme),
            isTrailing: true
        )
    }
}

private extension Color {
    static func speakerBlue(_ scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.05, green: 0.35, blue: 0.85) : Color(red: 0.45, green: 0.68, blue: 1.0)
    }

    static func candidateGreen(_ scheme: ColorScheme) -> Color {
        scheme == .light ? Color(red: 0.0, green: 0.48, blue: 0.24) : Color(red: 0.36, green: 0.85, blue: 0.55)
    }
}

/// Shared meeting-transcript bubble. Opposing lanes make speaker ownership
/// obvious without repeating heavy labels on every line.
private struct TranscriptRowFrame<Content: View>: View {
    let speaker: TranscriptSpeaker
    var ruleColor: Color? = nil
    var background: Color = .clear
    @ViewBuilder var content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if speaker.isTrailing {
                Spacer(minLength: 44)
            }

            if !speaker.isTrailing { rule }

            VStack(alignment: speaker.isTrailing ? .trailing : .leading, spacing: 3) {
                content
            }
            .frame(
                maxWidth: .infinity,
                alignment: speaker.isTrailing ? .trailing : .leading
            )

            if speaker.isTrailing { rule }

            if !speaker.isTrailing {
                Spacer(minLength: 44)
            }
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(background)
        )
    }

    private var rule: some View {
        RoundedRectangle(cornerRadius: 1, style: .continuous)
            .fill(ruleColor ?? speaker.color.opacity(0.65))
            .frame(width: 2.5)
    }
}

/// The header line shared by every row: a coloured speaker name, then a slot for
/// timing or status.
private struct TranscriptRowHeader<Trailing: View>: View {
    let speaker: TranscriptSpeaker
    var isLive: Bool = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            if speaker.isTrailing {
                trailing
                Spacer(minLength: 4)
                liveTag
                name
                icon
            } else {
                icon
                name
                liveTag
                Spacer(minLength: 4)
                trailing
            }
        }
    }

    private var icon: some View {
        Image(systemName: speaker.icon)
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(speaker.color)
            .frame(width: 12)
    }

    private var name: some View {
        Text(speaker.title)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .foregroundStyle(speaker.color)
            .lineLimit(1)
            .layoutPriority(1)
    }

    @ViewBuilder
    private var liveTag: some View {
        if isLive {
            HStack(spacing: 3) {
                // Deliberately static. A `repeatForever` pulse here is an
                // animation transaction that never ends, and SwiftUI applies it
                // to every other change in the same view — including the
                // transcript text, which then crossfades word by word.
                Circle()
                    .fill(speaker.color)
                    .frame(width: 5, height: 5)
                Text("LISTENING")
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .tracking(0.7)
            }
            .foregroundStyle(speaker.color)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Capsule().fill(speaker.color.opacity(0.14)))
        }
    }
}

// MARK: - Committed turn

/// One finalised line of the meeting.
private struct TranscriptRow: View {
    let turn: ConversationTurn
    let fontSize: CGFloat
    var isPinned: Bool = false
    var searchHighlight: String? = nil
    var onTogglePin: (() -> Void)? = nil

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    private var speaker: TranscriptSpeaker {
        TranscriptSpeaker.committed(turn, colorScheme: colorScheme)
    }

    var body: some View {
        TranscriptRowFrame(
            speaker: speaker,
            ruleColor: isPinned ? Color.brandOrange : nil,
            background: rowBackground
        ) {
            TranscriptRowHeader(speaker: speaker) {
                HStack(spacing: 8) {
                    if isPinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(Color.brandOrange)
                    }

                    Text(turn.timestamp.relativeDescription)
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()

                    pinButton
                }
            }

            if speaker.isTrailing {
                HStack {
                    Spacer(minLength: 40)
                    highlightedText(turn.text)
                        .font(.system(size: fontSize, weight: .regular, design: .rounded))
                        .multilineTextAlignment(.trailing)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(speaker.color.opacity(colorScheme == .dark ? 0.16 : 0.11))
                        )
                }
            } else {
                HStack {
                    highlightedText(turn.text)
                        .font(.system(size: fontSize, weight: .regular, design: .rounded))
                        .multilineTextAlignment(.leading)
                        .lineSpacing(3)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(speaker.color.opacity(colorScheme == .dark ? 0.16 : 0.11))
                        )
                    Spacer(minLength: 40)
                }
            }
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }

    private var rowBackground: Color {
        if isPinned { return Color.brandOrange.opacity(colorScheme == .dark ? 0.12 : 0.09) }
        if isHovered { return Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04) }
        // Colour belongs to the message bubble, never the full lane.
        return .clear
    }

    @ViewBuilder
    private var pinButton: some View {
        if let onTogglePin {
            Button(action: onTogglePin) {
                Image(systemName: isPinned ? "pin.slash" : "pin")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHovered ? Color.secondary : Color.clear)
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isPinned ? "Unpin this line" : "Pin this line")
        }
    }

    /// Returns Text with all search matches highlighted.
    @ViewBuilder
    private func highlightedText(_ text: String) -> some View {
        if let query = searchHighlight, !query.isEmpty {
            highlightAllMatches(in: text, query: query)
        } else {
            Text(text)
        }
    }

    private func highlightAllMatches(in text: String, query: String) -> Text {
        var result = Text("")
        var searchStart = text.startIndex

        while searchStart < text.endIndex,
              let range = text.range(of: query, options: .caseInsensitive, range: searchStart..<text.endIndex) {
            // Add text before the match
            if searchStart < range.lowerBound {
                result = result + Text(String(text[searchStart..<range.lowerBound]))
            }
            // Add highlighted match
            result = result + Text(String(text[range]))
                .bold()
                .foregroundColor(colorScheme == .light ? Color(red: 0.55, green: 0.35, blue: 0) : .yellow)
            searchStart = range.upperBound
        }

        // Add remaining text after last match
        if searchStart < text.endIndex {
            result = result + Text(String(text[searchStart..<text.endIndex]))
        }

        return result
    }
}

// MARK: - Live turn

/// The line currently being spoken.
///
/// Structurally identical to a committed row, so finalising a sentence does not
/// make it jump, change width, or move to the other side of the panel — the text
/// simply stops updating and the LIVE tag goes away.
private struct LiveTranscriptRow: View {
    let speaker: SpeakerLabel
    let text: String
    let fontSize: CGFloat
    /// Real-time RMS level from STTService (micLevel or systemAudioLevel).
    var level: Float = 0.0
    var isModelLoading: Bool = false
    var isCloudProcessing: Bool = false
    var isMicrophoneOnly: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    private var hasText: Bool { !text.isEmpty }

    private var identity: TranscriptSpeaker {
        TranscriptSpeaker.live(
            speaker: speaker,
            isMicrophoneOnly: isMicrophoneOnly,
            colorScheme: colorScheme
        )
    }

    /// The engine is working but has produced no words yet — the only state
    /// where a progress hint is worth showing. Once words exist they update in
    /// place and a spinner over them would just flicker.
    private var isPreparing: Bool { isModelLoading || (isCloudProcessing && !hasText) }

    private var statusText: String {
        if isModelLoading { return "Preparing speech engine…" }
        if isCloudProcessing { return "Transcribing…" }
        return "Listening…"
    }

    var body: some View {
        TranscriptRowFrame(
            speaker: identity,
            ruleColor: identity.color,
            background: .clear
        ) {
            TranscriptRowHeader(speaker: identity, isLive: true) {
                if !hasText {
                    AudioLevelBars(level: level, color: identity.color)
                        .opacity(0.8)
                        .allowsHitTesting(false)
                }
            }

            if hasText {
                if identity.isTrailing {
                    HStack {
                        Spacer(minLength: 40)
                        liveText
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(identity.color.opacity(colorScheme == .dark ? 0.16 : 0.11))
                            )
                    }
                } else {
                    HStack {
                        liveText
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(identity.color.opacity(colorScheme == .dark ? 0.16 : 0.11))
                            )
                        Spacer(minLength: 40)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    if isPreparing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.5)
                            .frame(width: 12, height: 12)
                    }
                    Text(statusText)
                        .font(.system(size: fontSize - 1, weight: .regular, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                // Matches a single line of transcript text, so the row does not
                // resize when the first words land.
                .frame(minHeight: fontSize + 6, alignment: .leading)
                .frame(
                    maxWidth: .infinity,
                    alignment: identity.isTrailing ? .trailing : .leading
                )
            }
        }
    }

    private var liveText: some View {
        LiveStreamingText(
            text: text,
            fontSize: fontSize,
            alignment: identity.isTrailing ? .trailing : .leading,
            caretColor: identity.color
        )
        .foregroundStyle(.primary)
    }
}

/// Live partial text with a terminal-style caret.
///
/// The blink is driven by `TimelineView`, not by an animation.
/// `withAnimation(.repeatForever)` was the obvious way to write it, and it is a
/// trap: the transaction it opens never closes, so SwiftUI interpolates *every*
/// subsequent change in this view with it — including the transcript string
/// itself, which then crossfades in word by word while someone is trying to read
/// it. A timeline just re-renders; nothing is animated, so revised text snaps
/// into place the way a live caption should.
private struct LiveStreamingText: View {
    let text: String
    let fontSize: CGFloat
    var alignment: TextAlignment = .leading
    let caretColor: Color

    private static let blinkPeriod: TimeInterval = 1.0

    var body: some View {
        TimelineView(.periodic(from: .now, by: Self.blinkPeriod / 2)) { context in
            let isCaretVisible = Int(
                context.date.timeIntervalSinceReferenceDate / (Self.blinkPeriod / 2)
            ).isMultiple(of: 2)

            // The caret is concatenated into the same Text so it flows with word
            // wrapping and sits right after the last recognised word, rather than
            // floating at the end of the whole block.
            (
                Text(text)
                    .font(.system(size: fontSize, weight: .regular, design: .rounded))
                    + Text("\u{258C}")
                    .font(.system(size: fontSize * 0.9, weight: .light, design: .rounded))
                    .foregroundColor(caretColor.opacity(isCaretVisible ? 0.8 : 0.0))
            )
            .multilineTextAlignment(alignment)
            .lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .textSelection(.enabled)
        }
    }
}

// MARK: - Relative Date

extension Date {
    var relativeDescription: String {
        let seconds = Int(-self.timeIntervalSinceNow)
        if seconds < 5 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        return "\(hours)h ago"
    }
}
