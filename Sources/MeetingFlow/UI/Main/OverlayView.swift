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

    @ObservedObject private var responseManager    = ResponseManager.shared
    @ObservedObject private var sttService        = STTService.shared
    @ObservedObject private var contextManager    = ConversationContextManager.shared
    @ObservedObject private var subscriptionService = SubscriptionService.shared
    @ObservedObject private var captureVM        = ScreenCaptureViewModel.shared
    @ObservedObject private var reportService    = MeetingReportService.shared
    @ObservedObject private var whisperState     = WhisperState.shared
    @State private var copyConfirm   = false
    @State private var clearConfirm  = false
    @State private var showUndoToast = false
    @State private var undoSnapshot: (history: [ConversationTurn], responses: [AIResponse])? = nil
    @State private var undoDismissTask: DispatchWorkItem? = nil
    @State private var hovering      = false
    @State private var showReasoningHints = false
    @State private var cachedFollowUps: [SilenceSuggestion] = []
    @State private var isLoadingFollowUps = false
    @State private var followUpRequestID = UUID()

    // Transcript Search & Pin
    @State private var searchQuery: String = ""
    @State private var isSearching: Bool = false

    @AppStorage("transcriptFontSize")      private var transcriptFontSize: Double = 13.0
    @AppStorage("overlayWidth")            private var overlayWidth: Double = 540.0
    @AppStorage("overlayHeight")           private var overlayHeight: Double = 280.0
    @AppStorage("isStealthMode")           private var isStealthMode: Bool = true
    @AppStorage("isTeleprompterMode")       private var isTeleprompterMode: Bool = false
    @AppStorage("isMetronomeEnabled")       private var isMetronomeEnabled: Bool = true
    @AppStorage("isFocusMode")              private var isFocusMode: Bool = false
    @Environment(\.colorScheme) var colorScheme
    
    @State private var teleprompterOffset: CGFloat = 0
    @State private var teleprompterTimer: Timer?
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
    private var hasResponse: Bool {
        !responseManager.streamingText.isEmpty || 
        responseManager.isGenerating || 
        !responseManager.responseHistory.isEmpty
    }
    
    // Whether there is any content to clear
    private var hasTranscriptContent: Bool {
        hasPersistentHistory || hasTranscript || hasInterviewerTranscript || hasResponse || responseManager.currentResponse != nil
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerBar
                    .padding(.horizontal, 14)
                    .padding(.top, 12)
                    .padding(.bottom, 8)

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
                                .background(Capsule().fill(Color.blue.opacity(0.7)))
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
                                .fill(.ultraThinMaterial)
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(Color.brandOrange.opacity(0.35), lineWidth: 0.5)
                        )
                    )
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // ── AI Error Banner ──────────────────────────────
                if let errorMsg = responseManager.lastErrorMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                        Text(errorMsg)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) {
                                responseManager.dismissError()
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 16, height: 16)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(Color.red.opacity(0.10))
                    .overlay(
                        Rectangle()
                            .frame(height: 1)
                            .foregroundStyle(Color.red.opacity(0.25)),
                        alignment: .top
                    )
                    .transition(.move(edge: .top).combined(with: .opacity))
                }

                // ── Whisper Model Download Banner ────────────────
                if whisperState.isDownloading {
                    whisperDownloadBanner
                        .padding(.horizontal, 12)
                        .padding(.bottom, 4)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                // ── Post-Meeting Report (replaces main content) ──────────────
                if reportService.currentReport != nil && !sttService.isListening {
                    MeetingReportView(report: reportService.currentReport!)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity.combined(with: .scale(scale: 0.97)))
                        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: reportService.currentReport != nil)
                } else {
                    // ── Main Content Area (Side-by-Side) ──────────────
                    HStack(alignment: .top, spacing: 0) {
                        // ── Live Transcript Panel ─────────────────────────
                        if hasPersistentHistory || hasTranscript || hasInterviewerTranscript || sttService.isListening {
                            TranscriptPanelView(
                                sttService: sttService,
                                contextManager: contextManager,
                                searchQuery: $searchQuery,
                                isSearching: $isSearching
                            )
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .transition(.move(edge: .leading).combined(with: .opacity))
                        }

                        // ── Divider ───────────────────────────────────────
                        if (hasPersistentHistory || hasTranscript || hasInterviewerTranscript || sttService.isListening) && hasResponse {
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
                    if !hasPersistentHistory && !hasTranscript && !hasInterviewerTranscript && !hasResponse && !sttService.isListening && !captureVM.showCodePanel {
                        emptyState
                    }
                }

                // ── Code Panel (Screen Capture) ───────────────────
                // Rendered OUTSIDE the transcript/response area so it remains
                // visible even when the overview transcript is hidden/empty.
                if captureVM.showCodePanel {
                    Spacer(minLength: 4).frame(maxHeight: 8)

                    CodePanelView(viewModel: captureVM)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                } else {
                    Spacer(minLength: 0)
                }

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
        .onReceive(NotificationCenter.default.publisher(for: .newSessionRequested)) { _ in
            // Auto-dismiss report on new session
            MeetingReportService.shared.dismissReport()
            clearTranscript()
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: hasTranscript)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: hasResponse)
        .animation(.spring(response: 0.35, dampingFraction: 0.82), value: transcriptFontSize)
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: whisperState.isDownloading)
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
            // Stop the repeating teleprompter timer so it doesn't keep firing
            // (and capturing the scroll proxy) after the overlay goes away.
            teleprompterTimer?.invalidate()
            teleprompterTimer = nil
        }
    }


    // ── Header ───────────────────────────────────────────────────────

    private var headerBar: some View {
        HStack(spacing: 10) {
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

            // Live Confidence Coach — appears when delivery quality drops
            ConfidenceCoachView(isListening: sttService.isListening)

            // Screen context badge
            if !captureVM.screenContext.isEmpty {
                ScreenContextBadge(context: captureVM.screenContext)
                    .transition(.opacity.combined(with: .scale))
            }

            Spacer()

            HStack(spacing: 8) {
                TranscriptActionButton(icon: isFocusMode ? "eye.fill" : "eye",
                                     color: isFocusMode ? .blue : .secondary,
                                     tooltip: "Focus Mode (Enlarge text)",
                                     isActive: isFocusMode,
                                     action: {
                                         withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) {
                                             isFocusMode.toggle()
                                         }
                                     })

                TranscriptActionButton(icon: "magnifyingglass",
                                     color: isSearching ? .blue : .secondary,
                                     tooltip: "Search transcript",
                                     isActive: false, // User requested to skip active state for search
                                     action: {
                                         withAnimation(.spring(response: 0.3)) { isSearching.toggle() }
                                         if isSearching {
                                             UnifiedWindowController.shared.activateForSearch()
                                         }
                                     })

                TranscriptActionButton(icon: clearConfirm ? "trash.fill" : "trash",
                                     color: clearConfirm ? .red : .secondary,
                                     tooltip: "Clear transcript",
                                     isActive: false,
                                     action: { clearTranscript() })
                .opacity(hasTranscriptContent ? 1.0 : 0.4)
                .disabled(!hasTranscriptContent)

                TranscriptActionButton(icon: copyConfirm ? "checkmark" : "doc.on.doc",
                                     color: copyConfirm ? .green : .secondary,
                                     tooltip: "Copy response",
                                     isActive: copyConfirm,
                                     action: { copyResponse() })

                // Screen Capture button — disabled unless meeting is active
                if captureVM.isPremiumUser {
                    let isBusy = captureVM.isCapturing || captureVM.isAnalyzing || captureVM.isSolving
                    let meetingReady = captureVM.isMeetingActive

                    TranscriptActionButton(
                        icon: isBusy ? "camera.fill" : "camera",
                        color: isBusy ? .cyan : (meetingReady ? .secondary : .secondary),
                        tooltip: meetingReady ? "Capture screen (⌥⌘S)" : "Start a meeting first to capture screen",
                        isActive: isBusy,
                        action: { captureVM.captureAndAnalyze() }
                    )
                    .opacity(meetingReady || isBusy ? 1.0 : 0.35)
                    .disabled(!meetingReady && !isBusy)
                } else {
                    TranscriptActionButton(
                        icon: "camera",
                        color: .secondary.opacity(0.4),
                        tooltip: "Screen capture — available on Pro",
                        isActive: false,
                        action: { EventBus.shared.publish(.settingsOpenRequested(tab: "Subscription")) }
                    )
                }

                // Capture status badge
                if !captureVM.captureStatus.isEmpty {
                    CaptureStatusBadge(
                        status: captureVM.captureStatus,
                        isBusy: captureVM.isCapturing || captureVM.isAnalyzing || captureVM.isSolving
                    )
                    .transition(.opacity.combined(with: .scale))
                }
            }
            .opacity(hovering ? 1.0 : 0.75)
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
                Capsule().fill(.ultraThinMaterial)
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

    @ViewBuilder
    private var statusText: some View {
        HStack(spacing: 6) {
            if responseManager.isGenerating {
                Image(systemName: "brain.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.blue)
                Text("Generating response")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
            } else if sttService.isListening {
                Image(systemName: sttService.isSystemAudioServiceRunning ? "ear.fill" : "mic.fill")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.green)
                Text(sttService.isSystemAudioServiceRunning ? "Listening to meeting" : "Listening (mic)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.primary)
            } else if !responseManager.isOnline {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.red)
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
            if isMetronomeEnabled && sttService.isListening && sttService.voiceDeliveryState != .good {
                MetronomeDot(state: sttService.voiceDeliveryState)
                    .padding(.leading, 4)
                    .transition(.opacity.combined(with: .scale))
                    .animation(.easeInOut(duration: 0.4), value: sttService.voiceDeliveryState)
            }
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

                            // Intent-based interaction bubbles (Elaborate / Give Example / Next Point)
                            InteractionBubblesView(
                                responseManager: responseManager,
                                subscriptionService: SubscriptionService.shared
                            )
                            InteractionBubblesLoadingView(responseManager: responseManager)

                            Color.clear.frame(height: 1).id("response-bottom")
                            
                            // Bottom padding for better focus on new content
                            Color.clear
                                .frame(height: 80)
                                .id("response-bottom-spacer")
                        }
                        .padding(.horizontal, 22)
                        .padding(.bottom, 20)
                    }
                    .onChange(of: streamingText) {
                        scheduleResponseAutoScroll {
                            proxy.scrollTo("response-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: responseManager.responseHistory.count) {
                        withAnimation {
                            proxy.scrollTo("response-bottom", anchor: .bottom)
                        }
                    }
                    .onChange(of: responseManager.isGenerating) {
                        if responseManager.isGenerating {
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
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.primary.opacity(0.04))
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.ultraThinMaterial)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
        )
    }

    private var responseHistoryList: some View {
        let history = responseManager.responseHistory.dropLast()
        let isStreamingOrDisplayed = !responseManager.streamingText.isEmpty || responseManager.isGenerating || responseManager.displayedResponse != nil
        
        // Only show history in a compact collapsed section, not expanded cards
        return ForEach(Array(history.suffix(2).enumerated()), id: \.element.id) { index, pastResponse in
            CompactResponseCard(
                response: pastResponse,
                isLatest: index == history.count - 1 && !isStreamingOrDisplayed,
                fontSize: CGFloat(transcriptFontSize) + (isFocusMode ? 8.0 : 0.0)
            )
        }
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
                    .fill(Color.primary.opacity(colorScheme == .dark ? (isExpanded ? 0.1 : 0.06) : (isExpanded ? 0.06 : 0.03)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: isExpanded ? 14 : 10, style: .continuous)
                    .stroke(Color.blue.opacity(isExpanded ? 0.25 : 0.1), lineWidth: isExpanded ? 1 : 0.5)
            )
            .padding(.bottom, 6)
        }
    }

    private struct ResponseCard: View {
        @Environment(\.colorScheme) var colorScheme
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
                
                FormattedResponseText(text: response.text, fontSize: fontSize)
                    .lineSpacing(5)
            }
            .padding(16)
            .background(
                ZStack {
                    // 1. Foundation
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.50))
                    
                    // 2. Tint reflection (AI Blue)
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.blue.opacity(colorScheme == .light ? 0.04 : 0.05))
                    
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
                    
                    // Glass border (Subtle AI Tint)
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(
                            Color.blue.opacity(colorScheme == .light ? 0.35 : 0.15),
                            lineWidth: isLatest ? 0.8 : 0.4
                        )
                }
            )
            .shadow(color: Color.black.opacity(isLatest ? 0.08 : 0.04), radius: isLatest ? 8 : 4, x: 0, y: isLatest ? 4 : 2)
            .padding(.bottom, 12)
        }
    }

    /// Extracted into a separate struct so SwiftUI only re-evaluates this body
    /// on each streaming token change — the rest of OverlayView is untouched.
    private var activeResponseBlock: some View {
        StreamingResponseView(
            responseManager: responseManager,
            fontSize: CGFloat(transcriptFontSize) + (isFocusMode ? 8.0 : 0.0)
        )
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
                    .background(
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.brandOrange.opacity(0.12))
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(.ultraThinMaterial)
                        }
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
                        ZStack {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(.ultraThinMaterial)
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(Color.orange.opacity(0.06))
                        }
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(
                                    LinearGradient(colors: [Color.orange.opacity(0.2), Color.clear], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    lineWidth: 0.5
                                )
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
        if sttService.isProlongedSilence && !responseManager.isGenerating && (isLoadingFollowUps || !cachedFollowUps.isEmpty) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: "ear")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.purple)
                    Text(silenceCoachHeading)
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary.opacity(0.9))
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
                            .tint(.purple)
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
                                    .foregroundStyle(.primary.opacity(0.85))
                                    .lineLimit(1)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(
                                        ZStack {
                                            Capsule()
                                                .fill(.thinMaterial)
                                            Capsule()
                                                .fill(Color.primary.opacity(colorScheme == .light ? 0.03 : 0.05))
                                        }
                                    )
                                    .overlay(
                                        ZStack {
                                            // Specular highlight on the top edge
                                            Capsule()
                                                .stroke(
                                                    LinearGradient(
                                                        colors: [
                                                            .white.opacity(colorScheme == .light ? 0.4 : 0.2),
                                                            .clear,
                                                            .purple.opacity(0.2)
                                                        ],
                                                        startPoint: .topLeading,
                                                        endPoint: .bottomTrailing
                                                    ),
                                                    lineWidth: 0.5
                                                )
                                            
                                            // Subtle color border
                                            Capsule()
                                                .strokeBorder(
                                                    Color.purple.opacity(colorScheme == .light ? 0.15 : 0.1),
                                                    lineWidth: 0.4
                                                )
                                        }
                                    )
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
                        .fill(.ultraThinMaterial)
                    
                    // Very faint organic purple tint (almost gray/neutral)
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Color.purple.opacity(colorScheme == .light ? 0.015 : 0.03))
                    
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

                Text(sttService.isListening ? "Speak naturally to generate real-time AI answers" : "Click 'Start Meeting' above to begin transcription")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary.opacity(0.6))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 40)

                if !sttService.isListening {
                    Text("Tip: Use ⌥Space to show/hide this overlay")
                        .font(.system(size: 10, design: .rounded))
                        .foregroundStyle(.secondary.opacity(0.4))
                        .padding(.top, 4)
                }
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
                                    .fill(Color.blue.opacity(0.12))
                                    .frame(width: 18, height: 18)
                                Image(systemName: "square.stack.3d.up.fill")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.blue)
                            }
                            
                            Text("More responses")
                            
                            Text("\(responseManager.selectedAlternativeIndex + 1)/\(responseManager.alternatives.count + 1)")
                                .font(.system(size: 9, weight: .bold, design: .monospaced))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(Color.blue.opacity(0.08)))
                        }
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary.opacity(0.85))
                        .padding(.leading, 4)
                        .padding(.trailing, 6)
                        .padding(.vertical, 4)
                        .background(
                            ZStack {
                                Capsule()
                                    .fill(.ultraThinMaterial)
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
                    .help("View alternative AI responses")
                } else if responseManager.isGeneratingAlternatives {
                    HStack(spacing: 6) {
                        ProgressView()
                            .controlSize(.mini)
                            .scaleEffect(0.55)
                            .tint(.blue)
                        Text("Exploring variants…")
                            .font(.system(size: 9, weight: .bold, design: .rounded))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        ZStack {
                            Capsule().fill(colorScheme == .dark ? Color.black.opacity(0.3) : Color.white.opacity(0.4))
                            Capsule().fill(.ultraThinMaterial)
                        }
                    )
                } else if responseManager.canLoadAlternativesOnDemand {
                    Button {
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                            responseManager.loadAlternativesForCurrentResponse()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.blue)
                            Text("Generate alternates")
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(colorScheme == .light ? Color.blue : .primary.opacity(0.85))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            ZStack {
                                // 1. Foundation
                                Capsule()
                                    .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.50))
                                
                                // 2. Tint reflection
                                Capsule()
                                    .fill(Color.blue.opacity(0.05))
                                
                                // 3. Glass material
                                Capsule()
                                    .fill(.thinMaterial)
                            }
                        )
                        .overlay(
                            ZStack {
                                // Specular Edge
                                Capsule()
                                    .stroke(Color.white.opacity(colorScheme == .light ? 0.25 : 0.10), lineWidth: 0.5)
                                
                                // Tinted Border
                                Capsule()
                                    .strokeBorder(Color.blue.opacity(0.25), lineWidth: 0.4)
                            }
                        )
                    }
                    .buttonStyle(.plain)
                }
            } else if responseManager.isGenerating {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.6)
                        .tint(.blue)
                    Text("Architecting answer…")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.secondary.opacity(0.8))
                }
                Spacer()
            } else if streamingText.isEmpty && hasTranscript {
                HStack(spacing: 4) {
                    Image(systemName: "pause.circle")
                        .font(.system(size: 10))
                        .foregroundStyle(colorScheme == .light ? Color(red: 0.8, green: 0.5, blue: 0) : .orange)
                    Text("Paused (Candidate Speaking)")
                        .font(.system(size: 10))
                        .foregroundStyle(colorScheme == .light ? Color(red: 0.8, green: 0.5, blue: 0).opacity(0.9) : .orange.opacity(0.8))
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
        let textToCopy = !streamingText.isEmpty ? streamingText : (responseManager.currentResponse?.text ?? responseManager.responseHistory.last?.text ?? "")
        
        guard !textToCopy.isEmpty else { return }
        
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(textToCopy, forType: .string)
        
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

        withAnimation(.spring(response: 0.25)) {
            clearConfirm = true
            showUndoToast = true
        }
        ResponseManager.shared.startNewSession()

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

struct TranscriptActionButtonStyle: ButtonStyle {
    let color: Color
    let isHovered: Bool
    let isActive: Bool
    @Environment(\.colorScheme) var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : (isHovered ? 1.05 : 1.0))
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: isHovered)
            .animation(.spring(response: 0.2, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

struct TranscriptActionButton: View {
    let icon: String
    let color: Color
    let tooltip: String
    let isActive: Bool
    let action: () -> Void
    
    @State private var isHovered = false
    @Environment(\.colorScheme) var colorScheme
    
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(isActive ? color.opacity(0.25) : (isHovered ? color.opacity(0.15) : (colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.05))))
                    .frame(width: 28, height: 28)
                
                Image(systemName: icon)
                    .font(.system(size: 12, weight: isActive ? .bold : .medium))
                    .foregroundStyle(isActive ? color : (isHovered ? color : (colorScheme == .dark ? Color.white.opacity(0.7) : Color.black.opacity(0.6))))
            }
        }
        .buttonStyle(TranscriptActionButtonStyle(color: color, isHovered: isHovered, isActive: isActive))
        .help(tooltip)
        .accessibilityLabel(tooltip)
        .onHover { isHovered = $0 }
    }
}

// MARK: - Capture Status Badge

/// Stepper-style badge showing the screen capture pipeline progress.
/// Shows phase dots + icon + label so the user always knows the current step.
struct CaptureStatusBadge: View {
    let status: String
    let isBusy: Bool

    @State private var pulseState = false
    @State private var spinState = 0.0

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
        let activeColor = isBusy ? Color.cyan : Color.green

        HStack(spacing: 8) {
            if currentStep >= 0, currentStep < 3 {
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
                    .foregroundStyle(.green)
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
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: currentStep)
        .onAppear {
            if isBusy {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    pulseState = true
                }
                withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                    spinState = 360
                }
            }
        }
        .onChange(of: isBusy) { _, newlyBusy in
            if newlyBusy {
                withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                    pulseState = true
                }
                withAnimation(.linear(duration: 1.5).repeatForever(autoreverses: false)) {
                    spinState = 360
                }
            } else {
                withAnimation {
                    pulseState = false
                    spinState = 0
                }
            }
        }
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
    @State private var pulsing = false
    
    @Environment(\.colorScheme) var colorScheme
    
    var color: Color {
        let isLight = colorScheme == .light
        switch state {
        case .good: return isLight ? Color(red: 0, green: 0.6, blue: 0.2) : .green
        case .tooFast: return isLight ? Color(red: 0.8, green: 0, blue: 0) : .red
        case .monotone: return isLight ? Color(red: 0, green: 0.3, blue: 0.8) : .blue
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
                .scaleEffect(pulsing ? 1.3 : 1.0)
                .onAppear {
                    withAnimation(.easeInOut(duration: 0.6).repeatForever(autoreverses: true)) {
                        pulsing = true
                    }
                }
            
            Text(label)
                .font(.system(size: 9, weight: .bold, design: .rounded))
                .foregroundStyle(color.opacity(colorScheme == .light ? 1.0 : 0.8))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            ZStack {
                Capsule().fill(.ultraThinMaterial)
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
        .transition(.opacity.combined(with: .scale))
    }
}
