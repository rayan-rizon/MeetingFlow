import SwiftUI

// MARK: - OverlayView

/// Floating stealth overlay showing real-time speech transcript + concurrent AI response.
/// Layout:
///   ┌─────────────────────────────────┐
///   │ ● Meeting Flow        [⎘][✕]   │  ← header
///   ├─────────────────────────────────┤
///   │ 🎤  "Tell me about yourself…"  │  ← live STT transcript
///   ├─────────────────────────────────┤
///   │  Gemini Response               │
///   │  Start by framing your story…  │  ← streaming AI answer
///   ├─────────────────────────────────┤
///   │ [Technical]  92%  •  230ms     │  ← footer metadata
///   └─────────────────────────────────┘
@MainActor
struct OverlayView: View {

    @ObservedObject private var responseManager = ResponseManager.shared
    @ObservedObject private var sttService      = STTService.shared
    @ObservedObject private var contextManager  = ConversationContextManager.shared
    @State private var copyConfirm   = false
    @State private var clearConfirm  = false
    @State private var hovering      = false
    @State private var showReasoningHints = false
    @State private var cachedFollowUps: [String] = []

    @AppStorage("transcriptFontSize")      private var transcriptFontSize: Double = 13.0
    @AppStorage("overlayWidth")            private var overlayWidth: Double = 540.0
    @AppStorage("overlayHeight")           private var overlayHeight: Double = 280.0
    @AppStorage("isStealthMode")           private var isStealthMode: Bool = true
    @AppStorage("isTeleprompterMode")       private var isTeleprompterMode: Bool = false
    @AppStorage("isMetronomeEnabled")       private var isMetronomeEnabled: Bool = true

    @State private var teleprompterOffset: CGFloat = 0
    @State private var teleprompterTimer: Timer?

    // Orb state derived from combined service states
    private var orbState: PulsingOrb.OrbState {
        if responseManager.isGenerating { return .processing }
        if sttService.isListening       { return .listening  }
        if !responseManager.isOnline    { return .offline    }
        return .idle
    }

    // Whether we have anything to show
    private var hasPersistentHistory: Bool {
        !contextManager.history.isEmpty
    }
    private var hasTranscript: Bool {
        !sttService.partialTranscript.isEmpty
    }
    private var hasInterviewerTranscript: Bool {
        !sttService.interviewerPartialTranscript.isEmpty
    }
    private var hasResponse: Bool {
        !responseManager.streamingText.isEmpty || 
        responseManager.isGenerating || 
        !responseManager.responseHistory.isEmpty
    }
    private var streamingText: String {
        responseManager.streamingText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

                // ── Main Content Area (Side-by-Side) ──────────────
                HStack(alignment: .top, spacing: 0) {
                    // ── Live Transcript Panel ─────────────────────────
                    if hasPersistentHistory || hasTranscript || sttService.isListening {
                        transcriptPanel
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                    }

                    // ── Divider ───────────────────────────────────────
                    if (hasPersistentHistory || hasTranscript || sttService.isListening) && hasResponse {
                        Divider()
                            .opacity(0.12)
                            .padding(.vertical, 12)
                    }

                    // ── AI Response Panel ─────────────────────────────
                    if hasResponse {
                        responsePanel
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.move(edge: .trailing).combined(with: .opacity))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                // ── Reasoning Hints (collapsible) ─────────────────
                reasoningHintsSection

                // ── Empty State ───────────────────────────────────
                if !hasPersistentHistory && !hasTranscript && !hasResponse && !sttService.isListening {
                    emptyState
                }

                Spacer(minLength: 0)
                
                // ── Silence Coach ──────────────────────────────────
                silenceCoachSection

                // ── Footer ────────────────────────────────────────
                if responseManager.currentResponse != nil || responseManager.isGenerating {
                    Divider().opacity(0.05).padding(.horizontal, 12)
                    footerBar
                        .padding(.horizontal, 14)
                        .padding(.bottom, 8)
                        .padding(.top, 4)
                        .opacity(0.8)
                }
            }
        .frame(minWidth: 540, maxWidth: 1000, minHeight: 250, maxHeight: 1000)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { h in withAnimation(.easeOut(duration: 0.15)) { hovering = h } }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: hasTranscript)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: hasResponse)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: transcriptFontSize)
        .modifier(FollowUpCacheModifier(
            isProlongedSilence: sttService.isProlongedSilence,
            responseManager: responseManager,
            contextManager: contextManager,
            cachedFollowUps: $cachedFollowUps
        ))
    }


    // ── Header ───────────────────────────────────────────────────────

    private var headerBar: some View {
        HStack(spacing: 10) {
            ZStack {
                // Soft glow behind orb
                Circle()
                    .fill(orbStateColor)
                    .frame(width: 14, height: 14)
                    .blur(radius: 6)
                    .opacity(orbState == .idle ? 0 : 0.4)
                
                PulsingOrb(state: orbState, size: 7)
                    .frame(width: 22, height: 22)
            }

            statusText
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)

            Spacer()

            HStack(spacing: 8) {
                TranscriptActionButton(icon: clearConfirm ? "trash.fill" : "trash",
                                     color: clearConfirm ? .red : .secondary,
                                     tooltip: "Clear transcript",
                                     action: { clearTranscript() })

                TranscriptActionButton(icon: copyConfirm ? "checkmark" : "doc.on.doc",
                                     color: copyConfirm ? .green : .secondary,
                                     tooltip: "Copy response",
                                     action: { copyResponse() })

                if isStealthMode {
                    TranscriptActionButton(icon: "xmark",
                                         color: .secondary,
                                         tooltip: "Hide (⌥Space)",
                                         action: {
                        NotificationCenter.default.post(name: .toggleTranscript, object: nil)
                    })
                }
            }
            .opacity(hovering ? 1.0 : 0.6)
        }
    }

    private var orbStateColor: Color {
        switch orbState {
        case .listening: return Color(hue: 0.36, saturation: 0.75, brightness: 0.85)
        case .processing: return Color(hue: 0.60, saturation: 0.70, brightness: 0.95)
        case .offline: return Color(hue: 0.08, saturation: 0.60, brightness: 0.90)
        default: return .clear
        }
    }

    @ViewBuilder
    private var statusText: some View {
        if responseManager.isGenerating {
            HStack(spacing: 5) {
                Text("Generating")
                TypingIndicator()
            }
        } else if sttService.isListening {
            VStack(alignment: .leading, spacing: 2) {
                Text("Listening…")
                if sttService.isSystemAudioServiceRunning {
                    HStack(spacing: 4) {
                        SystemAudioIndicator(sttService: sttService)
                        Text("Meeting Audio")
                            .font(.system(size: 8, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("⚠️ No Sys Audio — ⌥Space for AI")
                        .font(.system(size: 8, weight: .medium, design: .rounded))
                        .foregroundStyle(.orange.opacity(0.8))
                }
            }
        } else if !responseManager.isOnline {
            HStack(spacing: 3) {
                Image(systemName: "wifi.slash").font(.system(size: 9))
                Text("Offline")
            }
        } else {
            HStack(spacing: 5) {
                Image(systemName: "macwindow.badge.plus")
                    .font(.system(size: 10, weight: .bold))
                Text("TRANSCRIPT")
                    .tracking(1.0)
                Text("·")
                Text("⌥SPACE")
                    .opacity(0.6)
            }
            .font(.system(size: 10, weight: .bold, design: .rounded))
        }

        // Metronome Indicator (Top Center) — uses isListening + state != .good
        // The 2-second linger in STTService handles delayed reset, so we don't
        // need to gate on isSpeechDetected (which resets instantly on pause).
        if isMetronomeEnabled && sttService.isListening && sttService.voiceDeliveryState != .good {
            MetronomeDot(state: sttService.voiceDeliveryState)
                .padding(.leading, 8)
                .transition(.opacity.combined(with: .scale))
                .animation(.easeInOut(duration: 0.4), value: sttService.voiceDeliveryState)
        }
    }

    // ── Live Transcript Panel ─────────────────────────────────────────

    private var transcriptPanel: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 16) {
                    // 1) Persistent History
                    ForEach(contextManager.history) { turn in
                        TranscriptBubble(turn: turn, fontSize: CGFloat(transcriptFontSize))
                            .id(turn.id)
                    }
                    
                    // 1.5) Live Interviewer Partial Transcript
                    // Show bubble as soon as speech is detected — before first word arrives.
                    if sttService.isListening && (hasInterviewerTranscript || sttService.isInterviewerSpeechActive) {
                        LiveTranscriptBubble(
                            speaker: .interviewer,
                            text: sttService.interviewerPartialTranscript,
                            fontSize: CGFloat(transcriptFontSize),
                            level: sttService.systemAudioLevel,
                            isCloudProcessing: sttService.isCloudTranscribing
                        )
                        .id("live-interviewer")
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .leading)))
                    }

                    // 2) Live Partial Transcript (Candidate)
                    if sttService.isListening {
                        LiveTranscriptBubble(
                            speaker: .candidate,
                            text: sttService.partialTranscript,
                            fontSize: CGFloat(transcriptFontSize),
                            level: sttService.micLevel,
                            isModelLoading: sttService.isModelLoading,
                            isCloudProcessing: sttService.isCloudTranscribing
                        )
                        .id("live-bottom")
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .trailing)))
                    }
                    
                    // Persistent anchor for auto-scroll
                    Color.clear.frame(height: 1).id("transcript-bottom")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .onChange(of: contextManager.history.count) { _ in
                withAnimation(.spring(response: 0.4, dampingFraction: 0.82)) {
                    proxy.scrollTo("transcript-bottom", anchor: .bottom)
                }
            }
            .onChange(of: sttService.partialTranscript) { _ in
                proxy.scrollTo("transcript-bottom", anchor: .bottom)
            }
            .onChange(of: sttService.interviewerPartialTranscript) { _ in
                proxy.scrollTo("transcript-bottom", anchor: .bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // ── Transcript Components ──────────────────────────────────────────

    private struct TranscriptBubble: View {
        let turn: ConversationTurn
        let fontSize: CGFloat
        
        var isInterviewer: Bool { turn.speaker == .interviewer }
        
        var body: some View {
            VStack(alignment: isInterviewer ? .leading : .trailing, spacing: 6) {
                HStack(spacing: 5) {
                    if isInterviewer {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 8))
                        Text("PARTICIPANT")
                    } else {
                        Text("YOU")
                        Image(systemName: "person.wave.2.fill")
                            .font(.system(size: 8))
                    }
                }
                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                .foregroundStyle(isInterviewer ? Color.blue.opacity(0.6) : Color.green.opacity(0.6))
                .tracking(0.5)
                .padding(.horizontal, 4)
                
                Text(turn.text)
                    .font(.system(size: fontSize, weight: .medium, design: .rounded))
                    .multilineTextAlignment(isInterviewer ? .leading : .trailing)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .foregroundStyle(.primary.opacity(0.9))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(isInterviewer ? Color.blue.opacity(0.12) : Color.green.opacity(0.12))
                            
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(.ultraThinMaterial)
                                .opacity(0.4)
                        }
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(isInterviewer ? Color.blue.opacity(0.18) : Color.green.opacity(0.18), lineWidth: 1)
                    )
                    .shadow(color: Color.black.opacity(0.03), radius: 4, x: 0, y: 2)
            }
            .frame(maxWidth: .infinity, alignment: isInterviewer ? .leading : .trailing)
            .padding(.horizontal, isInterviewer ? 0 : 20)
            .padding(.leading, isInterviewer ? 0 : 40)
            .padding(.trailing, isInterviewer ? 40 : 0)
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

        var isInterviewer: Bool { speaker == .interviewer }
        var hasText: Bool { !text.isEmpty }
        private var accentColor: Color { isInterviewer ? .blue : .green }

        private var labelText: String {
            if isModelLoading    { return "LOADING MODEL..." }
            if isCloudProcessing { return "TRANSCRIBING..." }
            if isInterviewer     { return "PARTICIPANT" }
            return hasText ? "LIVE TRANSCRIPT" : "LISTENING"
        }

        private var labelColor: Color {
            if isModelLoading    { return Color.orange.opacity(0.7) }
            if isCloudProcessing { return Color.blue.opacity(0.65) }
            return accentColor.opacity(hasText ? 0.65 : 0.45)
        }

        var body: some View {
            VStack(alignment: isInterviewer ? .leading : .trailing, spacing: 5) {
                // ── Label row ───────────────────────────────────────────────────
                HStack(spacing: 5) {
                    if isModelLoading || isCloudProcessing {
                        ProgressView().scaleEffect(0.38)
                    } else {
                        Image(systemName: isInterviewer ? "dot.radiowaves.left.and.right" : "waveform")
                            .font(.system(size: 8))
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
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.orange.opacity(0.04)))

                    } else if isCloudProcessing && !hasText {
                        VStack {
                            ProgressView()
                                .scaleEffect(0.6)
                                .tint(Color.blue.opacity(0.45))
                        }
                        .padding(.horizontal, 22)
                        .padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.blue.opacity(0.04)))

                    } else {
                        ZStack(alignment: isInterviewer ? .leading : .trailing) {
                            // ── Audio level bars ─────────────────────────────────
                            // Always in the layout tree (only opacity toggles) so the
                            // bubble height doesn't jump when text first arrives.
                            AudioLevelBars(level: level, color: accentColor)
                                .opacity(hasText ? 0 : 0.7)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                                .allowsHitTesting(false)

                            // ── Live partial text ─────────────────────────────────
                            // InstantText: no animation — instant swap like Apple
                            // Dictation. Animation causes crossfade "flash" on every
                            // 300ms partial.
                            InstantText(
                                text: hasText ? text : "",
                                fontSize: fontSize,
                                weight: .medium,
                                multilineAlignment: isInterviewer ? .leading : .trailing
                            )
                            .foregroundStyle(.primary.opacity(0.80))
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .opacity(hasText ? 1 : 0)
                        }
                        // Stable minimum height prevents the bubble from collapsing
                        // between partials or during the bars→text hand-off.
                        .frame(minHeight: 44)
                        .background(
                            ZStack {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(accentColor.opacity(0.08))
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .fill(.ultraThinMaterial)
                                    .opacity(0.15)
                            }
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(
                                    hasText ? accentColor.opacity(0.3) : Color.primary.opacity(0.1),
                                    lineWidth: hasText ? 1.5 : 1
                                )
                        )
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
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

    // ── AI Response Panel ─────────────────────────────────────────────

    private var responsePanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.blue)
                Text("AI RESPONSE")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.9))
                    .tracking(1.2)
            }
            .padding(.horizontal, 22)
            .padding(.top, 14)

            Group {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 0) {
                            responseHistoryList
                            activeResponseBlock
                            Color.clear.frame(height: 1).id("response-bottom")
                        }
                        .padding(.horizontal, 22)
                        .padding(.bottom, 20)
                    }
                    .onChange(of: streamingText) { _ in
                        // Auto-scroll as text streams in
                        proxy.scrollTo("response-bottom", anchor: .bottom)
                    }
                    .onChange(of: responseManager.responseHistory.count) { _ in
                        withAnimation {
                            proxy.scrollTo("response-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: responseManager.isGenerating) { state in
                        if state {
                            withAnimation {
                                proxy.scrollTo("response-bottom", anchor: .bottom)
                            }
                        }
                    }
                    .onReceive(NotificationCenter.default.publisher(for: NSNotification.Name("TeleprompterScroll"))) { _ in
                         if isTeleprompterMode {
                             proxy.scrollTo("response-bottom", anchor: .bottom)
                         }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .mask(
                    LinearGradient(
                        gradient: Gradient(stops: [
                            .init(color: .white, location: 0),
                            .init(color: .white, location: 0.92),
                            .init(color: .clear, location: 1)
                        ]),
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .animation(.easeInOut(duration: 0.3), value: streamingText.isEmpty)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color.primary.opacity(0.06))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
        )
    }

    private var responseHistoryList: some View {
        ForEach(Array(responseManager.responseHistory.enumerated()), id: \.element.id) { index, pastResponse in
            ResponseCard(
                response: pastResponse,
                isLatest: index == responseManager.responseHistory.count - 1,
                fontSize: CGFloat(transcriptFontSize)
            )
        }
    }

    private struct ResponseCard: View {
        let response: AIResponse
        let isLatest: Bool
        let fontSize: CGFloat
        
        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                if let questionText = response.questionText, !questionText.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Text("Q:")
                            .font(.system(size: max(10, fontSize - 2), weight: .bold, design: .rounded))
                            .foregroundStyle(isLatest ? .blue : .blue.opacity(0.6))
                        Text(questionText)
                            .font(.system(size: max(10, fontSize - 2), weight: .medium, design: .default))
                            .foregroundStyle(isLatest ? AnyShapeStyle(.primary.opacity(0.8)) : AnyShapeStyle(.secondary))
                            .italic()
                    }
                    .padding(.bottom, 2)
                }
                
                Text(response.text)
                    .font(.system(size: fontSize, weight: .medium, design: .default))
                    .lineSpacing(5)
                    .foregroundStyle(.primary.opacity(0.95))
            }
            .padding(16)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isLatest ? Color.blue.opacity(0.08) : Color.primary.opacity(0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isLatest ? Color.blue.opacity(0.4) : Color.primary.opacity(0.1), lineWidth: isLatest ? 1.5 : 1)
            )
            .padding(.bottom, 12)
        }
    }

    private var activeResponseBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            if responseManager.isGenerating && streamingText.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ShimmerLine(width: 320)
                    ShimmerLine(width: 260)
                    ShimmerLine(width: 290)
                }
                .padding(16)
                .transition(.opacity)
            } else if !streamingText.isEmpty {
                StreamingTextView(text: streamingText,
                                 isStreaming: responseManager.isGenerating,
                                 fontSize: CGFloat(transcriptFontSize),
                                 weight: .medium)
                    .lineSpacing(5)
                    .padding(16)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.blue.opacity(0.05))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.blue.opacity(0.35), lineWidth: 1)
        )
        .padding(.bottom, 12)
        .opacity((!streamingText.isEmpty || responseManager.isGenerating) ? 1 : 0)
    }

    // ── Reasoning Hints ───────────────────────────────────────────────

    private var hasReasoningHints: Bool {
        guard let response = responseManager.currentResponse else { return false }
        return !response.reasoningHints.isEmpty
    }

    @ViewBuilder
    private var reasoningHintsSection: some View {
        if hasReasoningHints, let hints = responseManager.currentResponse?.reasoningHints {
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
                            .foregroundStyle(Color(red: 1.0, green: 0.62, blue: 0.04))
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
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.orange.opacity(0.06))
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
                            .fill(Color.orange.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color.orange.opacity(0.08), lineWidth: 0.5)
                            )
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
        if sttService.isProlongedSilence && !responseManager.isGenerating {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "ear")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.purple)
                    Text("SILENCE DETECTED — YOU COULD ASK")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary.opacity(0.9))
                        .tracking(1.2)
                }
                .padding(.horizontal, 22)
                
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(cachedFollowUps, id: \.self) { suggestion in
                            Text(suggestion)
                                .font(.system(size: CGFloat(transcriptFontSize) - 1, weight: .medium, design: .rounded))
                                .foregroundStyle(.primary.opacity(0.8))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    Capsule()
                                        .fill(Color.purple.opacity(0.1))
                                )
                                .overlay(
                                    Capsule()
                                        .stroke(Color.purple.opacity(0.2), lineWidth: 1)
                                )
                        }
                    }
                    .padding(.horizontal, 22)
                    .padding(.bottom, 12)
                }
            }
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .animation(.spring(response: 0.4, dampingFraction: 0.8), value: sttService.isProlongedSilence)
        }
    }

    // ── Empty State ───────────────────────────────────────────────────

    private var emptyState: some View {
        VStack(spacing: 16) {
            ZStack {
                Circle()
                    .fill(sttService.isListening ? Color.orange.opacity(0.12) : Color.primary.opacity(0.03))
                    .frame(width: 54, height: 54)
                
                BreathingMicIcon(isListening: sttService.isListening)
            }
            
            VStack(spacing: 4) {
                Text(sttService.isListening ? "Listening for your question..." : "Ready to start")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary.opacity(0.7))
                
                Text(sttService.isListening ? "Speak naturally to generate real-time AI answers" : "Click 'Start Session' to begin transcription")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    // ── Supporting UI Elements ───────────────────────────────────────

    private struct BreathingMicIcon: View {
        let isListening: Bool
        @State private var breathe = false

        var body: some View {
            Image(systemName: "waveform.and.mic")
                .font(.system(size: 24))
                .foregroundStyle(isListening ? .orange : .secondary.opacity(0.3))
                .scaleEffect(breathe && isListening ? 1.15 : 1.0)
                .opacity(breathe && isListening ? 0.8 : 0.6)
                .onAppear {
                    withAnimation(.easeInOut(duration: 2.0).repeatForever(autoreverses: true)) {
                        breathe = true
                    }
                }
        }
    }

    // ── Footer ────────────────────────────────────────────────────────

    private var footerBar: some View {
        HStack(spacing: 8) {
            if let response = responseManager.currentResponse {
                CategoryBadge(category: response.questionCategory)
                ConfidencePill(confidence: response.confidence)
                Spacer()

                if !responseManager.alternatives.isEmpty {
                    HStack(spacing: 2) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                responseManager.cycleToPreviousAlternative()
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        Text("\(responseManager.selectedAlternativeIndex + 1)/\(responseManager.alternatives.count + 1)")
                            .font(.system(size: 9, weight: .medium, design: .monospaced))
                            .foregroundStyle(.secondary)

                        Button {
                            withAnimation(.easeInOut(duration: 0.2)) {
                                responseManager.cycleToNextAlternative()
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(Capsule())
                } else if responseManager.isGeneratingAlternatives {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.55)
                        Text("Loading variants…")
                            .font(.system(size: 9, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.04))
                    .clipShape(Capsule())
                } else if responseManager.canLoadAlternativesOnDemand {
                    Button {
                        responseManager.loadAlternativesForCurrentResponse()
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "square.stack.3d.up")
                            Text("Alternatives")
                        }
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
                
                // Regenerate Button
                Button {
                    responseManager.regenerateLastResponse()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                        Text("Regenerate")
                    }
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                
                Text("\(response.latencyMs)ms")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(.quaternary)
            } else if responseManager.isGenerating {
                HStack(spacing: 4) {
                    ProgressView().scaleEffect(0.5).tint(.secondary)
                    Text("Generating response…")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                }
                Spacer()
            } else if streamingText.isEmpty && hasTranscript {
                HStack(spacing: 4) {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange)
                    Text("Paused (Candidate Speaking)")
                        .font(.system(size: 10))
                        .foregroundStyle(.orange.opacity(0.8))
                }
                Spacer()
            }
        }
    }

    // ── Helpers ───────────────────────────────────────────────────────

    private func copyResponse() {
        let textToCopy = streamingText.isEmpty ? (responseManager.currentResponse?.text ?? "") : streamingText
        guard !textToCopy.isEmpty else { return }
        
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textToCopy, forType: .string)
        withAnimation(.spring(response: 0.25)) { copyConfirm = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation { copyConfirm = false }
        }
    }

    private func clearTranscript() {
        withAnimation(.spring(response: 0.25)) { clearConfirm = true }
        ResponseManager.shared.startNewSession()
        
        // Brief visual indicator
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            withAnimation { clearConfirm = false }
        }
    }

    // Removed helper in favor of specialized component

    private func setupTeleprompter(proxy: ScrollViewProxy?) {
        teleprompterTimer?.invalidate()
        guard isTeleprompterMode else { return }
        
        // Start a timer that slowly scrolls the response to the bottom
        // This is a simplified "teleprompter" that ensures the latest text is always moving into view
        // at a readable pace.
        teleprompterTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { _ in
            Task { @MainActor in
                guard !ResponseManager.shared.streamingText.isEmpty || !ResponseManager.shared.responseHistory.isEmpty else { return }
                withAnimation(.linear(duration: 1.0)) {
                    // We use the existing scroll-to-bottom logic but make it constant
                    NotificationCenter.default.post(name: NSNotification.Name("TeleprompterScroll"), object: nil)
                }
            }
        }
    }
}

// MARK: - Specialized Components

struct TranscriptActionButton: View {
    let icon: String
    let color: Color
    let tooltip: String
    let action: () -> Void
    
    @State private var isHovered = false
    
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isHovered ? color.opacity(0.12) : Color.primary.opacity(0.04))
                    .frame(width: 28, height: 28)
                
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(isHovered ? color : color.opacity(0.8))
            }
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .onHover { isHovered = $0 }
    }
}


// MARK: - System Audio Indicator (Confidence Spikes)

struct SystemAudioIndicator: View {
    @ObservedObject var sttService: STTService
    // We can animate the number of active bars based on the systemAudioLevel (which roughly stays 0.0 -> 0.1 for speech)
    // We'll map the RMS float to an active bar count (0 to 5)
    
    let barCount = 5
    let barWidth: CGFloat = 2.5
    let spacing: CGFloat = 2
    
    private var activeBars: Int {
        // RMS for speech is typically 0.001 to 0.05
        let level = sttService.systemAudioLevel
        if level <= 0.0005 { return 0 }
        if level <= 0.002  { return 1 }
        if level <= 0.008  { return 2 }
        if level <= 0.02   { return 3 }
        if level <= 0.05   { return 4 }
        return 5
    }
    
    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<barCount, id: \.self) { i in
                let isActive = i < activeBars
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(isActive ? Color.green.opacity(0.8) : Color.secondary.opacity(0.2))
                    .frame(width: barWidth, height: isActive ? CGFloat(6 + (i * 2)) : 4)
                    .animation(.spring(response: 0.2, dampingFraction: 0.6), value: activeBars)
            }
        }
        .frame(height: 14) // Max height
    }
}

// MARK: - Live Dot (pulsing red record indicator)

struct LiveDot: View {
    @State private var pulsing = false

    var body: some View {
        Circle()
            .fill(Color.red)
            .frame(width: 5, height: 5)
            .scaleEffect(pulsing ? 1.4 : 1.0)
            .opacity(pulsing ? 0.6 : 1.0)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) {
                    pulsing = true
                }
            }
    }
}

// MARK: - Audio Level Bars (real-time RMS-driven, replaces static WaveformView for live bubbles)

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

// MARK: - Waveform View (ambient idle indicator — shown when no audio level is available)

struct WaveformView: View {
    @State private var phase: Double = 0

    let barCount = 12
    let barWidth: CGFloat = 2.5
    let spacing: CGFloat = 3

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(0..<barCount, id: \.self) { i in
                let amplitude = sin(phase + Double(i) * 0.5) * 0.5 + 0.5
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(LinearGradient(
                        colors: [.secondary.opacity(0.35), .secondary.opacity(0.1)],
                        startPoint: .top, endPoint: .bottom))
                    .frame(width: barWidth, height: max(4, CGFloat(amplitude) * 16))
            }
        }
        .onAppear {
            withAnimation(.linear(duration: 1.2).repeatForever(autoreverses: false)) {
                phase = .pi * 2
            }
        }
    }
}

// MARK: - Typing Indicator

struct TypingIndicator: View {
    @State private var phase = 0
    @State private var animationTimer: Timer?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .fill(Color.secondary.opacity(phase == i ? 1.0 : 0.35))
                    .frame(width: 3, height: 3)
            }
        }
        .onAppear {
            animationTimer?.invalidate()
            let t = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { _ in
                Task { @MainActor in
                    withAnimation(.easeInOut(duration: 0.25)) {
                        phase = (phase + 1) % 3
                    }
                }
            }
            animationTimer = t
        }
        .onDisappear {
            animationTimer?.invalidate()
            animationTimer = nil
        }
    }
}

// MARK: - Shimmer Line

struct ShimmerLine: View {
    let width: CGFloat
    @State private var offset: CGFloat = -1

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
        let responseManager: ResponseManager
        let contextManager: ConversationContextManager
        @Binding var cachedFollowUps: [String]
        
        func body(content: Content) -> some View {
            content
                .onChange(of: isProlongedSilence) { newValue in
                    if newValue {
                        let category = responseManager.currentResponse?.questionCategory ?? contextManager.history.last?.questionCategory ?? .unknown
                        cachedFollowUps = FollowUpPredictor.shared.predict(
                            category: category,
                            history: contextManager.history,
                            role: ProfileManager.shared.activeProfile.role,
                            maxResults: 3
                        )
                    }
                }
        }
    }
}

// MARK: - Metronome Component

struct MetronomeDot: View {
    let state: STTService.DeliveryState
    @State private var pulsing = false
    
    var color: Color {
        switch state {
        case .good: return .green
        case .tooFast: return .red
        case .monotone: return .blue
        }
    }
    
    var label: String {
        switch state {
        case .good: return "PACE: GOOD"
        case .tooFast: return "SLOW DOWN"
        case .monotone: return "ADD INFLECTION"
        }
    }
    
    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .shadow(color: color.opacity(0.5), radius: 3)
                .scaleEffect(pulsing ? 1.3 : 1.0)
                .onAppear {
                    withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
                        pulsing = true
                    }
                }
            
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(0.8))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(0.1))
        .clipShape(Capsule())
        .transition(.opacity.combined(with: .scale))
    }
}
