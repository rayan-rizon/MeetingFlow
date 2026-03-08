import SwiftUI

// MARK: - StreamingResponseView
//
// Isolated sub-view that observes *only* the streaming text and isGenerating state.
// By being a separate struct with its own @ObservedObject, SwiftUI only re-evaluates
// this body on each token — the rest of OverlayView (header, transcript, footer)
// is NOT re-computed, significantly reducing re-renders during streaming.

struct StreamingResponseView: View {
    @ObservedObject var responseManager: ResponseManager
    let fontSize: CGFloat

    private var streamingText: String { responseManager.streamingText }

    var body: some View {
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
                StreamingTextView(
                    text: streamingText,
                    isStreaming: responseManager.isGenerating,
                    fontSize: fontSize,
                    weight: .medium
                )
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
}
