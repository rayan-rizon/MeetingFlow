import SwiftUI

/// Device sync in Settings. One row: what sync is doing (or what it would do),
/// and the one action that matters. The section title already says "Device
/// sync", so the card does not repeat it.
struct BasicSyncStatusView: View {
    var onUpgrade: () -> Void
    @ObservedObject private var sync = BasicSyncService.shared
    @ObservedObject private var subscription = SubscriptionService.shared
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
        }
    }

    // MARK: - Pieces

    private var tile: some View {
        Image(systemName: needsReview ? "exclamationmark.arrow.triangle.2.circlepath" : "icloud")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 36, height: 36)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(tint.opacity(0.14)))
            .accessibilityHidden(true)
    }

    private var tint: Color {
        guard isPaid else { return .brandOrange }
        if needsReview { return .statusWarning }
        return sync.status.hasPrefix("Synced") ? .statusSuccess : .brandOrange
    }

    private var title: String {
        guard isPaid else { return "Take your setup everywhere" }
        if sync.isSyncing { return "Syncing…" }
        return sync.status
    }

    private var subtitle: String {
        isPaid
            ? "Profiles, CV and preferences. Meeting history stays on this device."
            : "Profiles, CV and preferences on Mac, Windows and web. Included with paid plans."
    }

    @ViewBuilder private var actions: some View {
        if isPaid {
            Button { Task { await sync.sync() } } label: {
                Label(sync.isSyncing ? "Syncing…" : "Sync now", systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.pillProminent)
            .disabled(sync.isSyncing)
        } else {
            Button(action: onUpgrade) { Text("Upgrade") }
                .buttonStyle(.pillProminent)
        }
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
