import SwiftUI
import AppKit

/// A compact, honest start gate. It explains degraded paths without creating a
/// second settings screen and keeps the final start action explicit.
struct InterviewPreflightView: View {
    @Binding var isPresented: Bool
    @ObservedObject var service: InterviewPreflightService
    let onStart: () -> Void
    @State private var refreshPhase: RefreshPhase = .idle
    @State private var refreshRotation: Double = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header

            VStack(spacing: 0) {
                let checks = service.snapshot.checks
                ForEach(Array(checks.enumerated()), id: \.element.id) { index, check in
                    PreflightCheckRow(check: check, fix: fix(for: check)) {
                        service.refresh()
                    }
                    if index < checks.count - 1 {
                        Divider().opacity(0.14)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 8) {
                Button {
                    refreshFromButton()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: refreshIcon)
                            .font(.system(size: 11, weight: .semibold))
                            .rotationEffect(.degrees(refreshRotation))
                        Text("Refresh")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 26)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.75))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(refreshPhase == .completed ? Color.statusSuccess : Color.primary)
                .disabled(refreshPhase == .refreshing)
                .accessibilityLabel("Refresh")
                .accessibilityValue(refreshAccessibilityValue)
                .accessibilityHint("Rechecks local permissions and current connection state")

                Spacer()

                // Same words as the control bar button that opened this.
                Button {
                    isPresented = false
                    onStart()
                } label: {
                    Text("Start Meeting")
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule().fill(Color.brandOrange))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.75))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.return, modifiers: [])
                .accessibilityLabel("Start Meeting")
                .accessibilityValue(service.snapshot.statusLabel)
                .accessibilityHint("Starts audio capture using the settings shown above")
            }
        }
        .padding(12)
        .frame(width: 288)
        .onAppear {
            service.refresh()
            // Plan and usage may not have loaded yet (first open after launch).
            Task { await SubscriptionService.shared.refreshIfStale(maxAge: 30) }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            service.refresh()
        }
    }

    private func refreshFromButton() {
        guard refreshPhase != .refreshing else { return }
        refreshPhase = .refreshing
        service.refresh()
        withAnimation(.linear(duration: 0.6)) {
            refreshRotation += 360
        }

        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                refreshPhase = .completed
            }

            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                refreshPhase = .idle
                refreshRotation = 0
            }
        }
    }

    private var refreshIcon: String {
        refreshPhase == .completed ? "checkmark.circle.fill" : "arrow.clockwise"
    }

    private var refreshAccessibilityValue: String {
        switch refreshPhase {
        case .idle: return "Ready"
        case .refreshing: return "Refreshing"
        case .completed: return "Updated"
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: overallIcon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(overallColor)
                .frame(width: 24, height: 24)
                .background(overallColor.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 1.5) {
                Text(service.snapshot.statusLabel)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                Text(headerDetail)
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(Color.primary.opacity(0.70))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(service.snapshot.statusLabel)
    }

    /// What the overall state means for the meeting about to start.
    private var headerDetail: String {
        switch service.snapshot.overallState {
        case .ready, .checking: return "A quick local check before the first question."
        case .limited: return "You can start now; the items below may limit help."
        case .needsAttention: return "Fix the items below, or the meeting may not be heard."
        }
    }

    /// A one-click way to resolve a check, shown in its row. "Limited" with no
    /// way forward left the user to guess where the fix lived.
    private func fix(for check: InterviewPreflightCheck) -> PreflightFix? {
        guard check.state != .ready, check.state != .checking else { return nil }
        switch check.id {
        case "microphone" where check.state == .needsAttention:
            return PreflightFix(title: "Open Settings") {
                Self.openPrivacyPane("Privacy_Microphone")
            }
        case "interview-audio":
            // Opens System Settings once macOS has used up its one prompt.
            return PreflightFix(title: SystemAudioStatus.grantButtonTitle == "Open Settings" ? "Open Settings" : "Allow") {
                _ = SystemAudioStatus.requestMissingSpeakerAccess()
            }
        case "ai-response":
            return PreflightFix(title: SupabaseService.shared.isAuthenticated ? "Add Credits" : "Sign In") {
                isPresented = false
                if SupabaseService.shared.isAuthenticated {
                    EventBus.shared.publish(.settingsOpenRequested(tab: SettingsView.SettingsTab.subscription.rawValue))
                } else {
                    (NSApp.delegate as? AppDelegate)?.showSignIn()
                }
            }
        case "shortcuts":
            return PreflightFix(title: "Rebind") {
                isPresented = false
                ShortcutRegistrationCenter.shared.requestRebind()
            }
        default:
            return nil
        }
    }

    private static func openPrivacyPane(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    private var overallIcon: String {
        switch service.snapshot.overallState {
        case .ready, .checking: return "checkmark.circle.fill"
        case .limited: return "exclamationmark.circle.fill"
        case .needsAttention: return "exclamationmark.triangle.fill"
        }
    }

    private var overallColor: Color {
        switch service.snapshot.overallState {
        case .ready: return .statusSuccess
        case .checking: return .secondary
        case .limited: return .statusWarning
        case .needsAttention: return .statusDanger
        }
    }
}

struct PreflightFix {
    let title: String
    let perform: () -> Void
}

private enum RefreshPhase {
    case idle
    case refreshing
    case completed
}

private struct PreflightCheckRow: View {
    let check: InterviewPreflightCheck
    var fix: PreflightFix? = nil
    var afterFix: () -> Void = {}

    /// The status is a fixed-size icon at the trailing edge, so a long detail or a
    /// fix button never squeezes the row: the text column is the only part that
    /// grows, and the button sits under it instead of beside it.
    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: check.icon)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(check.state == .ready ? Color.primary.opacity(0.68) : statusColor)
                .frame(width: 18, height: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(check.title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text(check.detail)
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Color.primary.opacity(0.68))
                    .fixedSize(horizontal: false, vertical: true)
                if let fix {
                    Button(fix.title) {
                        fix.perform()
                        afterFix()
                    }
                    .buttonStyle(.pill)
                    .controlSize(.mini)
                    .padding(.top, 2)
                    .accessibilityHint("Fixes \(check.title.lowercased())")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: statusIcon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(statusColor)
                .frame(width: 18, height: 16)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .background((check.state == .ready || check.state == .checking) ? Color.clear : statusColor.opacity(0.10))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(check.title): \(check.state.label). \(check.detail)")
    }

    private var statusIcon: String {
        switch check.state {
        case .ready: return "checkmark.circle.fill"
        case .checking: return "ellipsis.circle"
        case .limited: return "minus.circle.fill"
        case .needsAttention: return "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch check.state {
        case .ready: return .statusSuccess
        case .checking: return .secondary
        case .limited: return .statusWarning
        case .needsAttention: return .statusDanger
        }
    }
}

#Preview("Interview Preflight") {
    InterviewPreflightView(
        isPresented: .constant(true),
        service: .shared,
        onStart: {}
    )
    .background(.ultraThinMaterial)
}
