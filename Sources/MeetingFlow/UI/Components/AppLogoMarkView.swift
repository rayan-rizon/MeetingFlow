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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Circle()
                .fill(backplateFill)
                .frame(width: size + 12, height: size + 12)
                .overlay(
                    Circle()
                        .stroke(backplateStroke, lineWidth: 0.8)
                )
                .shadow(
                    color: colorScheme == .light ? Color.black.opacity(0.16) : Color.brandOrange.opacity(0.16),
                    radius: colorScheme == .light ? 2 : 4,
                    x: 0,
                    y: colorScheme == .light ? 1 : 2
                )

            Group {
                if let img = Self.markImage {
                    if colorScheme == .light {
                        Color.brandOrange
                            .mask(
                                Image(nsImage: img)
                                    .resizable()
                                    .interpolation(.high)
                                    .antialiased(true)
                                    .scaledToFit()
                            )
                    } else {
                        Image(nsImage: img)
                            .resizable()
                            .interpolation(.high)
                            .antialiased(true)
                            .scaledToFit()
                    }
                } else {
                    Image(systemName: "waveform.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(
                            colorScheme == .light ? 
                            AnyShapeStyle(Color.brandOrange) : 
                            AnyShapeStyle(LinearGradient(colors: [.yellow, .brandOrange],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
                        )
                }
            }
            .frame(width: size, height: size)
            .shadow(
                color: colorScheme == .light ? Color.black.opacity(0.18) : Color.black.opacity(0.28),
                radius: colorScheme == .light ? 0.8 : 1.5,
                x: 0,
                y: 0.5
            )
        }
        .frame(width: size + 12, height: size + 12)
        .accessibilityLabel("Meeting Flow")
    }

    private var backplateFill: some ShapeStyle {
        if colorScheme == .light {
            return AnyShapeStyle(
                LinearGradient(
                    colors: [
                        Color.white.opacity(0.95),
                        Color.white.opacity(0.65)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
        }

        return AnyShapeStyle(
            LinearGradient(
                colors: [
                    Color.white.opacity(0.10),
                    Color.white.opacity(0.04)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private var backplateStroke: Color {
        colorScheme == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.10)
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
