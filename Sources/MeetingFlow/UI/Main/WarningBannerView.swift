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

    var body: some View {
        HStack(spacing: 12) {
            // Icon with subtle glow
            ZStack {
                Circle()
                    .fill((isError ? Color.statusDanger : Color.brandOrange).opacity(0.15))
                    .frame(width: 28, height: 28)
                
                Image(systemName: icon ?? (isError ? "exclamationmark.octagon.fill" : "exclamationmark.triangle.fill"))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isError ? Color.statusDanger : Color.brandOrange)
            }
            
            Text(message)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .fixedSize(horizontal: false, vertical: true)
            
            Spacer()
            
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
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.primary.opacity(0.05))
                    )
                    .overlay(
                        Capsule()
                            .stroke(Color.primary.opacity(0.1), lineWidth: 0.5)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(actionTitle ?? "Open settings")
                .accessibilityHint(actionTitle == nil ? "Open settings to resolve this issue" : actionTitle!)
                .help(actionTitle == nil ? "Open Settings to resolve this issue" : actionTitle!)
            }

            // Dismiss button
            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Dismiss")
                .accessibilityLabel("Dismiss \(isError ? "error" : "warning")")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.ultraThinMaterial)
                
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill((isError ? Color.statusDanger : Color.brandOrange).opacity(0.05))
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke((isError ? Color.statusDanger : Color.brandOrange).opacity(0.15), lineWidth: 0.5)
        )
        .padding(.horizontal, 8)
        .padding(.top, 8)
        .transition(.move(edge: .top).combined(with: .opacity))
    }
}
