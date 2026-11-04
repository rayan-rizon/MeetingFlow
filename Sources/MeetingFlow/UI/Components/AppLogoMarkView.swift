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
            // The line-art runs to the corners of its square (ink reaches 1.31x the
            // half-side), so it must sit inside the backplate with air around it.
            // At `size + 2` the outer strokes landed ~1 pt from the rim and read
            // as cropped; 0.62 of the backplate leaves ~4 pt on the 36 pt bar logo.
            .frame(width: (size + 12) * 0.62, height: (size + 12) * 0.62)
        }
        .frame(width: size + 12, height: size + 12)
        .accessibilityLabel("Meeting Flow")
    }

    private var markColor: Color {
        Color(red: 1, green: 0.98, blue: 0.93)
    }

    /// Loaded once and cached — avoids re-decoding the PNG on every render.
    ///
    /// The compiled-in copy comes first: it cannot be missing. The resource
    /// bundle is only a fallback, and the generic waveform symbol is the last
    /// resort rather than something users can actually see.
    private static let markImage: NSImage? = {
        if let data = AppLogoMarkData.data, let image = NSImage(data: data) {
            return image
        }
        if let url = Bundle.safeModule.url(forResource: "AppLogoMark", withExtension: "png") {
            return NSImage(contentsOf: url)
        }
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
