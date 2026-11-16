import SwiftUI

/// A premium, actionable banner for displaying pervasive errors or warnings at the top of the Unified interface.
struct WarningBannerView: View {
    let message: String
    let isError: Bool
    var settingsTab: String = "Audio & Models"
    /// Overrides the default "Settings" button. Some failures — a missing
    /// Screen Recording grant, for one — cannot be resolved anywhere inside the
    /// app, so sending the user to the app's own settings is a dead end.
    var showsAction: Bool = true
    /// SF Symbol for a notice that is neither a warning nor an error, such as
    /// a calendar reminder. Defaults to the warning triangle.
    var icon: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil
    /// When true, `UnifiedView` already wraps this banner in its own floating
    /// glass card, so it omits the inner rounded border and outer insets.
    var isStandaloneCard: Bool = false
    /// A dismissible notice clears itself after this long; it is not a place
    /// the user has to go and close.
    var autoDismissAfter: TimeInterval = 6

    @State private var isHoveringAction = false
    @State private var isHoveringDismiss = false

    private var accent: Color { isError ? Color.statusDanger : Color.brandOrange }

    var body: some View {
        HStack(spacing: isStandaloneCard ? 8 : 9) {
            // Icon with subtle glow
            ZStack {
                Circle()
                    .fill(accent.opacity(0.16))
                    .frame(width: 22, height: 22)
                
                Image(systemName: icon ?? (isError ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill"))
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
            }
            
            Text(message)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
            
            Spacer(minLength: 8)
            
            // Action Button
            if showsAction {
                Button(action: {
                    if let action {
                        action()
                    } else {
                        EventBus.shared.publish(.settingsOpenRequested(tab: settingsTab))
                    }
                }) {
                    HStack(spacing: 4) {
                        Text(actionTitle ?? "Settings")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .bold))
                    }
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(isHoveringAction ? 0.12 : 0.07))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.primary.opacity(isHoveringAction ? 0.18 : 0.11), lineWidth: 0.5)
                    )
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { isHoveringAction = $0 }
                .animation(.easeOut(duration: 0.12), value: isHoveringAction)
                .accessibilityLabel(actionTitle ?? "Open settings")
                .accessibilityHint(actionTitle == nil ? "Open settings to resolve this issue" : actionTitle!)
                .help(actionTitle == nil ? "Open Settings to resolve this issue" : actionTitle!)
            }

            // Dismiss button
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(isHoveringDismiss ? .primary : .secondary)
                        .frame(width: 22, height: 22)
                        .background(
                            Circle()
                                .fill(Color.primary.opacity(isHoveringDismiss ? 0.10 : 0.0))
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .onHover { isHoveringDismiss = $0 }
                .animation(.easeOut(duration: 0.12), value: isHoveringDismiss)
                .help("Dismiss")
                .accessibilityLabel("Dismiss \(isError ? "error" : "warning")")
            }
        }
        .padding(.horizontal, isStandaloneCard ? 12 : 10)
        .padding(.vertical, isStandaloneCard ? 0 : 6)
        .frame(maxWidth: .infinity, maxHeight: isStandaloneCard ? .infinity : nil)
        .background {
            if isStandaloneCard {
                accent.opacity(0.06)
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(.ultraThinMaterial)
                    
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(accent.opacity(0.05))
                }
            }
        }
        .overlay {
            if !isStandaloneCard {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(accent.opacity(0.15), lineWidth: 0.5)
            }
        }
        .padding(.horizontal, isStandaloneCard ? 0 : 8)
        .padding(.top, isStandaloneCard ? 0 : 6)
        .task(id: message) {
            guard let onDismiss else { return }
            try? await Task.sleep(for: .seconds(autoDismissAfter))
            if !Task.isCancelled { onDismiss() }
        }
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}

enum OverlayBannerKind {
    case none, compact, full
}

/// Brief feedback under the control bar.
struct CompactOverlayNotice: View {
    let message: String
    var details: String?
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "info.circle")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)
                .accessibilityLabel(details ?? message)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss notice")
            .help("Dismiss")
        }
        .padding(.leading, 9)
        .padding(.trailing, 3)
        .frame(height: 26)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.primary.opacity(0.12), lineWidth: 0.5).allowsHitTesting(false))
        .help(details ?? message)
        .frame(maxWidth: .infinity)
        .frame(height: OverlayWindowLayout.compactBannerHeight)
    }
}
