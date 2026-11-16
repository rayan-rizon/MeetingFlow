import SwiftUI

// MARK: - Entrance stagger

/// Entrance motion for the sign-in form inside setup.
enum AuthMotion {
    /// `cubic-bezier(0.23, 1, 0.32, 1)` — strong ease-out, so each piece is
    /// already moving on the first frame.
    static func entrance(delay: TimeInterval) -> Animation {
        .timingCurve(0.23, 1, 0.32, 1, duration: 0.5).delay(delay)
    }
}

extension View {
    /// Rises a few points and un-blurs into place, offset by `index` so a group
    /// of siblings cascades. Short steps (55ms): a long stagger makes the form
    /// feel slow, and nothing here blocks input while it plays.
    func reveal(_ isVisible: Bool, index: Int, reduceMotion: Bool) -> some View {
        self
            .opacity(isVisible || reduceMotion ? 1 : 0)
            .offset(y: isVisible || reduceMotion ? 0 : 10)
            .blur(radius: isVisible || reduceMotion ? 0 : 4)
            .animation(
                reduceMotion ? nil : AuthMotion.entrance(delay: 0.06 + Double(index) * 0.055),
                value: isVisible
            )
    }
}
