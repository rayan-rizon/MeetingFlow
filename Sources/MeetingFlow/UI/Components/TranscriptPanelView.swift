import SwiftUI

// MARK: - TranscriptPanelView

struct TranscriptPanelView: View {
    @ObservedObject var sttService: STTService
    @ObservedObject var contextManager: ConversationContextManager
    @Binding var searchQuery: String
    @Binding var isSearching: Bool
    
    @AppStorage("transcriptFontSize") private var transcriptFontSize: Double = 13.0

    @State private var showingOnlyPinned = false
    
    private var hasInterviewerTranscript: Bool {
        if !sttService.speakerPartialTranscript.isEmpty { return true }
        // Handoff buffer: keep mounted for 800ms after commit
        return Date().timeIntervalSince(sttService.lastSpeakerCommitTime) < 0.8
    }

    private var hasCandidateLiveActivity: Bool {
        if !sttService.partialTranscript.isEmpty { return true }
        if sttService.isSpeechDetected || sttService.isModelLoading || sttService.isMicCloudTranscribing || sttService.isMicTranscribing {
            return true
        }
        // Handoff buffer: keep mounted for 800ms after commit
        return Date().timeIntervalSince(sttService.lastMicCommitTime) < 0.8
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
                                    .fill(Color.orange.opacity(0.12))
                                RoundedRectangle(cornerRadius: 12)
                                    .stroke(Color.orange.opacity(0.35), lineWidth: 1)
                            } else {
                                Color.orange.opacity(0.04)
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
                        if sttService.isListening && (hasInterviewerTranscript || sttService.isSpeakerSpeechActive || sttService.isSystemCloudTranscribing || sttService.isSystemTranscribing) {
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
                            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .leading)))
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
                                sttService: sttService
                            )
                            .id("live-bottom")
                            .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .trailing)))
                        }

                        // Scroll anchor
                        Color.clear.frame(height: 1).id("transcript-bottom")
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 16)
                }
                .onChange(of: contextManager.history.count) { _ in
                    withAnimation(.linear(duration: 0.1)) {
                        proxy.scrollTo("transcript-bottom", anchor: .bottom)
                    }
                }
                .onChange(of: sttService.partialTranscript) { _ in
                    proxy.scrollTo("transcript-bottom", anchor: .bottom)
                }
                .onChange(of: sttService.speakerPartialTranscript) { _ in
                    proxy.scrollTo("transcript-bottom", anchor: .bottom)
                }
                .onChange(of: contextManager.pinnedTurnIDs) { pinnedIDs in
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
                .foregroundStyle(.primary.opacity(0.9))
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(
                    ZStack {
                        // 1. Foundation
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.50))
                        
                        // 2. Tint reflection
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(isInterviewer 
                                ? Color.blue.opacity(colorScheme == .light ? 0.15 : 0.12) 
                                : Color.green.opacity(colorScheme == .light ? 0.20 : 0.10))
                        
                        // 3. Glass material
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(.thinMaterial)
                        
                        // 4. Subtle depth overlay for dark mode
                        if colorScheme == .dark {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        }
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
                                        ? Color.blue.opacity(colorScheme == .light ? 0.55 : 0.25) 
                                        : Color.green.opacity(colorScheme == .light ? 0.65 : 0.25)),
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
        if isCloudProcessing { return "TRANSCRIBING..." }
        if isInterviewer     { return "SPEAKER" }
        return hasText ? "LIVE TRANSCRIPT" : "LISTENING"
    }

    private var labelColor: Color {
        let isLight = colorScheme == .light
        if isModelLoading    { return Color.orange.opacity(isLight ? 0.9 : 0.7) }
        if isCloudProcessing { return accentColor.opacity(isLight ? 0.9 : 0.65) }
        return accentColor.opacity(hasText ? (isLight ? 0.9 : 0.65) : (isLight ? 0.75 : 0.45))
    }

    var body: some View {
        VStack(alignment: isInterviewer ? .leading : .trailing, spacing: 5) {
            // ── Label row ───────────────────────────────────────────────────
            HStack(spacing: 5) {
                if isModelLoading || isCloudProcessing {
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
                        // InstantText: no animation — instant swap like Apple
                        // Dictation. Animation causes crossfade "flash" on every
                        // 300ms partial.
                        InstantText(
                            text: hasText ? text : lastNonEmptyText,
                            fontSize: fontSize,
                            weight: .medium,
                            multilineAlignment: isInterviewer ? .leading : .trailing
                        )
                        .foregroundStyle(.primary.opacity(0.80))
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .opacity((hasText || showTextGracePeriod) ? 1 : 0)
                        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: hasText || showTextGracePeriod)
                    }
                    .onChange(of: text) { _, newText in
                        if !newText.isEmpty {
                            lastNonEmptyText = newText
                            showTextGracePeriod = true
                            graceTimer?.invalidate()
                            graceTimer = nil
                        } else if isSpeechDetected {
                            // If speaker is supposedly still talking but text is empty,
                            // start the grace period to keep the last text visible.
                            graceTimer?.invalidate()
                            graceTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: false) { _ in
                                withAnimation {
                                    showTextGracePeriod = false
                                }
                            }
                        } else {
                            // Speech stopped.
                            // If we just committed, keep the grace period for a tiny bit longer (400ms)
                            // to avoid the flickering unmount before history renders.
                            let lastCommit = speaker == .interviewer ? sttService.lastSpeakerCommitTime : sttService.lastMicCommitTime
                            if Date().timeIntervalSince(lastCommit) < 0.5 {
                                graceTimer?.invalidate()
                                graceTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { _ in
                                    withAnimation { showTextGracePeriod = false }
                                }
                            } else {
                                showTextGracePeriod = false
                                graceTimer?.invalidate()
                                graceTimer = nil
                            }
                        }
                    }
                    // Stable minimum height prevents the bubble from collapsing
                    // between partials or during the bars→text hand-off.
                    .frame(minHeight: 44)
                    .background(
                        ZStack {
                            // 1. Foundation
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.05))
                            
                            // 2. Tint reflection
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isInterviewer 
                                    ? Color.blue.opacity(colorScheme == .light ? 0.04 : 0.05) 
                                    : Color.green.opacity(colorScheme == .light ? 0.06 : 0.04))
                            
                            // 3. Glass material
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(.thinMaterial)
                            
                            // 4. Subtle depth overlay for dark mode
                            if colorScheme == .dark {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            }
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
                                        ? Color.blue.opacity(colorScheme == .light ? 0.15 : 0.08) 
                                        : Color.green.opacity(colorScheme == .light ? 0.20 : 0.08),
                                    lineWidth: 0.4
                                )
                        }
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    // Animate container sizing smoothly as text changes, but NO crossfade
                    .animation(.easeOut(duration: 0.15), value: text)
                    .animation(.easeOut(duration: 0.15), value: hasText)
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
