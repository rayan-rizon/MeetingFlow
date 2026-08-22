import SwiftUI

// MARK: - LiquidBackground

/// Organic floating blob background.
/// IMPORTANT: Each blob is drawn in its own `drawLayer` with its own blur filter
/// to prevent the filter from bleeding across the entire canvas.
struct LiquidBackground: View {

    var style: LiquidStyle = .onboarding

    enum LiquidStyle {
        case onboarding
        case overlay
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 24.0)) { timeline in
            Canvas { context, size in
                guard size.width.isFinite, size.height.isFinite,
                      size.width > 1, size.height > 1 else { return }
                let t = timeline.date.timeIntervalSinceReferenceDate
                for blob in blobs(for: style, size: size, time: t) {
                    // Each blob gets its own isolated layer with its own filter
                    context.drawLayer { ctx in
                        ctx.addFilter(.blur(radius: blob.blur))
                        let cx = blob.baseX + sin(t * blob.speedX + blob.phaseX) * blob.amp
                        let cy = blob.baseY + cos(t * blob.speedY + blob.phaseY) * blob.amp
                        let r  = blob.radius + sin(t * 0.5) * blob.pulse
                        let rect = CGRect(x: cx - r, y: cy - r * blob.stretch,
                                          width: r * 2, height: r * 2 * blob.stretch)
                        ctx.fill(Path(ellipseIn: rect), with: .color(blob.color))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Blob {
        var baseX, baseY, radius, blur, speedX, speedY, phaseX, phaseY, amp, pulse, stretch: CGFloat
        var color: Color
    }

    private func blobs(for style: LiquidStyle, size: CGSize, time: TimeInterval) -> [Blob] {
        switch style {
        case .onboarding:
            // Warm amber family, anchored on the brand hue (#f6a50d ≈ hue 0.11).
            // These were previously cyan/purple/blue, which read as a different
            // product from every other surface — the app's own brandOrange, the
            // marketing site, and the overlay all sit in this warm range.
            return [
                Blob(baseX: size.width * 0.12, baseY: size.height * 0.12,
                     radius: 80, blur: 50, speedX: 0.22, speedY: 0.18,
                     phaseX: 0, phaseY: 1.2, amp: 18, pulse: 6, stretch: 1.05,
                     color: Color(hue: 0.11, saturation: 0.85, brightness: 0.62).opacity(0.26)),
                Blob(baseX: size.width * 0.90, baseY: size.height * 0.85,
                     radius: 90, blur: 55, speedX: 0.18, speedY: 0.22,
                     phaseX: 2.1, phaseY: 0.7, amp: 16, pulse: 7, stretch: 0.92,
                     color: Color(hue: 0.08, saturation: 0.72, brightness: 0.48).opacity(0.22)),
                Blob(baseX: size.width * 0.50, baseY: size.height * 0.93,
                     radius: 65, blur: 44, speedX: 0.28, speedY: 0.14,
                     phaseX: 3.8, phaseY: 2.9, amp: 20, pulse: 5, stretch: 1.10,
                     color: Color(hue: 0.13, saturation: 0.70, brightness: 0.55).opacity(0.16)),
            ]
        case .overlay:
            return [
                Blob(baseX: size.width * 0.85, baseY: size.height * 0.15,
                     radius: 35, blur: 22, speedX: 0.10, speedY: 0.08,
                     phaseX: 0, phaseY: 0, amp: 8, pulse: 3, stretch: 1.0,
                     color: .statusInfo.opacity(0.06)),
            ]
        }
    }
}

// MARK: - Dot Grid Overlay

struct DotGridOverlay: View {
    var spacing: CGFloat = 24
    var dotSize: CGFloat = 1.2
    var opacity: Double = 0.06

    var body: some View {
        Canvas { context, size in
            guard spacing > 0,
                  size.width.isFinite, size.height.isFinite,
                  size.width >= 0, size.height >= 0 else { return }
            let cols = Int(size.width  / spacing) + 1
            let rows = Int(size.height / spacing) + 1
            for row in 0...rows {
                for col in 0...cols {
                    let rect = CGRect(x: CGFloat(col) * spacing - dotSize / 2,
                                      y: CGFloat(row) * spacing - dotSize / 2,
                                      width: dotSize, height: dotSize)
                    context.fill(Path(ellipseIn: rect), with: .color(.primary.opacity(opacity)))
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
