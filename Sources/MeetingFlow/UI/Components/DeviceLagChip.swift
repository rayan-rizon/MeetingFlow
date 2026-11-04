import SwiftUI

/// A small, passive heads-up in the overlay header: live audio has been reaching
/// the app late for a while, so captions and answers may arrive behind the
/// conversation.
///
/// It is deliberately the quietest thing the overlay can say. It takes the
/// header's free space (the content below never shifts), has no button, no
/// sound and no focus, and only exists after `PipelineLagMonitor` has seen about
/// 15 s of sustained lag. The explanation and the way out sit in the tooltip,
/// for the one moment the user looks for them.
struct DeviceLagChip: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let label = "Lagging"
    static let explanation =
        "This Mac is falling behind on live audio, so captions and answers may arrive late. "
        + "Closing heavy apps helps. If it keeps happening, switch to cloud transcription in Settings › Audio & Models."

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "hourglass")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.brandOrange)
            Text(Self.label)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .transition(reduceMotion ? .opacity : .badge)
        .help(Self.explanation)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Device is falling behind on live audio")
        .accessibilityHint(Self.explanation)
    }
}
