import AppKit
import Sparkle

/// Sparkle auto-updates for the Developer ID build.
///
/// The updater only starts when the bundle carries both `SUFeedURL` and
/// `SUPublicEDKey`. The release script injects the public key, so `make run`
/// development bundles never check for (or try to install over themselves
/// with) a production update.
@MainActor
final class UpdateService: NSObject, ObservableObject, SPUUpdaterDelegate {
    static let shared = UpdateService()

    private var controller: SPUStandardUpdaterController?

    /// Version string of an update a check has found and not yet installed.
    @Published private(set) var availableVersion: String?
    /// When the last check finished, found something or not.
    @Published private(set) var lastCheckDate: Date?

    var isEnabled: Bool { controller != nil }

    /// Whether Sparkle looks for updates by itself. Always false when updates
    /// are off for this build.
    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            objectWillChange.send()
        }
    }

    func start() {
        guard controller == nil, Self.isConfigured else {
            AppLogger.app.info("Updates: disabled (no feed URL / public key in this build)")
            return
        }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        lastCheckDate = controller?.updater.lastUpdateCheckDate
        if let updater = controller?.updater, updater.automaticallyChecksForUpdates {
            updater.checkForUpdatesInBackground()
        }
    }

    /// Sparkle shows its own progress, "up to date" and install dialogs, so
    /// every entry point (menus, Settings) just calls this.
    @objc func checkForUpdates(_ sender: Any?) {
        guard let controller else {
            presentUnavailable()
            return
        }
        controller.checkForUpdates(sender)
    }

    /// A development bundle has no signing key, so there is nothing to check
    /// against. Say so rather than leaving a menu item that does nothing.
    private func presentUnavailable() {
        let alert = NSAlert()
        alert.messageText = "Updates aren’t available in this build"
        alert.informativeText = "Automatic updates come with the installed release of Meeting Flow. Download the latest version from meetingflowapp.com."
        alert.addButton(withTitle: "Open Download Page")
        alert.addButton(withTitle: "OK")
        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(AppLinks.download)
        }
    }

    nonisolated static var isConfigured: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        let feed = (info["SUFeedURL"] as? String) ?? ""
        let key = (info["SUPublicEDKey"] as? String) ?? ""
        return !feed.isEmpty && !key.isEmpty
    }

    // MARK: - SPUUpdaterDelegate

    nonisolated func updater(_ updater: SPUUpdater, didFindValidUpdate item: SUAppcastItem) {
        let version = item.displayVersionString
        Task { @MainActor in self.availableVersion = version }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in self.availableVersion = nil }
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // "No update" arrives as an error, but it is a check that completed; a
        // network failure is not, and must not read as "checked just now".
        let completed = error == nil || (error as NSError?)?.code == Int(SUError.noUpdateError.rawValue)
        guard completed else { return }
        Task { @MainActor in self.lastCheckDate = Date() }
    }
}
