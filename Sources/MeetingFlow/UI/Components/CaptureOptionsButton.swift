import SwiftUI

/// The capture options beside the camera: the same round toolbar button as its
/// neighbours, opening a small popover of the ways to capture.
///
/// It replaced a chevron-and-number pill that was hard to read against the
/// toolbar. The stack count is now an orange badge, and a shot landing in the
/// stack is shown by the badge popping and a ring rippling out of the button —
/// not by a line of status text.
struct CaptureOptionsButton: View {
    @ObservedObject var captureVM: ScreenCaptureViewModel
    @State private var showsOptions = false

    private var count: Int { captureVM.stackCount }

    var body: some View {
        TranscriptActionButton(
            // The stack, always: "···" next to the bar's own "···" read as a
            // second settings menu. The count turns it orange.
            icon: "photo.stack",
            color: count > 0 ? .brandOrange : .secondary,
            tooltip: count > 0
                ? "\(count) screenshot\(count == 1 ? "" : "s") in the stack — \(MeetingShortcut.answerNowLabel) reads them as one"
                : captureVM.canReopen
                    ? "Capture options · \(MeetingShortcut.lastCaptureLabel) shows the last reading"
                    : "Capture options: add to stack (\(MeetingShortcut.selectAreaLabel)), recapture last (\(MeetingShortcut.recaptureLabel))",
            isActive: showsOptions,
            action: { showsOptions.toggle() }
        )
        // The badge is not drawn here. On macOS 26 the toolbar sits in a
        // GlassEffectContainer, which composites the glass over the rest of its
        // content and bounds it to the row — a badge inside it was drawn behind
        // the glass with its top cut off. The button only reports where it is;
        // the toolbar draws the badge above the container (CaptureStackDecorations).
        .anchorPreference(key: CaptureOptionsAnchorKey.self, value: .bounds) { $0 }
        .popover(isPresented: $showsOptions, arrowEdge: .bottom) {
            CaptureOptionsMenu(captureVM: captureVM, dismiss: { showsOptions = false })
                .followsStealthMode()
        }
        .accessibilityLabel(count > 0 ? "Capture options, \(count) in stack" : "Capture options")
    }
}

/// Where the capture options button is, for decorations drawn outside the glass container.
struct CaptureOptionsAnchorKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// Draws the stack badge and its ripple over the capture options button,
    /// above any glass container the button sits in.
    func captureStackDecorations(_ captureVM: ScreenCaptureViewModel) -> some View {
        overlayPreferenceValue(CaptureOptionsAnchorKey.self) { anchor in
            GeometryReader { proxy in
                if let anchor {
                    let rect = proxy[anchor]
                    CaptureStackDecorations(captureVM: captureVM)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                }
            }
            .allowsHitTesting(false)
        }
    }
}

/// The stack count, popping each time it changes, and a ring that ripples out
/// of the button when a shot is added — the micro-animation that replaced the
/// status text.
struct CaptureStackDecorations: View {
    @ObservedObject var captureVM: ScreenCaptureViewModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var count: Int { captureVM.stackCount }

    var body: some View {
        ZStack(alignment: .topTrailing) {
            ripple
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if count > 0 {
                Text("\(count)")
                    .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(count)))
                    .foregroundStyle(.white)
                    .padding(.horizontal, count > 9 ? 3 : 0)
                    .frame(minWidth: 15, minHeight: 15)
                    .background(Capsule().fill(Color.brandOrange))
                    // A hairline, not a ring: just enough edge to lift it off the button.
                    .overlay(Capsule().strokeBorder(colorScheme == .dark ? Color.black.opacity(0.25) : Color.white.opacity(0.9), lineWidth: 0.5))
                    .fixedSize()
                    // The standard notification-badge spot: centred on the circle's
                    // top-right rim, overlapping the button edge, clear of the glyph.
                    .offset(x: 3, y: -3)
                    .phaseAnimator(reduceMotion ? [1.0] : [1.0, 1.35, 1.0], trigger: count) { content, scale in
                        content.scaleEffect(scale)
                    } animation: { scale in
                        scale > 1 ? .spring(response: 0.18, dampingFraction: 0.5) : .spring(response: 0.32, dampingFraction: 0.62)
                    }
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: count > 0)
        .accessibilityHidden(true)
    }

    private var ripple: some View {
        Circle()
            .stroke(Color.brandOrange, lineWidth: 1.5)
            .frame(width: 28, height: 28)
            .phaseAnimator(reduceMotion ? [RipplePhase.idle] : RipplePhase.allCases, trigger: count) { content, phase in
                content
                    .scaleEffect(phase == .fade ? 1.8 : 1.0)
                    .opacity(phase == .burst ? 0.9 : 0)
            } animation: { phase in
                phase == .fade ? .easeOut(duration: 0.55) : .linear(duration: 0.01)
            }
    }

    private enum RipplePhase: CaseIterable { case idle, burst, fade }
}

/// The popover's rows: each names the action and its shortcut.
private struct CaptureOptionsMenu: View {
    @ObservedObject var captureVM: ScreenCaptureViewModel
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if captureVM.canReopen {
                row("Show last reading", icon: "rectangle.on.rectangle", shortcut: MeetingShortcut.lastCaptureLabel, prominent: true) {
                    captureVM.reopenLast()
                }
                Divider().padding(.vertical, 3)
            }
            row("Capture and read", icon: "camera.viewfinder", shortcut: MeetingShortcut.captureLabel) { captureVM.beginCapture() }
            row("Add to stack", icon: "plus.rectangle.on.rectangle", shortcut: MeetingShortcut.selectAreaLabel) { captureVM.beginCapture(stackOnly: true) }
            row("Recapture last", icon: "arrow.clockwise", shortcut: MeetingShortcut.recaptureLabel, enabled: captureVM.canRecapture) {
                captureVM.recaptureLast()
            }
            if captureVM.stackCount > 0 {
                Divider().padding(.vertical, 3)
                row("Read \(captureVM.stackCount) as one", icon: "text.viewfinder", shortcut: MeetingShortcut.answerNowLabel, prominent: true) {
                    captureVM.analyzeStack()
                }
                row("Clear stack", icon: "xmark.circle", shortcut: nil) {
                    AreaCaptureService.shared.clear()
                }
            }
        }
        .padding(6)
        // Narrower than the toolbar's capsule: the button sits at its right
        // edge, and a wider menu hangs off the overlay.
        .frame(width: 200)
    }

    private func row(_ title: String, icon: String, shortcut: String?, enabled: Bool = true, prominent: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            // Let the popover close before the capture overlay takes the screen.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: action)
        } label: {
            CaptureOptionsRowLabel(title: title, icon: icon, shortcut: shortcut, prominent: prominent)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
    }
}

private struct CaptureOptionsRowLabel: View {
    let title: String
    let icon: String
    let shortcut: String?
    let prominent: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(prominent ? Color.brandOrange : .primary)
                .frame(width: 16)
            Text(title)
                .font(.system(size: 12, weight: prominent ? .semibold : .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let shortcut {
                Text(shortcut)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(isHovered ? 0.08 : 0)))
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
    }
}
