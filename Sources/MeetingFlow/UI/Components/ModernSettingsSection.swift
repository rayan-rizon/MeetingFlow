import SwiftUI

extension Color {
    /// Descriptions and captions on settings surfaces. The system `.secondary`
    /// is about 55% and drops to roughly 3:1 on the lifted glass cards, which is
    /// what made the helper text hard to read. This stays above 4.5:1 in both
    /// appearances and still sits clearly below the primary label.
    static let settingsSecondary = Color.primary.opacity(0.74)
}

public struct ModernSettingsSection<Content: View>: View {
    let title: String
    let icon: String?
    let content: Content

    
    public init(_ title: String, icon: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }
    
    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.settingsSecondary)
                }
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
            }

            content
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(SettingsSectionSurface())
        }
    }
}

private struct SettingsSectionSurface: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        if colorScheme == .dark {
            // The system glass lifts the card to mid-grey in dark mode, which
            // washed out every label on it. A darker, nearly opaque surface sits
            // below the window colour's brightness instead, so text keeps its
            // contrast and the fields inside read as raised.
            // A faint top-lit sheen and a brighter upper edge give it the slight
            // liquid-glass look without lifting the surface back to grey.
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            content
                .background {
                    ZStack {
                        shape.fill(Color.black.opacity(0.30))
                        shape.fill(LinearGradient(colors: [Color.white.opacity(0.06), .clear],
                                                  startPoint: .top, endPoint: .init(x: 0.5, y: 0.35)))
                    }
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.05)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75
                    )
                }
        } else if #available(macOS 26.0, *) {
            content.glassEffect(
                .regular.interactive(),
                in: .rect(cornerRadius: 12)
            )
        } else {
            content
                .background(
                    Color.settingsSurface,
                    in: .rect(cornerRadius: 8)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(Color.settingsStroke, lineWidth: 0.5)
                }
        }
    }
}
