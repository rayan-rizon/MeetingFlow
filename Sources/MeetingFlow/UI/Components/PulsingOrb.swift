import SwiftUI

// MARK: - PulsingOrb

/// Multi-ring animated status indicator.
/// Provides visual breathing feedback reflecting the app's current state.
struct PulsingOrb: View {

    let state: OrbState
    var size: CGFloat = 10

    enum OrbState {
        case idle
        case listening
        case processing
        case error
        case offline

        var primaryColor: Color {
            switch self {
            case .idle:       return .gray.opacity(0.8)
            case .listening:  return Color(red: 0.2, green: 0.9, blue: 0.45) // Vibrant Emerald
            case .processing: return Color(red: 0.3, green: 0.5, blue: 1.0)  // Electric AI Blue
            case .error:      return Color(red: 0.95, green: 0.3, blue: 0.3)  // Clear Red — actionable error
            case .offline:    return Color(red: 0.65, green: 0.62, blue: 0.58) // Muted Warm Gray — passive/informational
            }
        }

        var isAnimating: Bool {
            switch self {
            case .listening: return true
            case .processing: return false // Static dot during generation to reduce visual noise
            default: return false
            }
        }

        var accessibilityDescription: String {
            switch self {
            case .idle:       return "Status: Idle"
            case .listening:  return "Status: Listening to audio"
            case .processing: return "Status: Generating AI response"
            case .error:      return "Status: Error occurred"
            case .offline:    return "Status: Offline"
            }
        }
    }

    @State private var innerScale: CGFloat = 1.0
    @State private var outerScale: CGFloat = 1.0
    @State private var outerOpacity: Double = 0.4
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shouldAnimate: Bool {
        state.isAnimating && !reduceMotion
    }

    var body: some View {
        ZStack {
            // Outer breathing ring
            Circle()
                .fill(state.primaryColor.opacity(outerOpacity))
                .frame(width: size * 2.5, height: size * 2.5)
                .scaleEffect(outerScale)

            // Middle ring
            Circle()
                .fill(state.primaryColor.opacity(0.3))
                .frame(width: size * 1.6, height: size * 1.6)
                .scaleEffect(innerScale)

            // Core
            Circle()
                .fill(state.primaryColor)
                .frame(width: size, height: size)
                .shadow(color: state.primaryColor.opacity(0.8), radius: state.isAnimating ? 10 : 3)
                .overlay(
                    Circle()
                        .stroke(.white.opacity(0.25), lineWidth: 0.5)
                )
        }
        .onChange(of: shouldAnimate) { _, animating in
            if animating { startBreathing() } else { stopBreathing() }
        }
        .onAppear {
            if shouldAnimate { startBreathing() }
        }
        .animation(.easeInOut(duration: 0.4), value: state.primaryColor)
        .accessibilityLabel(state.accessibilityDescription)
        .accessibilityAddTraits(shouldAnimate ? .updatesFrequently : [])
    }

    private func startBreathing() {
        withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
            innerScale = 1.15
            outerScale = 1.3
            outerOpacity = 0.15
        }
    }

    private func stopBreathing() {
        withAnimation(.easeOut(duration: 0.5)) {
            innerScale = 1.0
            outerScale = 1.0
            outerOpacity = 0.4
        }
    }
}

#Preview {
    HStack(spacing: 30) {
        VStack { PulsingOrb(state: .idle); Text("Idle").font(.caption) }
        VStack { PulsingOrb(state: .listening); Text("Listening").font(.caption) }
        VStack { PulsingOrb(state: .processing); Text("Processing").font(.caption) }
        VStack { PulsingOrb(state: .error); Text("Error").font(.caption) }
        VStack { PulsingOrb(state: .offline); Text("Offline").font(.caption) }
    }
    .padding(40)
}
