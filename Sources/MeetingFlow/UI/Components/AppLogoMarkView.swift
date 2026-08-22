import SwiftUI
import AppKit

/// High-contrast app logo mark for small UI placements (control bar pill,
/// status chips). The solid orange backplate and bright mark stay legible in
/// either appearance.
struct AppLogoMarkView: View {
    var size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.brandOrange)
                .frame(width: size + 12, height: size + 12)
                .overlay(
                    Circle()
                        .stroke(Color.white.opacity(0.32), lineWidth: 0.8)
                )
                .shadow(
                    color: Color.black.opacity(0.28),
                    radius: 3,
                    x: 0,
                    y: 2
                )

            Group {
                if let img = Self.markImage {
                    markColor
                        .mask(
                            Image(nsImage: img)
                                .resizable()
                                .interpolation(.high)
                                .antialiased(true)
                                .scaledToFit()
                        )
                } else {
                    Image(systemName: "waveform.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(markColor)
                }
            }
            .frame(width: size + 2, height: size + 2)
            .shadow(
                color: Color.white.opacity(0.28),
                radius: 1,
                x: 0,
                y: 0.5
            )
        }
        .frame(width: size + 12, height: size + 12)
        .accessibilityLabel("Meeting Flow")
    }

    private var markColor: Color {
        Color(red: 1, green: 0.98, blue: 0.93)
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
