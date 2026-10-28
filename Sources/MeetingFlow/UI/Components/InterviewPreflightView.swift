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
        VStack(alignment: .leading, spacing: 10) {
            header

            VStack(spacing: 5) {
                ForEach(service.snapshot.checks) { check in
                    PreflightCheckRow(check: check, fix: fix(for: check)) {
                        service.refresh()
                    }
                }
            }

            HStack(spacing: 8) {
                Button {
                    refreshFromButton()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: refreshIcon)
                            .rotationEffect(.degrees(refreshRotation))
                        Text("Refresh")
                    }
                }
                .buttonStyle(.pill)
                .foregroundStyle(refreshPhase == .completed ? Color.statusSuccess : Color.primary)
                .disabled(refreshPhase == .refreshing)
                .accessibilityLabel("Refresh")
                .accessibilityValue(refreshAccessibilityValue)
                .accessibilityHint("Rechecks local permissions and current connection state")

                Spacer()

                // Same words as the control bar button that opened this.
                Button("Start Meeting") {
                    isPresented = false
                    onStart()
                }
                // Was `.borderedProminent` + `.tint`, which let AppKit blend
                // the brand colour with its own material and come out duller
                // than the identical orange on "Parse & Autofill". One style,
                // one fill.
                .buttonStyle(.pillProminent)
                .keyboardShortcut(.return, modifiers: [])
                .accessibilityLabel("Start Meeting")
                .accessibilityValue(service.snapshot.statusLabel)
                .accessibilityHint("Starts audio capture using the settings shown above")
            }
        }
        .padding(16)
        .frame(width: 340)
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
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: overallIcon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(overallColor)
                .frame(width: 26, height: 26)
                .background(overallColor.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(service.snapshot.statusLabel)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text(headerDetail)
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(service.snapshot.statusLabel)
    }

    /// What the overall state means for the meeting about to start.
    private var headerDetail: String {
        switch service.snapshot.overallState {
        case .ready: return "A quick local check before the first question."
        case .limited: return "You can start now; the items below may limit help."
        case .needsAttention: return "Fix the items below, or the meeting may not be heard."
        }
    }

    /// A one-click way to resolve a check, shown in its row. "Limited" with no
    /// way forward left the user to guess where the fix lived.
    private func fix(for check: InterviewPreflightCheck) -> PreflightFix? {
        guard check.state != .ready else { return nil }
        switch check.id {
        case "microphone" where check.state == .needsAttention:
            return PreflightFix(title: "Open Settings") {
                Self.openPrivacyPane("Privacy_Microphone")
            }
        case "interview-audio":
            if UserDefaults.standard.object(forKey: "enableSystemAudio") as? Bool == false {
                return PreflightFix(title: "Turn On") {
                    UserDefaults.standard.set(true, forKey: "enableSystemAudio")
                }
            }
            return PreflightFix(title: "Allow") {
                _ = SystemAudioStatus.requestScreenRecordingPermission()
            }
        case "transcription" where check.state == .needsAttention && check.detail.contains("Speech Recognition"):
            return PreflightFix(title: "Open Settings") {
                Self.openPrivacyPane("Privacy_SpeechRecognition")
            }
        case "ai-response":
            return PreflightFix(title: SupabaseService.shared.isAuthenticated ? "Add Credits" : "Sign In") {
                isPresented = false
                if SupabaseService.shared.isAuthenticated {
                    EventBus.shared.publish(.settingsOpenRequested(tab: SettingsView.SettingsTab.subscription.rawValue))
                } else {
                    (NSApp.delegate as? AppDelegate)?.showAuthGate()
                }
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
        case .ready: return "checkmark.circle.fill"
        case .limited: return "exclamationmark.circle.fill"
        case .needsAttention: return "exclamationmark.triangle.fill"
        }
    }

    private var overallColor: Color {
        switch service.snapshot.overallState {
        case .ready: return .statusSuccess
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

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: check.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(check.title)
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                Text(check.detail)
                    .font(.system(size: 10.5, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            if let fix {
                Button(fix.title) {
                    fix.perform()
                    afterFix()
                }
                .buttonStyle(.pill)
                .controlSize(.small)
                .lineLimit(1)
                .fixedSize()
                .layoutPriority(1)
                .accessibilityHint("Fixes \(check.title.lowercased())")
            }

            HStack(spacing: 4) {
                Image(systemName: statusIcon)
                    .font(.system(size: 10, weight: .bold))
                Text(check.state.label)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(check.title): \(check.state.label). \(check.detail)")
    }

    private var statusIcon: String {
        switch check.state {
        case .ready: return "checkmark.circle.fill"
        case .limited: return "minus.circle.fill"
        case .needsAttention: return "exclamationmark.triangle.fill"
        }
    }

    private var statusColor: Color {
        switch check.state {
        case .ready: return .statusSuccess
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
