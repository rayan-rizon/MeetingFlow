import AppKit
import Sparkle

/// Where the in-app updater is, as the UI shows it.
enum UpdateState: Equatable {
    case idle
    case checking
    /// An update was found and is coming down in the background.
    case downloading(version: String)
    /// Downloaded and verified. Installs on the next quit, or now on request.
    case ready(version: String)
    case upToDate
    case failed
}

/// In-app updates for the Developer ID build.
///
/// Sparkle looks every few hours, downloads a new version in the background
/// and stages it, with no dialog and no trip to the website. The app then says
/// so in its own UI (Settings, the menu bar): **Restart to Update** installs it
/// and relaunches, and quitting installs it anyway. A running meeting is never
/// interrupted by a restart.
///
/// The updater only starts when the bundle carries both `SUFeedURL` and
/// `SUPublicEDKey`. The release script injects the public key, so `make run`
/// development bundles never check for (or try to install over themselves
/// with) a production update.
@MainActor
final class UpdateService: NSObject, ObservableObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate, NSMenuItemValidation {
    static let shared = UpdateService()

    private var controller: SPUStandardUpdaterController?
    /// Sparkle's "install now and relaunch" for the staged update.
    private var installNow: (() -> Void)?

    @Published private(set) var state: UpdateState = .idle
    /// When the last check finished, found something or not.
    @Published private(set) var lastCheckDate: Date?

    /// Newest published release, read from the public feeds. Only filled in by
    /// builds that cannot update themselves: Sparkle reports its own result.
    @Published private(set) var latestRelease: AppcastRelease?
    @Published private(set) var isCheckingFeed = false

    var isEnabled: Bool { controller != nil }

    /// A check or download is running.
    var isBusy: Bool {
        switch state {
        case .checking, .downloading: true
        default: isCheckingFeed
        }
    }

    /// Version of the staged update, if one is waiting for a restart.
    var readyVersion: String? {
        if case .ready(let version) = state { return version }
        return nil
    }

    /// Whether Sparkle looks for updates by itself. Always false when updates
    /// are off for this build.
    var automaticallyChecks: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set {
            controller?.updater.automaticallyChecksForUpdates = newValue
            objectWillChange.send()
        }
    }

    /// Updates are not a user choice. Sparkle remembers a switch turned off in an
    /// earlier build, so every launch puts both settings back on.
    static func enforceAutomaticUpdates<Settings: AutomaticUpdateSettings>(on settings: inout Settings) {
        settings.automaticallyChecksForUpdates = true
        settings.automaticallyDownloadsUpdates = true
    }

    func start() {
        guard controller == nil, Self.isConfigured else {
            AppLogger.app.info("Updates: disabled (no feed URL / public key in this build)")
            return
        }
        controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        lastCheckDate = controller?.updater.lastUpdateCheckDate
        if let updater = controller?.updater {
            var settings = updater
            Self.enforceAutomaticUpdates(on: &settings)
            updater.checkForUpdatesInBackground()
        }
    }

    // MARK: - Actions

    /// Menu entry point. A staged update restarts the app; otherwise Sparkle
    /// shows its own progress and "up to date" dialogs, which are in-app too.
    @objc func checkForUpdates(_ sender: Any?) {
        if readyVersion != nil {
            restartToUpdate()
            return
        }
        guard let controller else {
            Task { await checkPublishedFeeds(reportInAlert: true) }
            return
        }
        controller.checkForUpdates(sender)
    }

    /// Settings entry point: the answer appears inline instead of in a dialog.
    func checkNow() {
        if readyVersion != nil { return }
        guard let controller else {
            Task { await checkPublishedFeeds(reportInAlert: false) }
            return
        }
        // Without automatic downloads Sparkle needs its own window to ask.
        guard controller.updater.automaticallyDownloadsUpdates else {
            controller.checkForUpdates(nil)
            return
        }
        state = .checking
        controller.updater.checkForUpdatesInBackground()
    }

    /// Installs the staged update and relaunches. A running meeting is not
    /// cut off: the update then installs when the app next quits.
    func restartToUpdate() {
        guard let installNow else { return }
        if STTService.shared.isListening {
            let alert = NSAlert()
            alert.messageText = "A meeting is running"
            alert.informativeText = "The update will install the next time you quit Meeting Flow."
            alert.addButton(withTitle: "OK")
            alert.runModalWithoutHangTracking()
            return
        }
        AppLogger.app.info("Updates: restarting to install \(self.readyVersion ?? "update", privacy: .public)")
        installNow()
    }

    /// Menu items name the staged update, so the menu bar says it too.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let version = readyVersion {
            menuItem.title = "Restart to Update to \(version)"
        } else {
            menuItem.title = "Check for Updates…"
        }
        return !isBusy || readyVersion != nil
    }

    /// A development bundle has no signing key, so Sparkle cannot install
    /// anything into it. This asks the same public feed Sparkle uses and
    /// reports what is out. It never says "up to date": a development build's
    /// version number says nothing about which release its source matches.
    private func checkPublishedFeeds(reportInAlert: Bool) async {
        guard !isCheckingFeed else { return }
        isCheckingFeed = true
        state = .checking
        defer { isCheckingFeed = false }
        // A check that answers in 100 ms read as a flicker: the label changed
        // and changed back before it could be read. Hold "Checking…" long
        // enough to be seen as the thing that happened.
        let started = ContinuousClock.now
        var message: (title: String, detail: String)
        do {
            let release = try await Self.fetchLatestRelease()
            let remaining = Duration.milliseconds(700) - (ContinuousClock.now - started)
            if remaining > .zero { try? await Task.sleep(for: remaining) }
            latestRelease = release
            lastCheckDate = Date()
            state = .idle
            message = ("Latest release is \(release.version)", "This development build doesn’t update itself. The installed app updates automatically.")
        } catch {
            AppLogger.app.warning("Updates: feed check failed: \(error.localizedDescription, privacy: .public)")
            let remaining = Duration.milliseconds(700) - (ContinuousClock.now - started)
            if remaining > .zero { try? await Task.sleep(for: remaining) }
            state = .failed
            message = ("Couldn’t check for updates", "Check your connection and try again.")
        }
        guard reportInAlert else { return }
        let alert = NSAlert()
        alert.messageText = message.title
        alert.informativeText = message.detail
        alert.addButton(withTitle: "OK")
        alert.runModalWithoutHangTracking()
    }

    // MARK: - Published feeds

    nonisolated static let stableFeedURL = URL(string: "https://www.meetingflowapp.com/appcast.xml")!
    nonisolated static let betaFeedURL = URL(string: "https://www.meetingflowapp.com/appcast-beta.xml")!

    /// A beta install follows the beta feed; everything else, development
    /// builds included, follows stable.
    nonisolated static func feedURLs(forVersion version: String) -> [URL] {
        version.localizedCaseInsensitiveContains("beta") ? [betaFeedURL] : [stableFeedURL]
    }

    nonisolated static func fetchLatestRelease(forVersion version: String = AppDiagnostics.appVersion) async throws -> AppcastRelease {
        var newest: AppcastRelease?
        var firstError: Error?
        for url in feedURLs(forVersion: version) {
            do {
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                request.setValue("application/xml", forHTTPHeaderField: "Accept")
                let (data, response) = try await URLSession.shared.data(for: request)
                guard (response as? HTTPURLResponse)?.statusCode == 200,
                      let release = AppcastRelease.newest(inAppcast: data) else { throw URLError(.badServerResponse) }
                if newest == nil || release.build > newest!.build { newest = release }
            } catch {
                firstError = firstError ?? error
            }
        }
        if let newest { return newest }
        throw firstError ?? URLError(.cannotLoadFromNetwork)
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
        Task { @MainActor in
            // Already staged: a later check finding the same update changes nothing.
            if self.readyVersion == nil { self.state = .downloading(version: version) }
        }
    }

    nonisolated func updaterDidNotFindUpdate(_ updater: SPUUpdater) {
        Task { @MainActor in
            if self.readyVersion == nil { self.state = .upToDate }
        }
    }

    /// The update is downloaded, verified and staged. Returning true keeps
    /// Sparkle's install-on-quit and hands over the block that installs now.
    nonisolated func updater(
        _ updater: SPUUpdater,
        willInstallUpdateOnQuit item: SUAppcastItem,
        immediateInstallationBlock immediateInstallHandler: @escaping () -> Void
    ) -> Bool {
        let version = item.displayVersionString
        let install = InstallBlock(run: immediateInstallHandler)
        Task { @MainActor in
            self.installNow = { install.run() }
            self.state = .ready(version: version)
        }
        return true
    }

    nonisolated func updater(_ updater: SPUUpdater, didFinishUpdateCycleFor updateCheck: SPUUpdateCheck, error: Error?) {
        // "No update" arrives as an error, but it is a check that completed; a
        // network failure is not, and must not read as "checked just now".
        let completed = error == nil || (error as NSError?)?.code == Int(SUError.noUpdateError.rawValue)
        Task { @MainActor in
            if completed {
                self.lastCheckDate = Date()
            } else if self.readyVersion == nil {
                self.state = .failed
            }
            // A cycle that ends mid-download without staging anything was cut short.
            if case .checking = self.state { self.state = .idle }
        }
    }

    // MARK: - SPUStandardUserDriverDelegate

    /// Scheduled updates are shown by the app's own UI, not Sparkle's window.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem,
        andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        false
    }
}

/// Sparkle hands the install block over on the main thread and expects it back
/// on the main thread; the box only carries it across the actor hop.
private struct InstallBlock: @unchecked Sendable {
    let run: () -> Void
}

/// One release in a Sparkle appcast.
struct AppcastRelease: Equatable {
    let version: String
    let build: Int

    /// The entry with the highest `sparkle:version`. The feed lists newest
    /// first today, but the build number is the contract, not the order.
    static func newest(inAppcast data: Data) -> AppcastRelease? {
        let parser = XMLParser(data: data)
        let collector = Collector()
        parser.delegate = collector
        guard parser.parse() else { return nil }
        return collector.releases.max { $0.build < $1.build }
    }

    private final class Collector: NSObject, XMLParserDelegate {
        var releases: [AppcastRelease] = []
        private var inItem = false
        private var element = ""
        private var text = ""
        private var build: Int?
        private var shortVersion: String?
        private var title: String?

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                    qualifiedName: String?, attributes: [String: String] = [:]) {
            if name == "item" { inItem = true; build = nil; shortVersion = nil; title = nil }
            element = name
            text = ""
            // Some feeds carry the version on the enclosure instead.
            if inItem, name == "enclosure" {
                if let value = attributes["sparkle:version"], let number = Int(value) { build = number }
                if let value = attributes["sparkle:shortVersionString"] { shortVersion = value }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            guard inItem else { return }
            let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch name {
            case "sparkle:version": build = Int(value) ?? build
            case "sparkle:shortVersionString": shortVersion = value
            case "title": title = value
            case "item":
                inItem = false
                if let build, let version = shortVersion ?? title, !version.isEmpty {
                    releases.append(AppcastRelease(version: version, build: build))
                }
            default: break
            }
        }
    }
}

/// The two Sparkle switches that make updates automatic.
@MainActor
protocol AutomaticUpdateSettings {
    var automaticallyChecksForUpdates: Bool { get set }
    var automaticallyDownloadsUpdates: Bool { get set }
}

extension SPUUpdater: AutomaticUpdateSettings {}
