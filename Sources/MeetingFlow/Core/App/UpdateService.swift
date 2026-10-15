import AppKit
import Sparkle

/// Sparkle auto-updates for the Developer ID build.
///
/// The updater only starts when the bundle carries both `SUFeedURL` and
/// `SUPublicEDKey`. The release script injects the public key, so `make run`
/// development bundles never check for (or try to install over themselves
/// with) a production update.
@MainActor
final class UpdateService: NSObject {
    static let shared = UpdateService()

    private var controller: SPUStandardUpdaterController?

    var isEnabled: Bool { controller != nil }

    func start() {
        guard controller == nil, Self.isConfigured else {
            AppLogger.app.info("Updates: disabled (no feed URL / public key in this build)")
            return
        }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: nil,
            userDriverDelegate: nil
        )
        if let updater = controller?.updater, updater.automaticallyChecksForUpdates {
            updater.checkForUpdatesInBackground()
        }
    }

    @objc func checkForUpdates(_ sender: Any?) {
        controller?.checkForUpdates(sender)
    }

    private static var isConfigured: Bool {
        let info = Bundle.main.infoDictionary ?? [:]
        let feed = (info["SUFeedURL"] as? String) ?? ""
        let key = (info["SUPublicEDKey"] as? String) ?? ""
        return !feed.isEmpty && !key.isEmpty
    }
}
