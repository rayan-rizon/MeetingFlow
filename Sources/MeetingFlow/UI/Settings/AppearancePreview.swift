import AppKit
import SwiftUI

/// "Hold the slider to preview": while the opacity or text-size slider in
/// Settings is held, Settings steps out of the way and a sample overlay shows
/// the result over the real desktop, live as the slider moves.
///
/// The real overlay was used for this first, but outside a meeting it is an
/// empty bar, so there was nothing to judge the opacity or text size on.
@MainActor
final class AppearancePreviewController {
    static let shared = AppearancePreviewController()
    private init() {}

    private var panel: NSPanel?
    private weak var hiddenSettings: NSWindow?

    static let size = NSSize(width: OverlayWindowLayout.defaultWidth, height: 360)

    func begin() {
        if panel == nil { panel = makePanel() }
        guard let panel else { return }
        panel.sharingType = UserDefaults.standard.bool(forKey: "isStealthMode") ? .none : .readOnly
        panel.setFrame(Self.frame(), display: false)

        // Settings fades out; the slider keeps tracking the drag meanwhile.
        if let settings = NSApp.windows.first(where: { $0 is SettingsWindow && $0.isVisible }) {
            hiddenSettings = settings
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; settings.animator().alphaValue = 0 }
        }
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.15; panel.animator().alphaValue = 1 }
    }

    func end() {
        if let panel {
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.15; panel.animator().alphaValue = 0 },
                                                completionHandler: { Task { @MainActor in panel.orderOut(nil) } })
        }
        if let settings = hiddenSettings {
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; settings.animator().alphaValue = 1 }
        }
        hiddenSettings = nil
    }

    /// Where the overlay normally sits: centred near the top of the screen
    /// with the pointer (the Settings slider).
    private static func frame() -> NSRect {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        return NSRect(x: visible.midX - size.width / 2, y: visible.maxY - size.height - 60,
                      width: size.width, height: size.height)
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let host = NSHostingView(rootView: OverlayAppearanceDemo())
        host.frame = NSRect(origin: .zero, size: Self.size)
        panel.contentView = host
        return panel
    }
}

/// A sample overlay drawn with the real surface, reading cards and answer
/// text, at the current opacity and text size.
private struct OverlayAppearanceDemo: View {
    @AppStorage("overlayOpacity") private var overlayOpacity = OverlaySurface.defaultOpacity
    @AppStorage("transcriptFontSize") private var fontSize = OverlaySurface.defaultFontSize
    @Environment(\.colorScheme) private var colorScheme

    private var cardFill: Color {
        colorScheme == .dark
                      ? Color.black.opacity(OverlaySurface.readingSurfaceAlpha(overlayOpacity, colorScheme: colorScheme))
                      : Color.white.opacity(OverlaySurface.readingSurfaceAlpha(overlayOpacity, colorScheme: colorScheme))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "eye")
                    .font(.system(size: 11, weight: .semibold))
                Text("Preview")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .tracking(0.6)
                Spacer()
                Text("\(Int((overlayOpacity * 100).rounded()))% · \(Int(fontSize)) pt")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)

            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 10) {
                    bubble("Speaker", "Tell me about a time you met a tight deadline.", color: .statusInfo, trailing: false)
                    bubble("You", "Sure, let me think about that.", color: .statusSuccess, trailing: true)
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))

                VStack(alignment: .leading, spacing: 8) {
                    Text("AI ANSWER")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    FormattedResponseText(
                        text: "The clearest one is a billing release we had three weeks to ship. I agreed the first version with stakeholders. For example, we moved reporting to a later release so payments could be tested properly.",
                        fontSize: fontSize,
                        highlightsKeyLines: true
                    )
                    .lineSpacing(4)
                    Spacer(minLength: 0)
                }
                .padding(14)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(cardFill))
            }
        }
        .padding(12)
        .frame(width: AppearancePreviewController.size.width, height: AppearancePreviewController.size.height)
        .meetingFlowOverlayGlass(cornerRadius: 22)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func bubble(_ who: String, _ text: String, color: Color, trailing: Bool) -> some View {
        VStack(alignment: trailing ? .trailing : .leading, spacing: 4) {
            Text(who)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
            Text(text)
                .font(.system(size: fontSize, design: .rounded))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(color.opacity(colorScheme == .dark ? 0.16 : 0.11)))
        }
        .frame(maxWidth: .infinity, alignment: trailing ? .trailing : .leading)
    }
}
