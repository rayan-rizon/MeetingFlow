import SwiftUI

// MARK: - GlassCard

/// Premium glassmorphism card with layered blur, subtle border, and inner glow.
/// Adapts to light/dark mode automatically via `.ultraThinMaterial`.
struct GlassCard<Content: View>: View {

    let cornerRadius: CGFloat
    let borderOpacity: Double
    @ViewBuilder let content: Content

    init(
        cornerRadius: CGFloat = 16,
        borderOpacity: Double = 0.15,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.cornerRadius = cornerRadius
        self.borderOpacity = borderOpacity
        self.content = content()
    }

    var body: some View {
        content
            .background {
                ZStack {
                    // Base blur
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.thickMaterial)

                    // Inner top highlight
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.adaptiveHighlight, .clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
            }
    }
}

// MARK: - Glass Modifier

extension View {
    /// Apply glassmorphism styling to any view.
    func glassCard(cornerRadius: CGFloat = 16, borderOpacity: Double = 0.15) -> some View {
        self
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.thickMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [.adaptiveHighlight, .clear],
                                startPoint: .top,
                                endPoint: .center
                            )
                        )
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
            }
    }
}

#Preview("Glass Cards") {
    ZStack {
        Color.black
        GlassCard {
            VStack(alignment: .leading, spacing: 8) {
                Text("Meeting Flow")
                    .font(.headline)
                    .foregroundStyle(.white)
                Text("Streaming response here…")
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.7))
            }
            .padding(20)
        }
    }
    .frame(width: 400, height: 200)
}
