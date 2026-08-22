import SwiftUI

// MARK: - StreamingResponseView
//
// Isolated sub-view that observes *only* the streaming text and isGenerating state.
// By being a separate struct with its own @ObservedObject, SwiftUI only re-evaluates
// this body on each token — the rest of OverlayView (header, transcript, footer)
// is NOT re-computed, significantly reducing re-renders during streaming.

struct StreamingResponseView: View {
    @Environment(\.colorScheme) var colorScheme
    @ObservedObject var responseManager: ResponseManager
    let fontSize: CGFloat



    private var streamingText: String { responseManager.streamingText }
    private var displayedResponse: AIResponse? { responseManager.displayedResponse }
    private var isVisible: Bool {
        !streamingText.isEmpty || responseManager.isGenerating || displayedResponse != nil
    }

    /// Question text shown in the header — prefer live streaming question, fall back to completed response.
    private var activeQuestionText: String? {
        if let q = responseManager.streamingQuestionText, !q.isEmpty { return q }
        return displayedResponse?.questionText
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Answer content ─────────────────────────────────────────────
            // Note: Question is NOT shown here - it's already visible in the transcript panel
            // This avoids visual duplication and keeps the AI panel focused on the answer
            Group {
                if responseManager.isGenerating && streamingText.isEmpty {
                    // Thinking state — animated sparkle label + pulsing dots
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 5) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.statusInfo)
                            ThinkingLabel()
                        }
                        ThinkingIndicatorView()
                            .padding(.top, 2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                } else if !streamingText.isEmpty {
                    // Render each provider chunk immediately. Artificial client-side
                    // word reveal made completed answers lag behind a live meeting.
                    StreamingTextView(
                        text: streamingText,
                        isStreaming: responseManager.isGenerating,
                        fontSize: fontSize
                    )
                    .lineSpacing(5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .transition(.opacity)
                } else if let response = displayedResponse {
                    FormattedResponseText(text: response.text, fontSize: fontSize)
                        .lineSpacing(5)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: streamingText.isEmpty)
        }
        .padding(.top, 12)
        .background(
            ZStack {
                // 1. Foundation
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.50))
                
                // 2. Tint reflection
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.statusInfo.opacity(colorScheme == .light ? 0.08 : 0.05))
                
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
                        Color.statusInfo.opacity(colorScheme == .light ? 0.35 : 0.15),
                        lineWidth: 0.4
                    )
            }
        )
        .shadow(color: Color.statusInfo.opacity(0.08), radius: 10, x: 0, y: 4)
        .padding(.bottom, 12)
        .opacity(isVisible ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: responseManager.isGenerating)
        .animation(.easeOut(duration: 0.2), value: activeQuestionText != nil)
    }
}

private struct ThinkingIndicatorView: View {
    @State private var animateDots = false

    private let indicatorColor: Color = .statusInfo

    var body: some View {
        HStack(spacing: 7) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(indicatorColor)
                    .frame(width: 8, height: 8)
                    .scaleEffect(animateDots ? 1.0 : 0.65)
                    .opacity(animateDots ? 1.0 : 0.35)
                    .animation(
                        .easeInOut(duration: 0.55)
                            .repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.15),
                        value: animateDots
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            animateDots = true
        }
    }
}

// MARK: - ThinkingLabel

/// Animated label that cycles through thinking phrases for a premium AI feel.
private struct ThinkingLabel: View {
    private let phrases = ["Thinking...", "Generating...", "Composing..."]
    @State private var currentIndex = 0
    @State private var visible = true
    @State private var timer: Timer?

    var body: some View {
        Text(phrases[currentIndex])
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.secondary)
            .opacity(visible ? 1 : 0)
            .animation(.easeInOut(duration: 0.3), value: visible)
            .onAppear {
                timer = Timer.scheduledTimer(withTimeInterval: 1.8, repeats: true) { _ in
                    Task { @MainActor in
                        withAnimation { visible = false }
                        try? await Task.sleep(for: .milliseconds(320))
                        currentIndex = (currentIndex + 1) % phrases.count
                        withAnimation { visible = true }
                    }
                }
                RunLoop.main.add(timer!, forMode: .common)
            }
            .onDisappear {
                timer?.invalidate()
                timer = nil
            }
    }
}
