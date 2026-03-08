import SwiftUI

// MARK: - ConfidenceCoachView
//
// A compact overlay widget that shows real-time speech delivery quality.
// Displays a confidence ring + coaching label when the user is speaking.
// Fades out to nothing when delivery is clean (score ≥ 0.88).
//
// Usage: embed in OverlayView header bar next to the metronome indicator.

struct ConfidenceCoachView: View {

    @ObservedObject var analyzer: SpeechConfidenceAnalyzer = .shared

    // Only shown while the user is listening + has something to say.
    var isListening: Bool

    private var ringColor: Color {
        switch analyzer.confidenceScore {
        case .excellent:  return Color(hue: 0.36, saturation: 0.7, brightness: 0.80)  // green
        case .confident:  return Color(hue: 0.10, saturation: 0.75, brightness: 0.90) // amber
        case .needsImprovement: return Color(hue: 0.02, saturation: 0.72, brightness: 0.88) // red-orange
        }
    }

    private var shouldShow: Bool {
        isListening && analyzer.hasEnoughData
    }

    var body: some View {
        Group {
            if shouldShow {
                let currentScore = analyzer.confidenceScore
                let currentTip = analyzer.actionableTip
                
                HStack(spacing: 4) {
                    if let tip = currentTip {
                        Image(systemName: tip.icon)
                            .font(.system(size: 10, weight: .bold))
                        Text(tip.rawValue)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                    } else {
                        Image(systemName: currentScore.icon)
                            .font(.system(size: 10, weight: .bold))
                        Text(currentScore.rawValue)
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(ringColor.opacity(0.9))
                .background(
                    Capsule()
                        .fill(ringColor.opacity(0.12))
                        .overlay(
                            Capsule()
                                .strokeBorder(ringColor.opacity(0.25), lineWidth: 1)
                        )
                )
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
                .animation(.spring(response: 0.35, dampingFraction: 0.82), value: currentScore)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: shouldShow)
    }
}

// MARK: - Preview

#if DEBUG
#Preview {
    HStack(spacing: 10) {
        ConfidenceCoachView(isListening: true)
        Spacer()
    }
    .padding()
    .frame(width: 300)
    .background(.black)
}
#endif
