import SwiftUI
import AppKit

struct AuthLogoView: View {
    enum Presentation { case icon, mark }
    @Environment(\.colorScheme) private var colorScheme
    var size: CGFloat = 76
    var presentation: Presentation = .icon

    var body: some View {
        Group {
            if let logoImage = selectedImage {
                Image(nsImage: logoImage)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFit()
                    .frame(width: size, height: size)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Meeting Flow")
    }

    private var selectedImage: NSImage? {
        if presentation == .mark { return Self.mark }
        return colorScheme == .dark ? Self.darkIcon : Self.lightIcon
    }

    // Decode once; the environment selects the approved native appearance.
    private static let lightIcon = loadIcon("AppIconLight") ?? loadIcon("AppIcon")
    private static let darkIcon = loadIcon("AppIconDark") ?? loadIcon("AppIcon")
    private static let mark = loadIcon("AppLogoMark") ?? loadIcon("AppLogo")

    private static func loadIcon(_ name: String) -> NSImage? {
        guard let url = Bundle.safeModule.url(forResource: name, withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        AuthLogoView()
    }
}
