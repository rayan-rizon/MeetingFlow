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
                if listening && !sttService.isPaused { sync() } else { reset() }
            }
            .onChange(of: sttService.isPaused) { _, paused in
                if paused { reset() } else if sttService.isListening { sync() }
            }
    }
}

struct TranscriptPanelView: View {
    @ObservedObject private var profiles = ProfileManager.shared
    @ObservedObject private var replies = ResponseManager.shared
    @ObservedObject private var subscription = SubscriptionService.shared

    @ObservedObject var sttService: STTService
    @ObservedObject var contextManager: ConversationContextManager
    @Binding var searchQuery: String
    @Binding var isSearching: Bool

    @AppStorage("transcriptFontSize") private var transcriptFontSize: Double = OverlaySurface.defaultFontSize
    /// Focus Mode is a whole-overlay setting, not a response-panel setting. The
    /// response side already applied this bump; the transcript did not, so
    /// "Enlarge text" visibly enlarged only half the screen.
    @AppStorage("isFocusMode") private var isFocusMode: Bool = false

    private var effectiveFontSize: CGFloat {
        CGFloat(transcriptFontSize) + (isFocusMode ? 8.0 : 0.0)
    }
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var showingOnlyPinned = false
    /// Holds live bubbles on screen across the gaps STT engines leave between
    /// chunks, so a speaker's row no longer vanishes and reappears mid-sentence.
    @StateObject private var presence = LiveTranscriptPresence()
    @State private var pendingAutoScroll: Task<Void, Never>?

    // MARK: - Scroll state

    private static let bottomAnchorID = "transcript-bottom"
    private static let topAnchorID = "transcript-top"
    private static let scrollSpace = "transcript-scroll"
    private static let contentSpace = "transcript-content"
    /// The window is sized to fit this many of the newest lines (live rows
    /// first). Sized to the whole history, it crept taller with every line of
    /// the meeting until it covered half the screen; older lines scroll.
    private static let sizingRowCount = 3

    /// Keeps the newest words in sight. In a live meeting the transcript always
    /// follows the conversation; the search and pinned views opt out explicitly.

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

        // Search and pinned-only modes are stable snapshots (no live rows), in
        // the same newest-first order as the live view. They used to switch to
        // oldest-first, so opening search turned the transcript upside down.
        guard !isSearching, !showingOnlyPinned else {
            return Array(TranscriptTimelineItem.chronological(committed).reversed())
        }

        // A live row whose sentence has just been committed is dropped in the
        // same render its committed row appears, so the line is never on
        // screen twice and nothing below it moves.
        var live: [TranscriptTimelineItem] = []
        // A line that continues the speaker's last turn streams inside that
        // turn's bubble, not as a row of its own (see `speakerContinuationID`).
        if presence.speaker.isVisible, !isCommitted(.speaker), speakerContinuationID == nil {
            live.append(.liveInterviewer(startedAt: presence.speaker.startedAt))
        }
        if presence.candidate.isVisible, !isCommitted(.candidate) {
            live.append(.liveCandidate(startedAt: presence.candidate.startedAt))
        }

        // Newest first while live: the latest line sits at the top, level with
        // the current AI answer, instead of at the bottom of a tall column the
        // eye has to travel down to. Search and pinned views stay chronological.
        return Array(TranscriptTimelineItem.ordered(committed: committed, live: live).reversed())
    }

    /// The committed speaker turn the live line is continuing, if any.
    ///
    /// "What's your name?" commits, and "And where are you from" follows half
    /// a second later. Drawn as its own live row, the second half opened a
    /// second bubble above the first, then both collapsed into one when it was
    /// merged: two bubbles, then one. It streams into the first bubble instead,
    /// so the merge changes nothing on screen. Same window the merge uses; if
    /// the line turns out to be a turn of its own, it gets its own bubble then.
    private var speakerContinuationID: UUID? {
        guard presence.speaker.isVisible, !presence.speaker.text.isEmpty, !isCommitted(.speaker),
              let target = contextManager.continuableTurn(for: .interviewer),
              presence.speaker.startedAt.timeIntervalSince(target.addedAt)
                <= ConversationContextManager.continuationWindow,
              contextManager.history.last(where: { $0.speaker != .ai })?.id == target.id
        else { return nil }
        return target.id
    }

    private func lane(for speaker: SpeakerLabel) -> LiveTranscriptPresence.SpeakerLane {
        speaker == .interviewer ? .speaker : .candidate
    }

    /// Whether the newest committed turn for `lane` is the line that lane's
    /// live row is still showing.
    private func isCommitted(_ lane: LiveTranscriptPresence.SpeakerLane) -> Bool {
        let speaker: SpeakerLabel = lane == .speaker ? .interviewer : .candidate
        guard let latest = contextManager.history.last(where: { $0.speaker == speaker }) else { return false }
        return presence.isShowing(lane, committedText: latest.text, committedAt: latest.timestamp)
    }

    /// Whether `turn` replaces a line currently shown as a live row — it then
    /// takes over in place rather than animating in.
    private func isLiveHandoff(_ turn: ConversationTurn) -> Bool {
        guard contextManager.history.last(where: { $0.speaker == turn.speaker })?.id == turn.id else { return false }
        return presence.isShowing(lane(for: turn.speaker), committedText: turn.text, committedAt: turn.timestamp)
    }

    // MARK: - Presence inputs

    /// Words held back as possibly the speaker's echo are not on this row
    /// (shared with the one-line ticker, see `LiveTranscriptFeed`).
    var candidateSuppressed: Bool {
        LiveTranscriptFeed.candidateSuppressed(sttService)
    }

    /// Push the current engine state into the presence model. Called from every
    /// `onChange` that can move a lane, so visibility is decided in one place.
    private func syncPresence() {
        LiveTranscriptFeed.sync(presence, stt: sttService)
    }

    // MARK: - Scrolling

    /// Keep the newest words in view.
    ///
    /// Live partials arrive several times a second, so they scroll without an
    /// animation — an animated scroll per partial never finishes before the next
    /// one starts, which is what made the transcript feel like it was sliding
    /// around instead of streaming. Committed turns are rarer and get a short
    /// ease so the hand-off reads as movement rather than a jump.
    /// Follows the newest words unconditionally while a meeting is live.
    ///
    /// It used to stop following as soon as the content sat more than 120pt from
    /// the bottom, on the theory that the user was reading back. In practice a
    /// growing live row crosses that distance on its own, so the transcript
    /// silently stopped following and the newest line ended up below the fold —
    /// exactly when it matters most. Reading back is what the search and pin
    /// views are for; those disable auto-scroll explicitly via `autoScrollEnabled`.
    private func scrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        guard autoScrollEnabled else { return }

        // The live timeline is newest-first, so "latest" is the top.
        if animated {
            withAnimation(.easeOut(duration: 0.22)) {
                proxy.scrollTo(Self.topAnchorID, anchor: .top)
            }
        } else {
            proxy.scrollTo(Self.topAnchorID, anchor: .top)
        }
    }

    /// Coalesce rapid partials and wait one main-actor turn so the LazyVStack
    /// has inserted or resized its newest row before resolving the bottom ID.
    /// Scrolling synchronously from `onChange` targets the previous layout and
    /// leaves the newest words just below the viewport.
    private func scheduleScrollToLatest(_ proxy: ScrollViewProxy, animated: Bool) {
        pendingAutoScroll?.cancel()
        pendingAutoScroll = Task { @MainActor in
            await Task.yield()
            guard !Task.isCancelled else { return }
            scrollToLatest(proxy, animated: animated)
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
                        .foregroundStyle(.statusInfo)
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
    }

    @ViewBuilder
    private var timelineRows: some View {
            let items = timelineItems
            let sizingIDs = Set(items.prefix(Self.sizingRowCount).map(\.id))
            ForEach(items) { item in
                timelineRow(item)
                    // Content padding plus the bottom anchor follow the rows.
                    .measuresScrollContentExtent(
                        in: Self.contentSpace,
                        trailing: 15,
                        isEnabled: sizingIDs.contains(item.id)
                    )
            }
    }

    @ViewBuilder
    private func timelineRow(_ item: TranscriptTimelineItem) -> some View {
                switch item {
                case .committed(let turn):
                    TranscriptRow(
                        turn: turn,
                        fontSize: effectiveFontSize,
                        liveTail: turn.id == speakerContinuationID ? presence.speaker.text : nil,
                        isPinned: contextManager.pinnedTurnIDs.contains(turn.id),
                        searchHighlight: isSearching ? searchQuery : nil,
                        onTogglePin: { contextManager.togglePin(turn.id) }
                    )
                    .id(item.id)
                    // A turn that was already on screen as its live row takes
                    // over in place; one that arrives without a live row (a
                    // batch final, an injected turn) rises in.
                    .transition(isLiveHandoff(turn) ? .identity : .arrive)

                case .liveInterviewer:
                    LiveTranscriptRow(
                        speaker: .interviewer,
                        // Retained text, not the raw partial: the engine
                        // blanks the partial between chunks and the row
                        // must not flash empty while it is still shown.
                        text: presence.speaker.text,
                        fontSize: effectiveFontSize,
                        level: sttService.systemAudioLevel,
                        isModelLoading: sttService.isModelLoading,
                        isCloudProcessing: sttService.isSystemCloudTranscribing || sttService.isSystemTranscribing
                    )
                    .id(item.id)
                    .transition(.arrive)

                case .liveCandidate:
                    LiveTranscriptRow(
                        speaker: .candidate,
                        text: presence.candidate.text,
                        fontSize: effectiveFontSize,
                        level: sttService.micLevel,
                        isModelLoading: sttService.isModelLoading,
                        isCloudProcessing: sttService.isMicCloudTranscribing || sttService.isMicTranscribing,
                        isMicrophoneOnly: !sttService.isSystemAudioServiceRunning
                    )
                    .id(item.id)
                    .transition(.arrive)
                }
    }

    /// The pinned-lines filter. It floats over the transcript's corner instead
    /// of taking a row above it: as a row, the first pin pushed every line down
    /// (and could resize the window) right under the user's cursor.
    private var pinnedChip: some View {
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
                // Say what the click does. A bare "×" read as "unpin all".
                if showingOnlyPinned {
                    Text("· Show all")
                        .font(.system(size: 9, weight: .semibold, design: .rounded))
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
        .background(Capsule().fill(Color.primary.opacity(0.10)))
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        .help(showingOnlyPinned ? "Show the whole transcript" : "Show pinned lines only")
        .animation(.easeInOut(duration: 0.2), value: showingOnlyPinned)
    }

    // No live notes tab: notes are written once, after the meeting, from the
    // whole conversation. Mid-call notes were partial, cost credits, and
    // pulled attention off the transcript; "Recent recap" covers catching up.
    var body: some View {
        transcriptBody
    }

    private var transcriptBody: some View {
        VStack(spacing: 0) {
            // ── Transcript Search Bar ──────────────────────────────
            if isSearching {
                TranscriptSearchBar(
                    searchQuery: $searchQuery,
                    isSearching: $isSearching,
                    pinnedCount: contextManager.pinnedTurnIDs.count,
                    matchCount: searchQuery.isEmpty ? nil : filteredHistory.count
                )
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        Color.clear.frame(height: 1).id(Self.topAnchorID)

                        filterEmptyState

                        timelineRows
                            // New lines push the older ones down with a glide
                            // instead of a jump. Live words inside a row are
                            // not part of this: they update in place.
                            .animation(
                                reduceMotion ? nil : OverlayMotion.surface(),
                                value: timelineItems.map(\.id)
                            )

                        // Scroll anchor
                        Color.clear.frame(height: 1).id(Self.bottomAnchorID)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 12)
                    .coordinateSpace(.named(Self.contentSpace))
                }
                .reportsScrollOverflow(.transcript, isEnabled: !isSearching && !showingOnlyPinned)
                .coordinateSpace(.named(Self.scrollSpace))
                // Reading surface. Rows carry no card of their own any more, so
                // this is what separates the words from the desktop behind the
                // panel — the overlay's own glass is user-dimmable and cannot be
                // relied on to keep the transcript legible.
                // Rows scrolled past the top end at the card's rounded edge
                // instead of a hard cut under whatever sits above it.
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if !contextManager.pinnedTurnIDs.isEmpty && !isSearching {
                        pinnedChip
                            .padding(8)
                            .transition(.scale(scale: 0.9).combined(with: .opacity))
                    }
                }
                .animation(OverlayMotion.surface(), value: contextManager.pinnedTurnIDs.isEmpty)
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
                // No "jump to latest" affordance. In a live meeting the newest
                // words are the only ones that matter, so the transcript always
                // follows them rather than stranding the user behind a button
                // they have to notice and press mid-conversation.
                .onChange(of: contextManager.history) { _, history in
                    // Hand the live row off to its committed bubble the moment the
                    // turn lands in history, so the same sentence is never on
                    // screen twice.
                    if let lastSpeaker = history.last(where: { $0.speaker == .interviewer }) {
                        presence.commit(.speaker, committedText: lastSpeaker.text, committedAt: lastSpeaker.timestamp)
                    }
                    if let lastCandidate = history.last(where: { $0.speaker == .candidate }) {
                        presence.commit(.candidate, committedText: lastCandidate.text, committedAt: lastCandidate.timestamp)
                    }

                    scheduleScrollToLatest(proxy, animated: true)
                }
                // Live partials arrive several times a second, so they move the
                // view without an animation: an animated scroll never settles
                // before the next partial restarts it, which is what made the
                // transcript feel like it was sliding rather than streaming.
                .onChange(of: sttService.partialTranscript) { _, _ in
                    syncPresence()
                    if presence.candidate.isVisible {
                        scheduleScrollToLatest(proxy, animated: false)
                    }
                }
                .onChange(of: sttService.speakerPartialTranscript) { _, _ in
                    syncPresence()
                    if presence.speaker.isVisible {
                        scheduleScrollToLatest(proxy, animated: false)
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
                    guard enabled else { return }
                    scheduleScrollToLatest(proxy, animated: false)
                }
                .onAppear {
                    syncPresence()
                    scheduleScrollToLatest(proxy, animated: false)
                }
                .onDisappear {
                    pendingAutoScroll?.cancel()
                    pendingAutoScroll = nil
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: isSearching)
    }
}

// ── Transcript Components ──────────────────────────────────────────

/// Shown only while the user has scrolled away from the live tail.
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
        if turn.speakerIdentityID != nil || turn.speakerName != nil {
            return TranscriptSpeaker(title: turn.displaySpeaker, icon: "person.fill", color: .speakerBlue(colorScheme), isTrailing: false)
        }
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
                color: .brandOrange,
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
                color: .brandOrange,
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
            // Time and status sit beside the name on both sides, next to the
            // bubble they describe. Pushed to the far edge, "You" had its time
            // on the left and "Speaker" on the right of an identical row.
            if speaker.isTrailing {
                Spacer(minLength: 4)
                trailing
                liveTag
                name
                icon
            } else {
                icon
                name
                liveTag
                trailing
                Spacer(minLength: 4)
            }
        }
        // The LISTENING capsule is taller than the timestamp that replaces it;
        // without a fixed line the bubble dropped 2pt the moment it committed.
        .frame(height: 16)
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
    /// Words still being spoken that continue this turn. Shown in the same
    /// bubble with the live caret; when they commit, only the caret goes.
    var liveTail: String? = nil
    var isPinned: Bool = false
    var searchHighlight: String? = nil
    var onTogglePin: (() -> Void)? = nil

    @State private var isHovered = false
    @State private var editingSpeaker = false
    @State private var speakerName = ""
    @State private var renameVoice = true
    @State private var isFixing = false
    @State private var fixDraft = ""
    @Environment(\.colorScheme) private var colorScheme

    private var speaker: TranscriptSpeaker {
        TranscriptSpeaker.committed(turn, colorScheme: colorScheme)
    }

    private func beginFix() {
        fixDraft = turn.text
        withAnimation(OverlayMotion.swap(OverlayMotion.fast)) { isFixing = true }
    }

    /// Misheard words are corrected on the line where they were said.
    private var fixField: some View {
        QuestionCorrectionField(
            draft: $fixDraft,
            original: turn.text,
            reanswers: ResponseManager.shared.fixReanswers(turn),
            onSubmit: {
                ResponseManager.shared.correctTranscriptLine(turn, to: fixDraft)
                isFixing = false
            },
            onCancel: { isFixing = false }
        )
        .transition(.opacity)
    }

    var body: some View {
        TranscriptRowFrame(
            speaker: speaker,
            ruleColor: isPinned ? Color.brandOrange : nil,
            background: rowBackground
        ) {
            TranscriptRowHeader(speaker: speaker, isLive: liveTail != nil) {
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

                    // Actions appear on hover so a resting transcript reads as
                    // words, not a column of tool icons. Opacity only, so the
                    // header never reflows under the cursor.
                    HStack(spacing: 2) {
                        actionButton("pencil", help: "Misheard? Fix the words on this line",
                                     label: "Fix misheard words on this line", action: beginFix)
                        actionButton("person.crop.circle.badge.pencil", help: "Name or correct this speaker",
                                     label: "Name or correct \(turn.displaySpeaker)") {
                            speakerName = turn.speakerName ?? ""; editingSpeaker = true
                        }
                        actionButton("sparkles", help: "Ask AI about this speech. Uses AI credits.",
                                     label: "Ask AI about this speech", tint: Color.brandOrangeSoft) {
                            ResponseManager.shared.requestReply(for: turn)
                        }
                        pinButton
                    }
                    .opacity(isHovered || editingSpeaker || isFixing ? 1 : 0)
                    .animation(.easeOut(duration: 0.15), value: isHovered)
                }
            }

            if isFixing {
                fixField
            } else if speaker.isTrailing {
                HStack {
                    Spacer(minLength: 40)
                    LiveBubble(
                        fill: speaker.color.opacity(colorScheme == .dark ? 0.16 : 0.11),
                        isTrailing: true
                    ) {
                        bubbleText
                            .font(.system(size: fontSize, weight: .regular, design: .rounded))
                            .multilineTextAlignment(.trailing)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .foregroundStyle(.primary)
                    }
                }
            } else {
                HStack {
                    // The same gliding edge as the live bubble, so words that
                    // continue this turn stretch it instead of snapping it wider.
                    LiveBubble(
                        fill: speaker.color.opacity(colorScheme == .dark ? 0.16 : 0.11),
                        isTrailing: false
                    ) {
                        bubbleText
                            .font(.system(size: fontSize, weight: .regular, design: .rounded))
                            .multilineTextAlignment(.leading)
                            .lineSpacing(3)
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                            .foregroundStyle(.primary)
                            .smoothHeight()
                    }
                    Spacer(minLength: 40)
                }
            }
        }
        .popover(isPresented: $editingSpeaker) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Speaker label").font(.headline)
                TextField("Name (blank resets label)", text: $speakerName).textFieldStyle(.roundedBorder)
                if turn.speakerIdentityID != nil { Toggle("Apply to this detected voice", isOn: $renameVoice) }
                Text("Labels are user supplied. Voice detection can be wrong; correct individual turns when needed.")
                    .font(.caption).foregroundStyle(.secondary)
                HStack { Button("Cancel") { editingSpeaker = false }; Spacer(); Button("Save label") {
                    ConversationContextManager.shared.nameSpeaker(turnID: turn.id, name: speakerName, allMatchingVoice: renameVoice)
                    editingSpeaker = false
                } }
            }.padding(16).frame(width: 300)
            .followsStealthMode()
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        #if DEBUG
        .onReceive(NotificationCenter.default.publisher(for: .debugBeginQuestionFix)) { _ in
            if turn.id == ConversationContextManager.shared.history.last(where: { $0.speaker == .interviewer })?.id { beginFix() }
        }
        #endif
    }

    private var rowBackground: Color {
        if isPinned { return Color.brandOrange.opacity(colorScheme == .dark ? 0.12 : 0.09) }
        if isHovered { return Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04) }
        // Colour belongs to the message bubble, never the full lane.
        return .clear
    }

    private func actionButton(
        _ symbol: String,
        help: String,
        label: String,
        tint: Color = .secondary,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 22, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.overlayPress)
        .help(help)
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private var pinButton: some View {
        if let onTogglePin {
            Button(action: onTogglePin) {
                Image(systemName: isPinned ? "pin.slash" : "pin")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color.secondary)
                    .frame(width: 22, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.overlayPress)
            .help(isPinned ? "Unpin this line" : "Pin this line")
        }
    }

    /// The committed words, then any words still being spoken that continue
    /// them, with the live caret. One `Text`, so they wrap as one sentence.
    @ViewBuilder
    private var bubbleText: some View {
        if let tail = liveTail?.trimmingCharacters(in: .whitespacesAndNewlines), !tail.isEmpty {
            Text(turn.text + " " + tail)
                + Text("\u{258C}")
                    .font(.system(size: fontSize * 0.9, weight: .light, design: .rounded))
                    .foregroundColor(speaker.color.opacity(0.8))
        } else {
            // Room for the caret the live line ended with, so the words keep
            // their line breaks when it goes: without it a four-line answer
            // re-wrapped to three the moment it was committed.
            highlightedText(turn.text)
                + Text("\u{2002}").font(.system(size: fontSize * 0.9, weight: .light, design: .rounded))
        }
    }

    /// Returns Text with all search matches highlighted.
    private func highlightedText(_ text: String) -> Text {
        if let query = searchHighlight, !query.isEmpty {
            return highlightAllMatches(in: text, query: query)
        }
        return Text(text)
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
                .foregroundColor(colorScheme == .light ? Color(red: 0.55, green: 0.35, blue: 0) : .brandOrangeSoft)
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
                HStack {
                    if identity.isTrailing { Spacer(minLength: 40) }
                    LiveBubble(
                        fill: identity.color.opacity(colorScheme == .dark ? 0.16 : 0.11),
                        isTrailing: identity.isTrailing
                    ) {
                        liveText
                    }
                    if !identity.isTrailing { Spacer(minLength: 40) }
                }
                .transition(.crossBlur)
            } else {
                HStack(spacing: 6) {
                    if isPreparing {
                        ProgressView()
                            .controlSize(.small)
                            .scaleEffect(0.5)
                            .frame(width: 12, height: 12)
                    }
                    ShimmerText(
                        text: statusText,
                        font: .system(size: fontSize - 1, weight: .regular, design: .rounded)
                    )
                }
                // Matches a single line of transcript text, so the row does not
                // resize when the first words land.
                .frame(minHeight: fontSize + 6, alignment: .leading)
                .frame(
                    maxWidth: .infinity,
                    alignment: identity.isTrailing ? .trailing : .leading
                )
                .transition(.crossBlur)
            }
        }
        // Only the placeholder → first words hand-over animates; later partials
        // update in place (see `LiveStreamingText`).
        .animation(.easeInOut(duration: OverlayMotion.fast), value: hasText)
    }

    private var liveText: some View {
        LiveStreamingText(
            text: text,
            fontSize: fontSize,
            alignment: identity.isTrailing ? .trailing : .leading,
            caretColor: identity.color
        )
        .foregroundStyle(.primary)
        // The bubble grows a line at a time as the question gets longer;
        // tween it so the rows below glide down instead of jumping.
        .smoothHeight()
    }
}

/// The live line's bubble. The text inside changes several times a second; the
/// bubble's edge glides to each new width instead of snapping, so a growing
/// line reads as one shape stretching rather than a box jumping sideways on
/// every partial. Only the background moves: the text is laid out at full size
/// at once, so nothing reflows mid-animation.
private struct LiveBubble<Content: View>: View {
    let fill: Color
    let isTrailing: Bool
    @ViewBuilder var content: Content

    @State private var width: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        content
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { newWidth in
                guard let current = width, !reduceMotion, abs(current - newWidth) > 0.5 else {
                    width = newWidth
                    return
                }
                withAnimation(OverlayMotion.surface()) { width = newWidth }
            }
            .background(alignment: isTrailing ? .trailing : .leading) {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(fill)
                    .frame(width: width)
            }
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
    private static let caretHoldAfterWords: TimeInterval = 0.6

    /// New words resolve in place as the speaker says them; a word the
    /// recognizer revises resolves again on its own. Nothing is delayed.
    @State private var arrivals = TextArrivalTracker(granularity: .words)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let segments = arrivals.update(text)
        let schedule = RevealTimelineSchedule(
            denseUntil: arrivals.revealingUntil,
            idlePeriod: Self.blinkPeriod / 2
        )
        TimelineView(schedule) { context in
            // Solid while words are arriving, like a text cursor while typing;
            // a soft blink only once the speaker pauses. Blinking mid-sentence
            // flickered right where the eye was reading.
            let isStreaming = context.date < arrivals.revealingUntil.addingTimeInterval(Self.caretHoldAfterWords)
            let isBlinkOn = Int(
                context.date.timeIntervalSinceReferenceDate / (Self.blinkPeriod / 2)
            ).isMultiple(of: 2)
            let caretOpacity = isStreaming || isBlinkOn ? 0.8 : 0.2

            // The caret is concatenated into the same Text so it flows with word
            // wrapping and sits right after the last recognised word, rather than
            // floating at the end of the whole block.
            RevealText.render(
                (
                    RevealText.build(AttributedString(text), segments: segments)
                        .font(.system(size: fontSize, weight: .regular, design: .rounded))
                    + Text("\u{258C}")
                        .font(.system(size: fontSize * 0.9, weight: .light, design: .rounded))
                        .foregroundColor(caretColor.opacity(caretOpacity))
                ),
                now: context.date,
                reduceMotion: reduceMotion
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

// MARK: - Live transcript feed

/// What decides whether a live lane is on screen. The transcript column and
/// the one-line ticker both read it, so the two layouts never disagree about
/// what was heard.
@MainActor
enum LiveTranscriptFeed {
    static func candidateSuppressed(_ stt: STTService) -> Bool {
        // Words held back as possibly the speaker's echo are not on this row,
        // and the mic still hearing that echo is not activity to keep a
        // fragment of them on screen for.
        stt.isCandidateLiveTranscriptSuppressed
            || !stt.micPipeline.heldLivePartial.isEmpty
    }

    private static func speakerHasActivity(_ stt: STTService) -> Bool {
        SpeakerLiveTranscriptPresentation.hasActivity(
            isListening: stt.isListening && !stt.isPaused,
            liveText: stt.speakerPartialTranscript,
            isCloudProcessing: stt.isSystemCloudTranscribing || stt.isSystemTranscribing,
            isSpeechDetected: stt.isSpeakerSpeechActive,
            hasRecentEnergy: stt.systemAudioLevel > (AppConfig.systemAudioEnergyThreshold * 0.85)
        )
    }

    private static func candidateHasActivity(_ stt: STTService) -> Bool {
        guard stt.isListening, !stt.isPaused, !candidateSuppressed(stt) else { return false }
        if !stt.partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return true
        }
        // The line was the speaker's echo and was taken back: a mic that is
        // only busy (noise keeps its detector and transcriber running) must not
        // keep the retracted words on the row under LISTENING.
        if stt.micPipeline.liveLineRetractedAsEcho { return false }
        return stt.isMicCloudTranscribing || stt.isMicTranscribing || stt.isSpeechDetected
    }

    static func sync(_ presence: LiveTranscriptPresence, stt: STTService) {
        presence.update(
            .speaker,
            hasActivity: speakerHasActivity(stt),
            text: stt.speakerPartialTranscript,
            turnStartedAt: stt.systemTurn.startedAt,
            usesStreamingHypothesis: stt.usesStreamingTranscriptPresentation
        )
        presence.update(
            .candidate,
            hasActivity: candidateHasActivity(stt),
            // Suppressed candidate audio must never occupy the lane, even if a
            // stale partial is still hanging around.
            text: candidateSuppressed(stt) ? "" : stt.partialTranscript,
            turnStartedAt: stt.micTurn.startedAt,
            usesStreamingHypothesis: stt.usesStreamingTranscriptPresentation
        )
    }
}

// MARK: - TranscriptTicker

/// The transcript as one running line: the last few lines, then the words
/// being spoken now at its end, where the eye lands.
///
/// It proves the app is listening without asking to be read, so the answer
/// gets the overlay's full width. The full column is one click away, and that
/// is where lines are searched, pinned and corrected.
struct TranscriptTicker: View {
    @ObservedObject var sttService: STTService
    @ObservedObject var contextManager: ConversationContextManager
    let onExpand: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    /// Same gap-bridging as the column's live rows, so the line does not lose
    /// its newest words each time a recognizer clears a partial between chunks.
    @StateObject private var presence = LiveTranscriptPresence()

    /// The last thing said and the words being said now: one line that can be
    /// read, not a running log (the start is cut anyway).
    private static let committedLineCount = 2

    private struct Segment {
        let text: String
        let color: Color
        let isLive: Bool
    }

    private func isCommitted(_ lane: LiveTranscriptPresence.SpeakerLane) -> Bool {
        let speaker: SpeakerLabel = lane == .speaker ? .interviewer : .candidate
        guard let latest = contextManager.history.last(where: { $0.speaker == speaker }) else { return false }
        return presence.isShowing(lane, committedText: latest.text, committedAt: latest.timestamp)
    }

    private var segments: [Segment] {
        let committed = contextManager.history
            .filter { $0.speaker != .ai }
            .suffix(Self.committedLineCount)
            .map { turn in
                Segment(text: turn.text.trimmingCharacters(in: .whitespacesAndNewlines),
                        color: TranscriptSpeaker.committed(turn, colorScheme: colorScheme).color,
                        isLive: false)
            }
            .filter { !$0.text.isEmpty }

        var live: [(Date, Segment)] = []
        if presence.speaker.isVisible, !presence.speaker.text.isEmpty, !isCommitted(.speaker) {
            let style = TranscriptSpeaker.live(speaker: .interviewer, isMicrophoneOnly: false, colorScheme: colorScheme)
            live.append((presence.speaker.startedAt, Segment(text: presence.speaker.text, color: style.color, isLive: true)))
        }
        if presence.candidate.isVisible, !presence.candidate.text.isEmpty, !isCommitted(.candidate) {
            let style = TranscriptSpeaker.live(
                speaker: .candidate,
                isMicrophoneOnly: !sttService.isSystemAudioServiceRunning,
                colorScheme: colorScheme
            )
            live.append((presence.candidate.startedAt, Segment(text: presence.candidate.text, color: style.color, isLive: true)))
        }
        return committed + live.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// Committed lines quiet, words being spoken now brighter, joined by a
    /// faint separator.
    private func line(_ segments: [Segment]) -> Text {
        var result = Text("")
        for (index, segment) in segments.enumerated() {
            if index > 0 {
                result = result + Text("  ·  ").foregroundColor(OverlayInk.secondary(colorScheme))
            }
            // Committed words in the secondary ink, the words being spoken now
            // brighter (both >= 4.5:1 on the reading backing).
            result = result + Text(segment.text)
                .foregroundColor(segment.isLive ? OverlayInk.live(colorScheme) : OverlayInk.secondary(colorScheme))
        }
        return result
    }

    static func emptyStatusText(isListening: Bool, isPaused: Bool) -> String {
        if isPaused { return "Paused" }
        return isListening ? "Listening…" : "No transcript yet"
    }

    var body: some View {
        let segments = segments
        Button(action: onExpand) {
            HStack(spacing: 7) {
                // Whose words are at the end of the line.
                Circle()
                    .fill(segments.isEmpty && sttService.isPaused
                          ? Color.statusWarning
                          : (segments.last?.color ?? Color.primary.opacity(0.25)))
                    .frame(width: 6, height: 6)
                    .opacity(segments.last?.isLive == true ? 1 : (sttService.isPaused ? 0.85 : 0.6))
                    .accessibilityHidden(true)
                Group {
                    if segments.isEmpty {
                        Text(Self.emptyStatusText(isListening: sttService.isListening, isPaused: sttService.isPaused))
                            .foregroundColor(OverlayInk.secondary(colorScheme))
                    } else {
                        // The newest words are at the end, so the start is cut.
                        line(segments)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
                // Upright and a size up: italics at 12.5pt over a call window
                // were the hardest text on the panel to read.
                .font(.system(size: 13.5, weight: .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.overlayPress)
        // Partials arrive several times a second: words stream in place, with
        // no animation that could never finish before the next one.
        .transaction { $0.animation = nil }
        .onChange(of: sttService.partialTranscript) { _, _ in LiveTranscriptFeed.sync(presence, stt: sttService) }
        .onChange(of: sttService.speakerPartialTranscript) { _, _ in LiveTranscriptFeed.sync(presence, stt: sttService) }
        .modifier(EngineActivitySync(
            sttService: sttService,
            sync: { LiveTranscriptFeed.sync(presence, stt: sttService) },
            reset: presence.reset
        ))
        .onAppear { LiveTranscriptFeed.sync(presence, stt: sttService) }
        .help("Show the full transcript")
        .accessibilityLabel(segments.last.map { "Transcript: \($0.text)" } ?? "Transcript")
        .accessibilityHint("Shows the full transcript")
    }
}

enum TranscriptLayoutMode: String {
    /// One line above the answer; the answer takes the full width.
    case ticker
    /// The transcript as its own column beside the answer.
    case column
}

/// Opens and folds the transcript column. A labelled button at the start of
/// the answer's header line, the same place in both layouts: an icon alone was
/// too easy to miss.
struct TranscriptLayoutToggle: View {
    let isColumn: Bool
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "text.bubble")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("Transcript")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                Image(systemName: isColumn ? "chevron.left" : "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(OverlayInk.secondary(colorScheme))
            }
            .foregroundStyle(OverlayInk.primary(colorScheme))
            .padding(.horizontal, 9)
            .frame(height: 24)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity((isColumn ? 0.12 : 0.07) + (isHovering ? 0.07 : 0)))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Color.primary.opacity(isHovering ? 0.24 : 0.12), lineWidth: 0.5)
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.overlayPress)
        .onHover { isHovering = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .fixedSize()
        .help(isColumn ? "Fold the transcript to one line" : "Show the full transcript")
        .accessibilityLabel(isColumn ? "Fold transcript" : "Show full transcript")
    }
}
