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

struct TranscriptPanelView: View {
    @ObservedObject var sttService: STTService
    @ObservedObject var contextManager: ConversationContextManager
    @Binding var searchQuery: String
    @Binding var isSearching: Bool
    
    @AppStorage("transcriptFontSize") private var transcriptFontSize: Double = 13.0

    @State private var showingOnlyPinned = false
    /// Holds live bubbles on screen across the gaps STT engines leave between
    /// chunks, so a speaker's row no longer vanishes and reappears mid-sentence.
    @StateObject private var presence = LiveTranscriptPresence()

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
        var items = filteredHistory.map(TranscriptTimelineItem.committed)

        // Search and pinned-only modes intentionally remain stable snapshots.
        guard !isSearching, !showingOnlyPinned else {
            return TranscriptTimelineItem.chronological(items)
        }

        if presence.speaker.isVisible {
            items.append(.liveInterviewer(startedAt: presence.speaker.startedAt))
        }

        if presence.candidate.isVisible {
            items.append(.liveCandidate(startedAt: presence.candidate.startedAt))
        }

        return TranscriptTimelineItem.chronological(items)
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
                Button(action: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showingOnlyPinned.toggle()
                    }
                }) {
                    HStack(spacing: 4) {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 8))
                            .foregroundStyle(showingOnlyPinned ? Color(red: 1.0, green: 0.55, blue: 0.2) : Color.orange)
                        Text("\(contextManager.pinnedTurnIDs.count) pinned")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(showingOnlyPinned ? Color(red: 1.0, green: 0.55, blue: 0.2) : Color.orange.opacity(0.8))
                            .contentTransition(.numericText())
                        Spacer()
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 6)
                    .background(
                        ZStack {
                            if showingOnlyPinned {
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color.brandOrange.opacity(0.12))
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.brandOrange.opacity(0.35), lineWidth: 1)
                            } else {
                                Color.brandOrange.opacity(0.04)
                            }
                        }
                    )
                    .animation(.easeInOut(duration: 0.2), value: showingOnlyPinned)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 16) {
                        // 1) Persistent History (filtered by search when active)
                        if filteredHistory.isEmpty && isSearching && !searchQuery.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 20))
                                    .foregroundStyle(.secondary.opacity(0.4))
                                Text("No matches found")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary.opacity(0.6))
                                Button(action: {
                                    withAnimation { searchQuery = ""; isSearching = false }
                                }) {
                                    Text("Clear search")
                                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                                        .foregroundStyle(.blue)
                                }
                                .buttonStyle(.plain)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        } else if filteredHistory.isEmpty && showingOnlyPinned {
                            VStack(spacing: 8) {
                                Image(systemName: "pin.slash")
                                    .font(.system(size: 20))
                                    .foregroundStyle(.secondary.opacity(0.4))
                                Text("No pinned items")
                                    .font(.system(size: 12, weight: .medium, design: .rounded))
                                    .foregroundStyle(.secondary.opacity(0.6))
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        }

                        ForEach(timelineItems) { item in
                            switch item {
                            case .committed(let turn):
                                TranscriptBubble(
                                    turn: turn,
                                    fontSize: CGFloat(transcriptFontSize),
                                    isPinned: contextManager.pinnedTurnIDs.contains(turn.id),
                                    searchHighlight: isSearching ? searchQuery : nil,
                                    onTogglePin: { contextManager.togglePin(turn.id) }
                                )
                                .id(item.id)

                            case .liveInterviewer:
                                LiveTranscriptBubble(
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
                                LiveTranscriptBubble(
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

                        // Scroll anchor
                        Color.clear.frame(height: 1).id("transcript-bottom")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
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

                    // Put the start of the newest committed sentence in view. A forced
                    // bottom anchor clipped its speaker label whenever the row plus the
                    // old 60pt spacer exceeded the compact overlay height.
                    if let newestTurnID = filteredHistory.last?.id {
                        withAnimation(.easeOut(duration: 0.25)) {
                            proxy.scrollTo(newestTurnID, anchor: .top)
                        }
                    }
                }
                // Live partials arrive several times a second. Anchoring them to
                // .bottom matches the committed-turn scroll direction — the old
                // .center anchor yanked the view back up every time a turn
                // committed, so the reading position bounced between two spots.
                .onChange(of: sttService.partialTranscript) { _, _ in
                    syncPresence()
                    if presence.candidate.isVisible {
                        proxy.scrollTo("transcript-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: sttService.speakerPartialTranscript) { _, _ in
                    syncPresence()
                    if presence.speaker.isVisible {
                        proxy.scrollTo("transcript-bottom", anchor: .bottom)
                    }
                }
                // Activity signals only ever *hold* a bubble open, never open one,
                // so they don't need to move the scroll position.
                .onChange(of: sttService.isSpeakerSpeechActive) { _, _ in syncPresence() }
                .onChange(of: sttService.isSpeechDetected) { _, _ in syncPresence() }
                .onChange(of: sttService.isSystemCloudTranscribing) { _, _ in syncPresence() }
                .onChange(of: sttService.isSystemTranscribing) { _, _ in syncPresence() }
                .onChange(of: sttService.isMicCloudTranscribing) { _, _ in syncPresence() }
                .onChange(of: sttService.isMicTranscribing) { _, _ in syncPresence() }
                .onChange(of: sttService.isCandidateLiveTranscriptSuppressed) { _, _ in syncPresence() }
                .onChange(of: sttService.isCandidateAttributionPending) { _, _ in syncPresence() }
                .onChange(of: sttService.isListening) { _, listening in
                    if listening { syncPresence() } else { presence.reset() }
                }
                .onChange(of: contextManager.pinnedTurnIDs) { _, pinnedIDs in
                    if pinnedIDs.isEmpty {
                        showingOnlyPinned = false
                    }
                }
                .onAppear { syncPresence() }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.spring(response: 0.3, dampingFraction: 0.82), value: isSearching)
    }
}

// ── Transcript Components ──────────────────────────────────────────

private struct TranscriptBubble: View {
    let turn: ConversationTurn
    let fontSize: CGFloat
    var isPinned: Bool = false
    var searchHighlight: String? = nil
    var onTogglePin: (() -> Void)? = nil

    var isInterviewer: Bool { turn.speaker == .interviewer }
    var isMicrophoneOnly: Bool { turn.transcriptSource == .microphoneOnly }
    /// Unattributed microphone capture must never occupy the candidate lane.
    var isRightAligned: Bool { !isInterviewer && !isMicrophoneOnly }
    private var participantColor: Color {
        if isInterviewer { return .blue }
        return isMicrophoneOnly ? .orange : .green
    }
    @State private var isHovered = false
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(alignment: isRightAligned ? .trailing : .leading, spacing: 6) {
            HStack(spacing: 5) {
                if isRightAligned {
                    // For Candidate (Right), push everything to the right
                    Spacer()
                    
                    // Pin toggle (Always visible, fades in prominence)
                    if let onTogglePin {
                        Button(action: onTogglePin) {
                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(isPinned ? .orange : (isHovered ? .secondary : Color.secondary.opacity(0.3)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 4)
                        .animation(.easeOut(duration: 0.2), value: isPinned)
                        .animation(.easeOut(duration: 0.2), value: isHovered)
                    }
                }

                if isInterviewer {
                    ZStack {
                        Circle()
                            .fill(colorScheme == .light ? Color.blue.opacity(0.20) : Color.blue.opacity(0.12))
                            .frame(width: 16, height: 16)
                        Image(systemName: "person.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(colorScheme == .light ? Color(red: 0, green: 0.35, blue: 0.8) : Color.blue.opacity(0.8))
                    }
                    Text("SPEAKER")
                        .foregroundStyle(colorScheme == .light ? Color(red: 0, green: 0.35, blue: 0.8) : Color.blue.opacity(0.85))
                } else if isMicrophoneOnly {
                    ZStack {
                        Circle()
                            .fill(participantColor.opacity(colorScheme == .light ? 0.20 : 0.12))
                            .frame(width: 16, height: 16)
                        Image(systemName: "mic.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(participantColor.opacity(colorScheme == .light ? 0.9 : 0.8))
                    }
                    Text("MICROPHONE — UNATTRIBUTED")
                        .foregroundStyle(Color.orange.opacity(colorScheme == .light ? 0.95 : 0.85))
                } else {
                    Text("YOU")
                        .foregroundStyle(colorScheme == .light ? Color(red: 0, green: 0.5, blue: 0.2) : Color.green.opacity(0.85))
                    ZStack {
                        Circle()
                            .fill(participantColor.opacity(colorScheme == .light ? 0.20 : 0.12))
                            .frame(width: 16, height: 16)
                        Image(systemName: "person.wave.2.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(participantColor.opacity(colorScheme == .light ? 0.9 : 0.8))
                    }
                }

                // Relative timestamp — always in layout, visible on hover only
                Text(turn.timestamp.relativeDescription)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(colorScheme == .light ? Color.primary.opacity(0.8) : Color.primary.opacity(0.55))
                    .opacity(isHovered ? 1.0 : (colorScheme == .light ? 0.9 : 0.7))

                if !isRightAligned {
                    Spacer()

                    // Pin toggle (Always visible, fades in prominence)
                    if let onTogglePin {
                        Button(action: onTogglePin) {
                            Image(systemName: isPinned ? "pin.fill" : "pin")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(isPinned ? .orange : (isHovered ? .secondary : Color.secondary.opacity(0.3)))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.leading, 4)
                        .animation(.easeOut(duration: 0.2), value: isPinned)
                        .animation(.easeOut(duration: 0.2), value: isHovered)
                    }
                }
            }
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(isInterviewer
                ? (colorScheme == .light ? Color(red: 0, green: 0.35, blue: 0.8) : Color.blue.opacity(0.6))
                : participantColor.opacity(colorScheme == .light ? 0.75 : 0.6))
            .tracking(0.5)
            .padding(.horizontal, 4)

            highlightedText(turn.text)
                .font(.system(size: fontSize, weight: .medium, design: .rounded))
                .multilineTextAlignment(isRightAligned ? .trailing : .leading)
                .lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .foregroundStyle(.primary.opacity(colorScheme == .light ? 0.94 : 0.92))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.thinMaterial)
                        
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(colorScheme == .dark ? Color.black.opacity(0.48) : Color.white.opacity(0.82))

                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isInterviewer
                                ? Color.blue.opacity(colorScheme == .light ? 0.10 : 0.08)
                                : participantColor.opacity(colorScheme == .light ? 0.12 : 0.07))
                        
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .light ? 0.28 : 0.08),
                                        Color.clear
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                    }
                )
                .overlay(
                    ZStack {
                        // Crisp Specular Edge
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(Color.white.opacity(colorScheme == .light ? 0.25 : 0.10), lineWidth: 0.5)
                        
                        // Tinted Border
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(
                                isPinned
                                    ? Color.orange.opacity(0.4)
                                    : (isInterviewer
                                        ? Color.blue.opacity(colorScheme == .light ? 0.48 : 0.28)
                                        : participantColor.opacity(colorScheme == .light ? 0.55 : 0.28)),
                                lineWidth: isPinned ? 1.0 : 0.6
                            )
                    }
                )
                .shadow(color: isPinned ? Color.orange.opacity(0.12) : Color.black.opacity(colorScheme == .light ? 0.04 : 0.08), 
                        radius: isPinned ? 8 : 4, x: 0, y: isPinned ? 4 : 2)
                .animation(.easeOut(duration: 0.2), value: isPinned)
        }
        .frame(maxWidth: .infinity, alignment: isInterviewer ? .leading : .trailing)
        .padding(.leading, isInterviewer ? 0 : 32)
        .padding(.trailing, isInterviewer ? 32 : 0)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.15), value: isHovered)
    }

    /// Returns Text with all search matches highlighted in yellow.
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
            result = result + Text(String(text[range])).bold().foregroundColor(.yellow)
            searchStart = range.upperBound
        }

        // Add remaining text after last match
        if searchStart < text.endIndex {
            result = result + Text(String(text[searchStart..<text.endIndex]))
        }

        return result
    }
}

private struct LiveTranscriptBubble: View {
    let speaker: SpeakerLabel
    let text: String
    let fontSize: CGFloat
    /// Real-time RMS level from STTService (micLevel or systemAudioLevel).
    var level: Float = 0.0
    var isModelLoading: Bool = false
    var isCloudProcessing: Bool = false
    var isMicrophoneOnly: Bool = false

    var isInterviewer: Bool { speaker == .interviewer }
    var hasText: Bool { !text.isEmpty }
    /// While system capture is off, live microphone words are displayed in the
    /// neutral lane rather than in the candidate's position.
    var isRightAligned: Bool { !isInterviewer && !isMicrophoneOnly }
    @Environment(\.colorScheme) var colorScheme
    private var accentColor: Color {
        if colorScheme == .light {
            if isInterviewer { return Color(red: 0, green: 0.35, blue: 0.8) }
            return isMicrophoneOnly ? .orange : Color(red: 0, green: 0.55, blue: 0.2)
        } else {
            return isInterviewer ? .blue : (isMicrophoneOnly ? .orange : .green)
        }
    }

    private var labelText: String {
        if isModelLoading    { return "LOADING MODEL..." }
        // To prevent flicker during natural speech pauses where the engine is quickly 
        // finalizing chunks, only show "TRANSCRIBING..." if we don't have text yet.
        if isCloudProcessing && !hasText { return "TRANSCRIBING..." }
        if isInterviewer     { return "SPEAKER" }
        if isMicrophoneOnly  { return "MICROPHONE — SPEAKER CAPTURE OFF" }
        return hasText ? "LIVE TRANSCRIPT" : "LISTENING"
    }

    private var labelColor: Color {
        let isLight = colorScheme == .light
        if isModelLoading    { return Color.orange.opacity(isLight ? 0.9 : 0.7) }
        if isCloudProcessing && !hasText { return accentColor.opacity(isLight ? 0.9 : 0.65) }
        return accentColor.opacity(hasText ? (isLight ? 0.9 : 0.65) : (isLight ? 0.75 : 0.45))
    }

    var body: some View {
        VStack(alignment: isRightAligned ? .trailing : .leading, spacing: 5) {
            // ── Label row ───────────────────────────────────────────────────
            HStack(spacing: 5) {
                if isModelLoading || (isCloudProcessing && !hasText) {
                    ProgressView().scaleEffect(0.38)
                } else {
                    ZStack {
                        Circle()
                            .fill(labelColor.opacity(0.2))
                            .frame(width: 16, height: 16)
                        Image(systemName: isInterviewer ? "dot.radiowaves.left.and.right" : (isMicrophoneOnly ? "mic.fill" : "waveform"))
                            .font(.system(size: 8, weight: .bold))
                    }
                }
                Text(labelText)
            }
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(labelColor)
            .tracking(0.8)
            .padding(.horizontal, 4)

            // ── Content area ────────────────────────────────────────────────
            VStack(alignment: isRightAligned ? .trailing : .leading, spacing: 0) {
                if isModelLoading {
                    HStack(spacing: 8) {
                        Text("Preparing speech engine...")
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.orange.opacity(0.04)))

                } else if isCloudProcessing && !hasText {
                    VStack {
                        ProgressView()
                            .scaleEffect(0.6)
                            .tint(accentColor.opacity(0.45))
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(accentColor.opacity(0.04)))

                } else {
                    ZStack(alignment: isRightAligned ? .trailing : .leading) {
                        // ── Audio level bars ─────────────────────────────────
                        // Always in the layout tree so the bubble height does not
                        // jump while the recognizer moves from audio to text.
                        AudioLevelBars(level: level, color: accentColor)
                            .opacity(hasText ? 0 : 0.7)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                            .animation(.easeOut(duration: 0.12), value: hasText)

                        // ── Live partial text ─────────────────────────────────
                        // STT engines revise partials frequently. InstantText updates
                        // in place and never restarts from zero words on a remount.
                        InstantText(
                            text: text,
                            fontSize: fontSize,
                            weight: .medium,
                            multilineAlignment: isRightAligned ? .trailing : .leading
                        )
                        .foregroundStyle(.primary.opacity(colorScheme == .light ? 0.94 : 0.90))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .opacity(hasText ? 1 : 0)
                        .animation(nil, value: text)
                    }
                    // Stable minimum height prevents the bubble from collapsing
                    // between partials or during the bars→text hand-off.
                    .frame(minHeight: 44)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.thinMaterial)

                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(colorScheme == .dark ? Color.black.opacity(0.48) : Color.white.opacity(0.84))

                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isInterviewer
                                    ? Color.blue.opacity(colorScheme == .light ? 0.08 : 0.06)
                                    : accentColor.opacity(colorScheme == .light ? 0.10 : 0.05))

                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [
                                            Color.white.opacity(colorScheme == .light ? 0.26 : 0.07),
                                            Color.clear
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                        }
                    )
                    .overlay(
                        ZStack {
                             // Crisp Specular Edge
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.white.opacity(colorScheme == .light ? 0.25 : 0.10), lineWidth: 0.5)
                            
                            // Tinted Border
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    isInterviewer
                                        ? Color.blue.opacity(colorScheme == .light ? 0.40 : 0.16)
                                        : accentColor.opacity(colorScheme == .light ? 0.44 : 0.16),
                                    lineWidth: 0.4
                                )
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: Color.black.opacity(colorScheme == .light ? 0.04 : 0.08), 
                            radius: 4, x: 0, y: 2)
                    .id("stt-bubble-\(isInterviewer)")
                }
            }
            .frame(maxWidth: .infinity, alignment: isInterviewer ? .leading : .trailing)
            .animation(.easeOut(duration: 0.25), value: isCloudProcessing)
            .animation(.easeOut(duration: 0.25), value: isModelLoading)
        }
        .frame(maxWidth: .infinity, alignment: isInterviewer ? .leading : .trailing)
        .padding(.leading, isInterviewer ? 0 : 32)
        .padding(.trailing, isInterviewer ? 32 : 0)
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
