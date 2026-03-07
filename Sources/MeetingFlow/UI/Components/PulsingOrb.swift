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
            case .idle:       return .gray
            case .listening:  return Color(hue: 0.36, saturation: 0.75, brightness: 0.85)  // Vibrant green
            case .processing: return Color(hue: 0.60, saturation: 0.70, brightness: 0.95)  // Electric blue
            case .error:      return Color(hue: 0.02, saturation: 0.75, brightness: 0.90)  // Warm red
            case .offline:    return Color(hue: 0.08, saturation: 0.60, brightness: 0.90)  // Amber
            }
        }

        var isAnimating: Bool {
            switch self {
            case .listening, .processing: return true
            default: return false
            }
        }
    }

    @State private var innerScale: CGFloat = 1.0
    @State private var outerScale: CGFloat = 1.0
    @State private var outerOpacity: Double = 0.4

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
        .onChange(of: state.isAnimating) { animating in
            if animating { startBreathing() } else { stopBreathing() }
        }
        .onAppear {
            if state.isAnimating { startBreathing() }
        }
        .animation(.easeInOut(duration: 0.4), value: state.primaryColor)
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
