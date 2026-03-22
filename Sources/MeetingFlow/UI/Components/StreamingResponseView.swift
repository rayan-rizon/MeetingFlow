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

    @State private var generatingPulse = false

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
            // ── Card header: label + generating status ─────────────────────
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(Color.blue.opacity(0.6))
                Text("AI RESPONSE")
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.55))
                    .tracking(0.6)

                Spacer()

                if responseManager.isGenerating {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(Color.blue)
                            .frame(width: 5, height: 5)
                            .scaleEffect(generatingPulse ? 1.3 : 0.85)
                            .opacity(generatingPulse ? 1.0 : 0.5)
                            .animation(.easeInOut(duration: 0.65).repeatForever(autoreverses: true), value: generatingPulse)
                        Text("Generating")
                            .font(.system(size: 9, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.blue.opacity(0.75))
                    }
                    .onAppear { generatingPulse = true }
                    .onDisappear { generatingPulse = false }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 7)

            // ── Question context ───────────────────────────────────────────
            if let q = activeQuestionText, !q.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Text("Q")
                        .font(.system(size: 9, weight: .black, design: .rounded))
                        .foregroundStyle(.white)
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(Color.blue.opacity(0.65)))
                    Text(q)
                        .font(.system(size: max(10, fontSize - 2), weight: .medium))
                        .foregroundStyle(.primary.opacity(0.65))
                        .italic()
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 9)
                .transition(.opacity)

                // Thin divider between Q and answer
                Rectangle()
                    .fill(Color.blue.opacity(0.13))
                    .frame(height: 1)
                    .padding(.horizontal, 10)
            }

            // ── Answer content ─────────────────────────────────────────────
            Group {
                if !streamingText.isEmpty {
                    StreamingTextView(
                        text: streamingText,
                        isStreaming: responseManager.isGenerating,
                        fontSize: fontSize,
                        weight: .medium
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
                } else if responseManager.isGenerating {
                    VStack(alignment: .leading, spacing: 8) {
                        ShimmerLine(width: 280)
                        ShimmerLine(width: 220)
                        ShimmerLine(width: 250)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: streamingText.isEmpty)

            // ── Status line during generation ────────────────────────────────
            if responseManager.isGenerating && streamingText.isEmpty {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                    Text("Architecting answer...")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary.opacity(0.6))
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
                .transition(.opacity)
            }
        }
        .background(
            ZStack {
                // 1. Foundation
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black.opacity(0.32) : Color.white.opacity(0.50))
                
                // 2. Tint reflection
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.blue.opacity(colorScheme == .light ? 0.08 : 0.05))
                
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
                        Color.blue.opacity(colorScheme == .light ? 0.35 : 0.15),
                        lineWidth: 0.4
                    )
            }
        )
        .shadow(color: Color.blue.opacity(0.08), radius: 10, x: 0, y: 4)
        .padding(.bottom, 12)
        .opacity(isVisible ? 1 : 0)
        .animation(.easeOut(duration: 0.2), value: responseManager.isGenerating)
        .animation(.easeOut(duration: 0.2), value: activeQuestionText != nil)
    }
}
