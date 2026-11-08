import SwiftUI
import AppKit

/// Frosted-glass brand mark for the control bar and status popover.
/// The control bar uses a white glass mark on orange; standalone branding uses orange glass.
struct AppLogoMarkView: View {
    var size: CGFloat
    var showsBackplate = true

    var body: some View {
        ZStack {
            if showsBackplate {
                backplate
                    .frame(width: size + 12, height: size + 12)
            }

            Group {
                if showsBackplate, let img = Self.controlBarMark {
                    Image(nsImage: img)
                        .resizable()
                        .renderingMode(.original)
                        .interpolation(.high)
                        .antialiased(true)
                        .scaledToFit()
                } else if !showsBackplate, let img = Self.brandMark {
                    Image(nsImage: img)
                        .resizable()
                        .renderingMode(.original)
                        .interpolation(.high)
                        .antialiased(true)
                        .scaledToFit()
                } else if let img = Self.embeddedControlBarMark {
                    Image(nsImage: img)
                        .resizable()
                        .renderingMode(.template)
                        .interpolation(.high)
                        .antialiased(true)
                        .scaledToFit()
                        .foregroundStyle(showsBackplate ? markColor : Color.brandOrange)
                } else {
                    Image(systemName: "waveform.circle.fill")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(showsBackplate ? markColor : Color.brandOrange)
                }
            }
            // The trimmed, square asset fits inside the disc with 14% margin per side.
            .frame(
                width: showsBackplate ? (size + 12) * 0.72 : size,
                height: showsBackplate ? (size + 12) * 0.72 : size
            )
        }
        .frame(width: showsBackplate ? size + 12 : size, height: showsBackplate ? size + 12 : size)
        .accessibilityLabel("Meeting Flow")
    }

    /// Same top-lit surface and inset edge treatment as the orange meeting button.
    /// Two fine rims form the rounded glass lip without adding a live blur.
    private var backplate: some View {
        Circle()
            .fill(Color.brandOrange)
            .overlay {
                Circle().fill(
                    LinearGradient(
                        colors: [.white.opacity(0.22), .clear, .black.opacity(0.10)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            }
            .overlay {
                Circle().strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.48), .white.opacity(0.08), .black.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
            }
            .overlay {
                Circle().inset(by: 1.6).strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(0.20), .clear, .white.opacity(0.10)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.45
                )
            }
            .shadow(color: .black.opacity(0.28), radius: 3, x: 0, y: 2)
    }

    private var markColor: Color {
        Color(red: 1, green: 0.98, blue: 0.93)
    }

    /// Loaded once and cached — avoids re-decoding the PNG on every render.
    ///
    /// The compiled-in copy comes first: it cannot be missing. The resource
    /// bundle is only a fallback, and the generic waveform symbol is the last
    /// resort rather than something users can actually see.
    private static let controlBarMark = loadImage("FrostedControlBarLogo")
    private static let brandMark = loadImage("AppLogoMark")
    private static let embeddedControlBarMark: NSImage? = {
        if let data = AppLogoMarkData.data, let image = NSImage(data: data) {
            return image
        }
        return nil
    }()

    private static func loadImage(_ name: String) -> NSImage? {
        guard let url = Bundle.safeModule.url(forResource: name, withExtension: "png") else { return nil }
        return NSImage(contentsOf: url)
    }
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
