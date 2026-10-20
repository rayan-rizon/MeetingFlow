import SwiftUI

/// "A new version is ready" at the foot of the Settings sidebar, with the one
/// action that finishes it. Appears only once an update is downloaded and
/// verified — never while it is still coming down — and sits in Settings, which
/// stealth already hides from screen sharing, not in the overlay.
struct UpdateReadyBanner: View {
    @ObservedObject private var updates = UpdateService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let version = updates.readyVersion {
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(Color.brandOrange)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Update ready")
                            .font(.system(size: 12, weight: .semibold))
                        Text("Version \(version)")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.settingsSecondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 6)
                    Button("Restart") { updates.restartToUpdate() }
                        .buttonStyle(.pillProminent)
                        .controlSize(.small)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .accessibilityElement(children: .contain)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 4)))
            }
        }
        .animation(reduceMotion ? nil : OverlayMotion.surface(0.28), value: updates.readyVersion)
    }
}
