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

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let thinkingPhrases = ["Reading the question…", "Drafting your answer…", "Picking the key points…"]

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

    /// Which slot is showing: thinking, answer text, or nothing. Animating on
    /// this (not on the text) animates only the hand-overs between them.
    private var contentPhase: Int {
        if responseManager.isGenerating && streamingText.isEmpty { return 0 }
        return (!streamingText.isEmpty || displayedResponse != nil) ? 1 : 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Answer content ─────────────────────────────────────────────
            // Note: Question is NOT shown here - it's already visible in the transcript panel
            // This avoids visual duplication and keeps the AI panel focused on the answer
            ZStack(alignment: .topLeading) {
                if responseManager.isGenerating && streamingText.isEmpty {
                    // Thinking state: a narrated status line over placeholder
                    // lines in the answer's own font size, so the hand-over to
                    // real words is a cross-blur in place rather than a jump.
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.statusInfo)
                                .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                            ThinkingStatusLine(phrases: Self.thinkingPhrases)
                        }
                        AnswerSkeleton(fontSize: fontSize)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    // Leaves quickly so it never sits under the first words.
                    .transition(.asymmetric(
                        insertion: .crossBlur,
                        removal: .opacity.animation(.easeOut(duration: OverlayMotion.quick))
                    ))
                } else if !streamingText.isEmpty || displayedResponse != nil {
                    // Streamed and finished text share one slot: completing an
                    // answer must not fade it out and back in.
                    Group {
                        if !streamingText.isEmpty {
                            // Render each provider chunk immediately. New words only
                            // resolve in place, they are never held back.
                            StreamingTextView(
                                text: streamingText,
                                isStreaming: responseManager.isGenerating,
                                fontSize: fontSize
                            )
                            .transition(.identity)
                        } else if let response = displayedResponse {
                            FormattedResponseText(text: response.text, fontSize: fontSize)
                                .transition(.identity)
                        }
                    }
                    .lineSpacing(5)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .transition(.crossBlur)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .animation(.easeInOut(duration: OverlayMotion.slow), value: contentPhase)
            // The card follows its content line by line instead of snapping.
            .smoothHeight()
        }
        .padding(.top, 12)
        .background(
            ZStack {
                // The active answer needs a readable adaptive foundation even
                // when the overlay is over a bright desktop or moving meeting UI.
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.regularMaterial)
                
                // Stronger than historical response cards: this is the answer
                // the user is acting on right now.
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(colorScheme == .dark ? Color.black.opacity(0.44) : Color.white.opacity(0.78))
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.statusInfo.opacity(colorScheme == .light ? 0.06 : 0.04))
            }
        )
        .overlay(
            ZStack {
                 // Crisp Specular Edge
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(Color.white.opacity(colorScheme == .light ? 0.34 : 0.12), lineWidth: 0.6)
                
                // Tinted Border
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        Color.statusInfo.opacity(colorScheme == .light ? 0.48 : 0.24),
                        lineWidth: 0.6
                    )
            }
        )
        .shadow(color: Color.statusInfo.opacity(0.08), radius: 10, x: 0, y: 4)
        .padding(.bottom, 12)
        .opacity(isVisible ? 1 : 0)
        .animation(OverlayMotion.surface(), value: isVisible)
    }
}
