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
    private var displayedResponse: AIResponse? { responseManager.displayedResponse }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !streamingText.isEmpty {
                StreamingTextView(
                    text: streamingText,
                    isStreaming: responseManager.isGenerating,
                    fontSize: fontSize,
                    weight: .medium
                )
                .lineSpacing(5)
                .padding(16)
            } else if let response = displayedResponse {
                VStack(alignment: .leading, spacing: 8) {
                    if let questionText = response.questionText, !questionText.isEmpty {
                        HStack(alignment: .top, spacing: 6) {
                            Text("Q:")
                                .font(.system(size: max(10, fontSize - 2), weight: .bold, design: .rounded))
                                .foregroundStyle(.blue)
                            Text(questionText)
                                .font(.system(size: max(10, fontSize - 2), weight: .medium, design: .default))
                                .foregroundStyle(.primary.opacity(0.8))
                                .italic()
                        }
                        .padding(.bottom, 2)
                    }

                    Text(.init(response.text))
                        .font(.system(size: fontSize, weight: .medium, design: .default))
                        .lineSpacing(5)
                        .foregroundStyle(.primary.opacity(0.95))
                }
                .padding(16)
            } else if responseManager.isGenerating && streamingText.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ShimmerLine(width: 320)
                    ShimmerLine(width: 260)
                    ShimmerLine(width: 290)
                }
                .padding(16)
                .transition(.opacity)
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
        .opacity((!streamingText.isEmpty || responseManager.isGenerating || displayedResponse != nil) ? 1 : 0)
    }
}
