import SwiftUI

// MARK: - TranscriptPanelView

enum CandidateLiveTranscriptPresentation {
    static func shouldRetainGraceText(
        isSpeechDetected: Bool,
        suppressionActive: Bool
    ) -> Bool {
        _ = isSpeechDetected
        return !suppressionActive
    }

    static func shouldShowBubble(
        isListening: Bool,
        suppressionActive: Bool,
        hasCandidateText: Bool,
        isMicTranscribing: Bool,
        isMicCloudTranscribing: Bool,
        isSpeechDetected: Bool,
        speakerActive: Bool,
        micDominantOverSpeaker: Bool
    ) -> Bool {
        _ = isMicTranscribing
        _ = isMicCloudTranscribing
        _ = micDominantOverSpeaker

        guard isListening else { return false }
        guard !suppressionActive else { return false }
        // Always show if there is actual candidate text to display.
        if hasCandidateText { return true }
        // Don't show empty bubble when speaker just stopped
        // The candidate bubble should only show with actual text
        return false
    }

}

enum SpeakerLiveTranscriptPresentation {
    static func shouldShowBubble(
        isListening: Bool,
        liveText: String,
        latestCommittedText: String,
        isCloudProcessing: Bool,
        isSpeechDetected: Bool,
        hasRecentEnergy: Bool,
        justCommitted: Bool
    ) -> Bool {
        guard isListening else { return false }

        let normalizedLiveText = liveText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedCommittedText = latestCommittedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let liveTextAlreadyHandedOff = justCommitted &&
            !normalizedLiveText.isEmpty &&
            !normalizedCommittedText.isEmpty &&
            normalizedLiveText == normalizedCommittedText

        if liveTextAlreadyHandedOff {
            return false
        }

        if !normalizedLiveText.isEmpty {
            return true
        }

        // Avoid a processing spinner immediately after the same text has already
        // been committed into history. The committed bubble is now the source of truth.
        if justCommitted {
            return false
        }

        if isCloudProcessing {
            return true
        }

        return isSpeechDetected && hasRecentEnergy
    }
}

struct TranscriptPanelView: View {
    @ObservedObject var sttService: STTService
    @ObservedObject var contextManager: ConversationContextManager
    @Binding var searchQuery: String
    @Binding var isSearching: Bool
    
    @AppStorage("transcriptFontSize") private var transcriptFontSize: Double = 13.0

    @State private var showingOnlyPinned = false
    
    private var hasInterviewerTranscript: Bool {
        !sttService.speakerPartialTranscript
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty
    }

    private var shouldShowInterviewerLiveBubble: Bool {
        let hasProcessing = sttService.isSystemCloudTranscribing || sttService.isSystemTranscribing
        let hasEnergyNow = sttService.systemAudioLevel > (AppConfig.systemAudioEnergyThreshold * 0.85)
        let justCommitted = Date().timeIntervalSince(sttService.lastSpeakerCommitTime) < 0.75
        let latestCommittedSpeakerText = contextManager.history.last(where: { $0.speaker == .interviewer })?.text
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return SpeakerLiveTranscriptPresentation.shouldShowBubble(
            isListening: sttService.isListening,
            liveText: sttService.speakerPartialTranscript,
            latestCommittedText: latestCommittedSpeakerText,
            isCloudProcessing: hasProcessing,
            isSpeechDetected: sttService.isSpeakerSpeechActive,
            hasRecentEnergy: hasEnergyNow,
            justCommitted: justCommitted
        )
    }

    private var hasCandidateLiveActivity: Bool {
        CandidateLiveTranscriptPresentation.shouldShowBubble(
            isListening: sttService.isListening,
            suppressionActive: sttService.isCandidateLiveTranscriptSuppressed,
            hasCandidateText: !sttService.partialTranscript.isEmpty,
            isMicTranscribing: sttService.isModelLoading || sttService.isMicTranscribing,
            isMicCloudTranscribing: sttService.isMicCloudTranscribing,
            isSpeechDetected: sttService.isSpeechDetected,
            speakerActive: sttService.isSpeakerSpeechActive,
            micDominantOverSpeaker: STTService.isMicDominantForSpeakerPriority(.init(
                micLevel: sttService.micLevel,
                systemAudioLevel: sttService.systemAudioLevel
            ))
        )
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
                ScrollView(.vertical, showsIndicators: false) {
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

                        ForEach(filteredHistory) { turn in
                            TranscriptBubble(
                                turn: turn,
                                fontSize: CGFloat(transcriptFontSize),
                                isPinned: contextManager.pinnedTurnIDs.contains(turn.id),
                                searchHighlight: isSearching ? searchQuery : nil,
                                onTogglePin: { contextManager.togglePin(turn.id) }
                            )
                            .id(turn.id)
                        }

                        // 1.5) Live Interviewer Partial Transcript
                        if shouldShowInterviewerLiveBubble {
                            LiveTranscriptBubble(
                                speaker: .interviewer,
                                text: sttService.speakerPartialTranscript,
                                fontSize: CGFloat(transcriptFontSize),
                                level: sttService.systemAudioLevel,
                                isModelLoading: sttService.isModelLoading,
                                isCloudProcessing: sttService.isSystemCloudTranscribing || sttService.isSystemTranscribing,
                                isSpeechDetected: sttService.isSpeakerSpeechActive,
                                sttService: sttService
                            )
                            .id("live-interviewer")
                            // Removing the scale/opacity transition to prevent layout surge 
                            // and "overlap flicker" when commit replaces it with a static bubble
                            .transition(.identity)
                        }

                        // 2) Live Partial Transcript (Candidate)
                        if sttService.isListening && hasCandidateLiveActivity {
                            LiveTranscriptBubble(
                                speaker: .candidate,
                                text: sttService.partialTranscript,
                                fontSize: CGFloat(transcriptFontSize),
                                level: sttService.micLevel,
                                isModelLoading: sttService.isModelLoading,
                                isCloudProcessing: sttService.isMicCloudTranscribing || sttService.isMicTranscribing,
                                isSpeechDetected: sttService.isSpeechDetected,
                                suppressionActive: sttService.isCandidateLiveTranscriptSuppressed,
                                sttService: sttService
                            )
                            .id("live-bottom")
                            .transition(.identity)
                        }

                        // Bottom padding for better focus on new content
                        Color.clear
                            .frame(height: 60)
                            .id("transcript-bottom-spacer")

                        // Scroll anchor
                        Color.clear.frame(height: 1).id("transcript-bottom")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
                .onChange(of: contextManager.history.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.25)) {
                        proxy.scrollTo("transcript-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: sttService.partialTranscript) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo("transcript-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: sttService.speakerPartialTranscript) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) {
                        proxy.scrollTo("transcript-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: contextManager.pinnedTurnIDs) { _, pinnedIDs in
                    if pinnedIDs.isEmpty {
                        showingOnlyPinned = false
                    }
                }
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
    @State private var isHovered = false
    @Environment(\.colorScheme) var colorScheme

    var body: some View {
        VStack(alignment: isInterviewer ? .leading : .trailing, spacing: 6) {
            HStack(spacing: 5) {
                if !isInterviewer {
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
                } else {
                    Text("YOU")
                        .foregroundStyle(colorScheme == .light ? Color(red: 0, green: 0.5, blue: 0.2) : Color.green.opacity(0.85))
                    ZStack {
                        Circle()
                            .fill(colorScheme == .light ? Color.green.opacity(0.20) : Color.green.opacity(0.12))
                            .frame(width: 16, height: 16)
                        Image(systemName: "person.wave.2.fill")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(colorScheme == .light ? Color(red: 0, green: 0.5, blue: 0.2) : Color.green.opacity(0.8))
                    }
                }

                // Relative timestamp — always in layout, visible on hover only
                Text(turn.timestamp.relativeDescription)
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(colorScheme == .light ? Color.primary.opacity(0.8) : Color.primary.opacity(0.55))
                    .opacity(isHovered ? 1.0 : (colorScheme == .light ? 0.9 : 0.7))

                if isInterviewer {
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
                : (colorScheme == .light ? Color(red: 0, green: 0.55, blue: 0.2) : Color.green.opacity(0.6)))
            .tracking(0.5)
            .padding(.horizontal, 4)

            highlightedText(turn.text)
                .font(.system(size: fontSize, weight: .medium, design: .rounded))
                .multilineTextAlignment(isInterviewer ? .leading : .trailing)
                .lineSpacing(4)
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
                                : Color.green.opacity(colorScheme == .light ? 0.12 : 0.07))
                        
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
                                        : Color.green.opacity(colorScheme == .light ? 0.55 : 0.28)),
                                lineWidth: isPinned ? 1.0 : 0.6
                            )
                    }
                )
                .shadow(color: isPinned ? Color.orange.opacity(0.12) : Color.black.opacity(colorScheme == .light ? 0.04 : 0.08), 
                        radius: isPinned ? 8 : 4, x: 0, y: isPinned ? 4 : 2)
                .animation(.easeOut(duration: 0.2), value: isPinned)
        }
        .frame(maxWidth: .infinity, alignment: isInterviewer ? .leading : .trailing)
        .padding(.horizontal, isInterviewer ? 0 : 20)
        .padding(.leading, isInterviewer ? 0 : 40)
        .padding(.trailing, isInterviewer ? 40 : 0)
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
    var isSpeechDetected: Bool = false
    var suppressionActive: Bool = false
    let sttService: STTService

    @State private var lastNonEmptyText: String = ""
    @State private var showTextGracePeriod: Bool = false
    @State private var graceTimer: Timer?

    var isInterviewer: Bool { speaker == .interviewer }
    var hasText: Bool { !text.isEmpty }
    @Environment(\.colorScheme) var colorScheme
    private var accentColor: Color {
        if colorScheme == .light {
            return isInterviewer ? Color(red: 0, green: 0.35, blue: 0.8) : Color(red: 0, green: 0.55, blue: 0.2)
        } else {
            return isInterviewer ? .blue : .green
        }
    }

    private var labelText: String {
        if isModelLoading    { return "LOADING MODEL..." }
        // To prevent flicker during natural speech pauses where the engine is quickly 
        // finalizing chunks, only show "TRANSCRIBING..." if we don't have text yet.
        if isCloudProcessing && !hasText { return "TRANSCRIBING..." }
        if isInterviewer     { return "SPEAKER" }
        return hasText ? "LIVE TRANSCRIPT" : "LISTENING"
    }

    private var labelColor: Color {
        let isLight = colorScheme == .light
        if isModelLoading    { return Color.orange.opacity(isLight ? 0.9 : 0.7) }
        if isCloudProcessing && !hasText { return accentColor.opacity(isLight ? 0.9 : 0.65) }
        return accentColor.opacity(hasText ? (isLight ? 0.9 : 0.65) : (isLight ? 0.75 : 0.45))
    }

    var body: some View {
        VStack(alignment: isInterviewer ? .leading : .trailing, spacing: 5) {
            // ── Label row ───────────────────────────────────────────────────
            HStack(spacing: 5) {
                if isModelLoading || (isCloudProcessing && !hasText) {
                    ProgressView().scaleEffect(0.38)
                } else {
                    ZStack {
                        Circle()
                            .fill(labelColor.opacity(0.2))
                            .frame(width: 16, height: 16)
                        Image(systemName: isInterviewer ? "dot.radiowaves.left.and.right" : "waveform")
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
            VStack(alignment: isInterviewer ? .leading : .trailing, spacing: 0) {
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
                    ZStack(alignment: isInterviewer ? .leading : .trailing) {
                        // ── Audio level bars ─────────────────────────────────
                        // Always in the layout tree (only opacity toggles) so the
                        // bubble height doesn't jump when text first arrives.
                        AudioLevelBars(level: level, color: accentColor)
                            .opacity((hasText || showTextGracePeriod) ? 0 : 0.7)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 10)
                            .allowsHitTesting(false)
                            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: hasText || showTextGracePeriod)

                        // ── Live partial text ─────────────────────────────────
                        // WordByWordText: Reveals text word-by-word with incremental
                        // animation. Prevents the "restart from scratch" flicker
                        // during live transcription updates.
                        WordByWordText(
                            fullText: hasText ? text : lastNonEmptyText,
                            fontSize: fontSize,
                            weight: .medium,
                            speed: 0.03, // Extra fast for live feel
                            multilineAlignment: isInterviewer ? .leading : .trailing
                        )
                        .foregroundStyle(.primary.opacity(colorScheme == .light ? 0.94 : 0.90))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .opacity((hasText || showTextGracePeriod) ? 1 : 0)
                        // Using a very subtle transition for the text container
                        .animation(.easeOut(duration: 0.1), value: hasText || showTextGracePeriod)
                    }
                    .onChange(of: text) { _, newText in
                        if !newText.isEmpty {
                            lastNonEmptyText = newText
                            showTextGracePeriod = true
                            graceTimer?.invalidate()
                            graceTimer = nil
                        } else {
                            // Speech ended — text was committed to history.
                            // Clear grace text immediately: the history bubble now shows this
                            // text, keeping it visible here too creates a visual duplicate.
                            showTextGracePeriod = false
                            graceTimer?.invalidate()
                            graceTimer = nil
                        }
                    }
                    .onChange(of: suppressionActive) { _, isSuppressed in
                        guard isSuppressed else { return }
                        graceTimer?.invalidate()
                        graceTimer = nil
                        lastNonEmptyText = ""
                        showTextGracePeriod = false
                    }
                    // ── Speech-resumed recovery ──────────────────────────────────────
                    // If a grace timer is running (bubble fading out) but VAD detects
                    // speech again, cancel the timer and immediately restore the bubble.
                    // This is the key fix for "resumed speech after brief pause" — without
                    // this, the timer fires on schedule even though the user is speaking again.
                    .onChange(of: isSpeechDetected) { _, isActive in
                        guard !suppressionActive else { return }
                        if isActive {
                            graceTimer?.invalidate()
                            graceTimer = nil
                            if !lastNonEmptyText.isEmpty {
                                showTextGracePeriod = true
                            }
                        }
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
                                    : Color.green.opacity(colorScheme == .light ? 0.10 : 0.05))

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
                                        : Color.green.opacity(colorScheme == .light ? 0.44 : 0.16),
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
        .padding(.horizontal, isInterviewer ? 0 : 20)
        .padding(.leading, isInterviewer ? 0 : 40)
        .padding(.trailing, isInterviewer ? 40 : 0)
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
