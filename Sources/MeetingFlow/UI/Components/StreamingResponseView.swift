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
    /// An earlier answer the user stepped back to. Shown in the answer's own
    /// slot, so reading it again looks exactly like reading it the first time.
    var browsedResponse: AIResponse? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("highlightKeyLines") private var highlightKeyLines = true

    static let thinkingPhrases = ["Reading the question…", "Drafting your answer…", "Picking the key points…"]

    private var streamingText: String { browsedResponse == nil ? responseManager.streamingText : "" }
    private var displayedResponse: AIResponse? { browsedResponse ?? responseManager.displayedResponse }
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
        if browsedResponse == nil && responseManager.isGenerating && streamingText.isEmpty { return 0 }
        return (!streamingText.isEmpty || displayedResponse != nil) ? 1 : 2
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // ── Answer content ─────────────────────────────────────────────
            // Note: Question is NOT shown here - it's already visible in the transcript panel
            // This avoids visual duplication and keeps the AI panel focused on the answer
            ZStack(alignment: .topLeading) {
                if browsedResponse == nil && responseManager.isGenerating && streamingText.isEmpty {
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
                    // Same left edge as the question line above; the panel
                    // already supplies the side margin.
                    .padding(.horizontal, 4)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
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
                            KeyLineSettle(text: response.text, fontSize: fontSize,
                                          highlightsKeyLines: highlightKeyLines,
                                          settles: browsedResponse == nil && !reduceMotion)
                                .id(response.id)
                                .transition(.identity)
                        }
                    }
                    // Generous leading: read in glances between sentences,
                    // the eye must find its next line without hunting.
                    .lineSpacing(6)
                    // A comfortable measure (~70 characters): a full-width line
                    // makes the eye lose its place on the way back.
                    .frame(maxWidth: 640, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .transition(.crossBlur)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Strong ease-out at 280ms: the first words are what gets read, so
            // they resolve fast and settle; ease-in-out held them faint for 400ms.
            .animation(OverlayMotion.surface(OverlayMotion.fast), value: contentPhase)
            // The card follows its content line by line instead of snapping.
            .smoothHeight()
        }
        .padding(.top, 12)
        // No card of its own: the answer sits on the answer column's surface.
        // A second frosted, outlined box inside the column read as clutter
        // and stacked a second blur on the text.
        .shadow(color: Color.statusInfo.opacity(0.08), radius: 10, x: 0, y: 4)
        .padding(.bottom, 12)
        .opacity(isVisible ? 1 : 0)
        .animation(OverlayMotion.surface(), value: isVisible)
    }
}


/// A finished answer, tinted to show its key lines. The tint used to land in
/// one frame the moment streaming ended, which read as a flicker over text the
/// user was already reading. It eases in: an untinted copy on top fades out.
/// Only colour differs between the two, so nothing moves.
private struct KeyLineSettle: View {
    let text: String
    let fontSize: CGFloat
    let highlightsKeyLines: Bool
    let settles: Bool

    @State private var settled = false

    var body: some View {
        FormattedResponseText(text: text, fontSize: fontSize, highlightsKeyLines: highlightsKeyLines)
            .overlay(alignment: .topLeading) {
                if highlightsKeyLines && settles && !settled {
                    FormattedResponseText(text: text, fontSize: fontSize, highlightsKeyLines: false)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .onAppear {
                guard settles, !settled else { return }
                withAnimation(.easeOut(duration: 0.3).delay(0.15)) { settled = true }
            }
    }
}
