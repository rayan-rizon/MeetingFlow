import SwiftUI
import AppKit

/// Crisp, shadow-free app logo mark for small UI placements (control bar pill,
/// status chips). Loads the tightly-cropped `AppLogoMark.png` (Lanczos-filtered,
/// transparent, centered) and renders with high-quality interpolation.
///
/// Unlike `AuthLogoView`, it adds NO drop shadow — a shadow bleeds orange blur
/// through the thin outline gaps of the logo and reads as muddy at small sizes.
struct AppLogoMarkView: View {
    var size: CGFloat

    var body: some View {
        Group {
            if let img = Self.markImage {
                Image(nsImage: img)
                    .resizable()
                    .interpolation(.high)
                    .antialiased(true)
                    .scaledToFit()
            } else {
                // Fallback to the original symbol if the asset is missing.
                Image(systemName: "waveform.circle.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(
                        LinearGradient(colors: [.yellow, .brandOrange],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
            }
        }
        .frame(width: size, height: size)
        .accessibilityLabel("Meeting Flow")
    }

    /// Loaded once and cached — avoids re-decoding the PNG on every render.
    private static let markImage: NSImage? = {
        if let url = Bundle.safeModule.url(forResource: "AppLogoMark", withExtension: "png") {
            return NSImage(contentsOf: url)
        }
        // Fall back to the full logo if the cropped mark isn't bundled.
        if let url = Bundle.safeModule.url(forResource: "AppLogo", withExtension: "png") {
            return NSImage(contentsOf: url)
        }
        return nil
    }()
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        HStack(spacing: 16) {
            AppLogoMarkView(size: 22)
            AppLogoMarkView(size: 24)
            AppLogoMarkView(size: 48)
        }
    }
}
