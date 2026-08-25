import SwiftUI

public struct HistoryDataView: View {
    @State private var isClearingCache = false
    @State private var showWipeConfirm = false
    @State private var cacheCleared = false
    @ObservedObject private var auth = SupabaseService.shared

    public init() {}
    
    public var body: some View {
        Group {
            if !auth.isAuthenticated {
                VStack(spacing: 16) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                    Text("Sign in to view your history and manage data.")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("History & data")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("Browse your meetings, revisit the conversation, and keep useful reports close at hand.")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }

                    SessionHistoryView()
                        .frame(minHeight: 560, idealHeight: 600, maxHeight: 680)

                    ModernSettingsSection("Data management", icon: "internaldrive") {
                        VStack(alignment: .leading, spacing: 16) {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Response cache")
                                        .font(.system(size: 13, weight: .semibold))
                                    Text("Clear cached AI responses to free up space.")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(cacheCleared ? "✓ Cleared" : (isClearingCache ? "Clearing…" : "Clear Cache")) {
                                    clearCache()
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.regular)
                                .disabled(isClearingCache || cacheCleared)
                                .tint(cacheCleared ? .statusSuccess : nil)
                            }

                            Divider().opacity(0.4)

                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Reset everything")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.statusDanger)
                                    Text("Clears all history, cache, and resets all settings.")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Wipe All Data") { showWipeConfirm = true }
                                    .buttonStyle(.bordered)
                                    .controlSize(.regular)
                                    .tint(.statusDanger)
                                    .confirmationDialog("Are you sure?", isPresented: $showWipeConfirm) {
                                        Button("Wipe All Data", role: .destructive) { wipeAllData() }
                                    } message: {
                                        Text("This will clear all cached responses, session history, and reset all settings. This cannot be undone.")
                                    }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Handlers

    private func clearCache() {
        isClearingCache = true
        Task {
            await ResponseCache.shared.clearAll()
            isClearingCache = false
            cacheCleared = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { cacheCleared = false }
        }
    }

    private func wipeAllData() {
        Task {
            await ResponseCache.shared.wipeAllData()
            await SystemPromptCache.shared.invalidate()
            await DeadLetterQueue.shared.clearAll()
            await MainActor.run {
                SessionStore.shared.wipeAllData()
                ProfileManager.shared.wipeAllData()
                LocalWebServer.shared.stop()
            }
            await SupabaseService.shared.signOut()
            KeychainService.deleteAll()
            UserDefaults.standard.removePersistentDomain(forName: AppConfig.bundleIdentifier)
        }
    }
}
