import AppKit
import SwiftUI

/// The Meetings destination: the history list and the open meeting, filling
/// the whole detail area. Data controls live in Settings › Data & Privacy.
public struct HistoryDataView: View {
    @ObservedObject private var store = SessionStore.shared
    @ObservedObject private var auth = SupabaseService.shared

    public init() {}

    public var body: some View {
        if !auth.isAuthenticated {
            VStack(spacing: 16) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.tertiary)
                Text("Sign in to see your meetings.")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Color.settingsSecondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                if let message = store.persistenceError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(Color.statusWarning)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(message).fixedSize(horizontal: false, vertical: true)
                            Text("Keep Meeting Flow open and retry before signing out.")
                                .foregroundStyle(Color.settingsSecondary)
                        }
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        Spacer(minLength: 8)
                        Button("Retry saving") { store.retryFailedWrites() }
                            .buttonStyle(.pill)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color.statusWarning.opacity(0.10))
                    Divider()
                }
                TodayMeetingsStrip()
                SessionHistoryView()
            }
        }
    }
}

/// Cache, reset and account deletion. These used to sit under the meeting
/// list, where a "Delete Account" button was one scroll away from a transcript.
public struct DataPrivacySettingsView: View {
    @State private var isClearingCache = false
    @State private var showWipeConfirm = false
    @State private var cacheCleared = false
    @State private var showDeleteAccountConfirm = false
    @State private var isDeletingAccount = false
    @State private var deleteAccountError: String?
    @State private var deleteAccountCanContactSupport = false
    @ObservedObject private var store = SessionStore.shared

    public init() {}

    public var body: some View {
        SettingsPageSections(spacing: 24) {
            ModernSettingsSection("On this Mac", icon: "internaldrive") {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Saved meetings")
                            .font(.system(size: 13, weight: .semibold))
                        Text("\(store.summaries.count) meeting\(store.summaries.count == 1 ? "" : "s") with transcripts, notes and reports, encrypted on this Mac.")
                            .font(.system(size: 11))
                            .foregroundStyle(Color.settingsSecondary)
                    }
                    Spacer()
                    Button("Open Meetings") {
                        NotificationCenter.default.post(name: .settingsTabChange, object: SettingsView.SettingsTab.historyAndData.rawValue)
                    }
                    .buttonStyle(.pill)
                }
            }

            ModernSettingsSection("Data management", icon: "externaldrive.badge.xmark") {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Response cache")
                                .font(.system(size: 13, weight: .semibold))
                            Text("Clear cached AI responses to free up space.")
                                .font(.system(size: 11))
                                .foregroundStyle(Color.settingsSecondary)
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
                                .foregroundStyle(Color.settingsSecondary)
                        }
                        Spacer()
                        Button("Wipe All Data") { showWipeConfirm = true }
                            .buttonStyle(.pillDestructive)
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
                                .foregroundStyle(Color.settingsSecondary)
                        }
                        Spacer()
                        Button(isDeletingAccount ? "Deleting…" : "Delete Account") { showDeleteAccountConfirm = true }
                            .buttonStyle(.pillDestructive)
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
        await DeadLetterQueue.shared.clearAll()
        await MainActor.run {
            SessionStore.shared.wipeAllData()
            ProfileManager.shared.wipeAllData()
            WritingStyleStore.shared.syncToCurrentAccount()
            WritingStyleStore.shared.clear()
            MeetingSearchService.shared.reset()
            LocalWebServer.shared.stop()
        }
        await SupabaseService.shared.signOut()
        KeychainService.deleteAll()
        UserDefaults.standard.removePersistentDomain(forName: AppConfig.bundleIdentifier)
    }
}
