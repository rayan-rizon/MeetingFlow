import SwiftUI

struct BasicSyncStatusView: View {
    var onUpgrade: () -> Void
    @ObservedObject private var sync = BasicSyncService.shared
    @ObservedObject private var subscription = SubscriptionService.shared
    private var isPaid: Bool { (subscription.creditStatus?.plan_id ?? subscription.planId) != "free" }

    var body: some View {
        ModernSettingsSection("Device sync", icon: "arrow.triangle.2.circlepath.icloud") {
            VStack(alignment: .leading, spacing: 12) {
                Text(isPaid ? "Your setup, across your devices" : "Take your setup to every device")
                    .font(.system(size: 14, weight: .semibold))
                Text("Keep profiles, CV text, meeting context and shared preferences ready on Mac, Windows and the web.")
                    .font(.system(size: 12)).foregroundStyle(Color.settingsSecondary)
                if isPaid {
                    Text(sync.status).font(.caption).foregroundStyle(Color.settingsSecondary)
                        .accessibilityAddTraits(.updatesFrequently)
                    HStack(spacing: 10) {
                        Button { Task { await sync.sync() } } label: {
                            Label(sync.isSyncing ? "Syncing…" : "Sync now", systemImage: "arrow.triangle.2.circlepath")
                        }.buttonStyle(.pillProminent).disabled(sync.isSyncing)
                        Link("Manage on web", destination: AppLinks.website.appendingPathComponent("dashboard/profiles"))
                            .buttonStyle(.pill)
                    }
                    if !sync.conflictKeys.isEmpty {
                        Text("Review changes to: \(sync.conflictNames.joined(separator: ", "))").font(.caption)
                        HStack {
                            Button("Keep this device’s versions") { Task { await sync.resolveConflicts(useCloud: false) } }
                            Button("Use cloud versions") { Task { await sync.resolveConflicts(useCloud: true) } }
                        }.buttonStyle(.pill).disabled(sync.isSyncing)
                    }
                } else {
                    Button(action: onUpgrade) {
                        Label("Upgrade to sync", systemImage: "icloud")
                    }.buttonStyle(.pillProminent)
                    Text("Included with Starter, Pro and Premium. Your current profiles stay saved on this Mac.")
                        .font(.caption).foregroundStyle(Color.settingsSecondary)
                }
                Text("Meeting history, recordings and device permissions stay local.")
                    .font(.caption).foregroundStyle(Color.settingsSecondary)
            }
        }
    }
}
