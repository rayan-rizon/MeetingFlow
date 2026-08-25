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
        VStack(alignment: .leading, spacing: 14) {
            header

            ScrollView {
                VStack(spacing: 7) {
                    ForEach(service.snapshot.checks) { check in
                        PreflightCheckRow(check: check)
                    }
                }
            }
            .frame(maxHeight: 290)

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
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(refreshPhase == .completed ? .statusSuccess : .primary)
                .disabled(refreshPhase == .refreshing)
                .accessibilityLabel("Refresh")
                .accessibilityValue(refreshAccessibilityValue)
                .accessibilityHint("Rechecks local permissions and current connection state")

                Spacer()

                Button("Start interview") {
                    isPresented = false
                    onStart()
                }
                .buttonStyle(.borderedProminent)
                .tint(.brandOrange)
                .controlSize(.large)
                .keyboardShortcut(.return, modifiers: [])
                .accessibilityLabel("Start interview")
                .accessibilityValue(service.snapshot.statusLabel)
                .accessibilityHint("Starts audio capture using the settings shown above")
            }
        }
        .padding(18)
        .frame(width: 390)
        .onAppear { service.refresh() }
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
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: overallIcon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(overallColor)
                .frame(width: 30, height: 30)
                .background(overallColor.opacity(0.12), in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                Text(service.snapshot.statusLabel)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                Text("A quick local check before the first question.")
                    .font(.system(size: 11, weight: .regular, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(service.snapshot.statusLabel)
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
        case .limited: return .brandOrange
        case .needsAttention: return .statusDanger
        }
    }
}

private enum RefreshPhase {
    case idle
    case refreshing
    case completed
}

private struct PreflightCheckRow: View {
    let check: InterviewPreflightCheck

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: check.icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 2) {
                Text(check.title)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                Text(check.detail)
                    .font(.system(size: 10, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Image(systemName: statusIcon)
                    .font(.system(size: 10, weight: .bold))
                Text(check.state.label)
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
            }
            .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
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
        case .limited: return .brandOrange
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
