import AppKit
import SwiftUI

public struct HistoryDataView: View {
    @State private var isClearingCache = false
    @State private var showWipeConfirm = false
    @State private var cacheCleared = false
    @State private var showDeleteAccountConfirm = false
    @State private var isDeletingAccount = false
    @State private var deleteAccountError: String?
    @State private var deleteAccountCanContactSupport = false
    @ObservedObject private var store = SessionStore.shared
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
                SettingsPageSections(spacing: 24) {
                    if let message = store.persistenceError {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(message).fixedSize(horizontal: false, vertical: true)
                            Text("Keep Meeting Flow open and retry before signing out.").font(.caption)
                            Button("Retry saving history") { store.retryFailedWrites() }
                        }
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Meetings")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                        Text("Every meeting with its transcript and report. Data controls are at the bottom.")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.secondary)
                    }

                    // Sized to the window rather than a fixed band, so the
                    // list and transcript use the space the user gave them
                    // and the page itself scrolls only to reach Data management.
                    SessionHistoryView()
                        .containerRelativeFrame(.vertical) { height, _ in
                            min(900, max(520, height - 150))
                        }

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
                                .buttonStyle(.pill)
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
                                    .buttonStyle(.pill)
                                    .controlSize(.regular)
                                    .tint(.statusDanger)
                                    .confirmationDialog("Are you sure?", isPresented: $showWipeConfirm) {
                                        Button("Wipe All Data", role: .destructive) { wipeAllData() }
                                    } message: {
                                        Text("This will clear all cached responses, session history, and reset all settings. This cannot be undone.")
                                    }
                            }

                            Divider().opacity(0.4)

                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Delete account")
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundStyle(.statusDanger)
                                    Text("Permanently deletes your account, usage and saved profiles from our servers, then wipes this Mac.")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button(isDeletingAccount ? "Deleting…" : "Delete Account") { showDeleteAccountConfirm = true }
                                    .buttonStyle(.pill)
                                    .controlSize(.regular)
                                    .tint(.statusDanger)
                                    .disabled(isDeletingAccount)
                                    .confirmationDialog("Delete your account?", isPresented: $showDeleteAccountConfirm) {
                                        Button("Delete Account", role: .destructive) { deleteAccount() }
                                    } message: {
                                        Text("Your account and all its data are removed from our servers and this Mac. This cannot be undone.")
                                    }
                                    .alert(
                                        "Account not deleted",
                                        isPresented: Binding(
                                            get: { deleteAccountError != nil },
                                            set: { if !$0 { deleteAccountError = nil } }
                                        )
                                    ) {
                                        if deleteAccountCanContactSupport {
                                            Button("Contact support") {
                                                if let url = URL(string: "https://meetingflow.app/contact") { NSWorkspace.shared.open(url) }
                                            }
                                        }
                                        Button("OK", role: .cancel) {}
                                    } message: {
                                        Text(deleteAccountError ?? "")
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
        Task { await Self.wipeLocalData() }
    }

    private func deleteAccount() {
        isDeletingAccount = true
        Task {
            do {
                try await SupabaseService.shared.deleteAccount()
                // Server side is gone; nothing local may outlive it.
                await Self.wipeLocalData()
            } catch {
                let message = ErrorPresentation.message(for: error, fallback: "Couldn’t confirm account deletion. Check your account before trying again.")
                deleteAccountCanContactSupport = ErrorPresentation.shouldContactSupport(for: error)
                deleteAccountError = deleteAccountCanContactSupport
                    ? message + " If it still cannot be deleted, contact support so we can check the request."
                    : message
            }
            isDeletingAccount = false
        }
    }

    private static func wipeLocalData() async {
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
