import SwiftUI
import AppKit

struct AuthLogoView: View {
    var size: CGFloat = 76

    var body: some View {
        Group {
            if let logoImage = appLogoImage ?? appIconImage {
                Image(nsImage: logoImage)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .shadow(color: Color.brandOrange.opacity(0.34), radius: size * 0.22, x: 0, y: size * 0.08)
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Meeting Flow")
    }

    private var appLogoImage: NSImage? {
        guard let url = Bundle.safeModule.url(forResource: "AppLogo", withExtension: "png") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }

    private var appIconImage: NSImage? {
        guard let url = Bundle.safeModule.url(forResource: "AppIcon", withExtension: "png") else {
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
