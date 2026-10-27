import SwiftUI

/// Device sync in Settings. One row: what sync is doing (or what it would do),
/// and the one action that matters. The section title already says "Device
/// sync", so the card does not repeat it.
struct BasicSyncStatusView: View {
    var onUpgrade: () -> Void
    @ObservedObject private var sync = BasicSyncService.shared
    @ObservedObject private var subscription = SubscriptionService.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false
    /// Holds the "Synced" confirmation for a moment after a run finishes.
    @State private var justSynced = false
    /// The server's effective plan, the same one the account footer shows.
    private var isPaid: Bool { !subscription.isFreePlan }
    private var needsReview: Bool { !sync.conflictKeys.isEmpty }

    var body: some View {
        ModernSettingsSection("Device sync", icon: "arrow.triangle.2.circlepath.icloud") {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    tile
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(2)
                            .accessibilityAddTraits(.updatesFrequently)
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Color.settingsSecondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 12)
                    actions
                }
                if isPaid && needsReview { conflictReview }
            }
            .onChange(of: sync.lastSyncedAt) { _, new in
                guard new != nil else { return }
                justSynced = true
                Task {
                    try? await Task.sleep(for: .seconds(2.2))
                    justSynced = false
                }
            }
        }
    }

    // MARK: - Pieces

    private enum Phase { case syncing, justSynced, failed, review, idle }

    private var phase: Phase {
        if sync.isSyncing { return .syncing }
        if needsReview { return .review }
        if sync.status.hasPrefix("Sync paused") { return .failed }
        if justSynced { return .justSynced }
        return .idle
    }

    private var tile: some View {
        ZStack {
            Image(systemName: tileSymbol)
                .id(tileSymbol)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
        .font(.system(size: 15, weight: .semibold))
        .foregroundStyle(tint)
        .frame(width: 36, height: 36)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.14)))
        .animation(reduceMotion ? nil : .spring(duration: 0.35, bounce: 0.2), value: tileSymbol)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: phase)
        .accessibilityHidden(true)
    }

    private var tileSymbol: String {
        guard isPaid else { return "icloud" }
        switch phase {
        case .syncing: return "arrow.triangle.2.circlepath.icloud"
        case .justSynced, .idle: return "checkmark.icloud"
        case .failed: return "exclamationmark.icloud"
        case .review: return "exclamationmark.arrow.triangle.2.circlepath"
        }
    }

    private var tint: Color {
        guard isPaid else { return .brandOrange }
        switch phase {
        case .syncing: return .brandOrange
        case .justSynced, .idle: return sync.lastSyncedAt == nil ? .brandOrange : .statusSuccess
        case .failed, .review: return .statusWarning
        }
    }

    private var title: String {
        guard isPaid else { return "Take your setup everywhere" }
        switch phase {
        case .syncing: return "Syncing…"
        case .failed: return "Sync paused"
        default: return sync.status
        }
    }

    private var subtitle: String {
        guard isPaid else { return "Profiles, CV and preferences on Mac, Windows and web. Included with paid plans." }
        switch phase {
        case .syncing: return "Updating profiles, CV and preferences."
        case .failed: return "Local changes are safe. Check your connection and retry."
        default: return "Profiles, CV and preferences. Meeting history stays on this device."
        }
    }

    @ViewBuilder private var actions: some View {
        if isPaid {
            syncButton
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: phase)
        } else {
            Button(action: onUpgrade) { Text("Upgrade") }
                .buttonStyle(.pillProminent)
        }
    }

    @ViewBuilder private var syncButton: some View {
        let label = Button { Task { await sync.sync() } } label: { syncLabel }
        switch phase {
        case .idle, .justSynced:
            label.buttonStyle(.pill).disabled(phase == .justSynced)
        default:
            label.buttonStyle(.pillProminent).disabled(phase == .syncing)
        }
    }

    private var syncLabel: some View {
        HStack(spacing: 6) {
            switch phase {
            case .syncing:
                Image(systemName: "arrow.triangle.2.circlepath")
                    .rotationEffect(.degrees(spin ? 360 : 0))
                    .animation(reduceMotion ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: spin)
                    .onAppear { spin = true }
                    .onDisappear { spin = false }
                Text("Syncing…")
            case .justSynced:
                Image(systemName: "checkmark").foregroundStyle(Color.statusSuccess)
                Text("Synced")
            case .failed, .review:
                Image(systemName: "arrow.clockwise")
                Text("Retry")
            case .idle:
                Image(systemName: "arrow.triangle.2.circlepath")
                Text("Sync now")
            }
        }
        .contentTransition(.opacity)
        .id(phase)
        .transition(.opacity)
    }

    private var conflictReview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Different on another device: \(sync.conflictNames.joined(separator: ", "))")
                .font(.caption)
                .foregroundStyle(Color.settingsSecondary)
            HStack(spacing: 8) {
                Button("Keep this device") { Task { await sync.resolveConflicts(useCloud: false) } }
                Button("Use cloud") { Task { await sync.resolveConflicts(useCloud: true) } }
            }
            .buttonStyle(.pill)
            .disabled(sync.isSyncing)
        }
    }
}
