import SwiftUI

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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                if let icon = icon {
                    Image(systemName: icon)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                Text(title)
                    .font(.headline)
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
    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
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
