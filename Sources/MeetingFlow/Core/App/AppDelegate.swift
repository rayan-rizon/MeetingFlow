import AppKit
import AVFoundation
import Combine
import SwiftUI
import Sentry


// MARK: - AppDelegate

/// NSApplicationDelegate coordinating app lifecycle with all services.
/// Handles startup, shutdown, window management, and settings/onboarding presentation.
@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {

    public override init() {
        super.init()
    }

    // MARK: - Properties

    private var audioCaptureService: AudioCaptureService?
    private var systemAudioService: SystemAudioCaptureService?
    private var systemAudioRestartTask: Task<Void, Never>?
    private var systemAudioHealthTask: Task<Void, Never>?
    private var systemAudioRestartAttempt = 0
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var authWindow: NSWindow?
    private var authDismissTask: Task<Void, Never>?
    private var cancellables = Set<AnyCancellable>()
    private var hasLaunchedMainApp = false
    private var lastObservedAuthenticationState: Bool?

    // MARK: - applicationDidFinishLaunching

    public func applicationDidFinishLaunching(_ notification: Notification) {
        NotificationCenter.default.addObserver(self, selector: #selector(fitWindowsToDesktop),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(fitMovedWindow(_:)),
            name: NSWindow.didChangeScreenNotification, object: nil)
        // First, so the Keychain read behind profile and history loading is
        // already in flight when the main thread reaches it below.
        LocalDataProtection.prewarmKey()
        configureSentry()
        UpdateService.shared.start()
        // Starts watching for meeting start so the AI path is warmed up then.
        _ = MeetingWarmupService.shared

        AppLogger.app.info("Meeting Flow starting up…")

        // Register default fallback preferences (persisted user settings override these)
        UserDefaults.standard.register(defaults: [
            "isStealthMode": true,
            "isClickThrough": false,
            "enableSystemAudio": true,
            STTService.transcribeMicrophoneKey: true
        ])
        SettingsResetUtility.migrateLegacySettings()

        // Setup core services first (menu, status bar, events)
        setupMainMenu()
        setupStatusBar()
        subscribeToGlobalEvents()
        NetworkMonitorService.shared.start()
        // The kernel memory-pressure source is created here or not at all. This
        // was never called, so `DispatchSource.makeMemoryPressureSource` was
        // never made: under an OS memory warning nothing trimmed the response
        // cache and nothing released the Whisper model, on a process that holds
        // a ~150MB model plus an audio pipeline.
        MemoryPressureHandler.shared.start()
        // The handler only performs the two cleanups it owns directly. Without
        // this, `.memoryPressureChanged` had no subscribers at all, so the
        // screen-reading cache and speculative prefetching kept their memory —
        // and kept starting new work — through an OS memory warning.
        MemoryPressureResponder.shared.start()

        // Subscribe to auth state changes
        subscribeToAuthState()
        observeSessionRestoreCompletion()
        observeScreenRecordingPermissionGrant()
        observeStealthForDockPresence()

        // Touch the in-meeting assistance service so its subscriptions exist
        // before the first session — it is otherwise lazily created and would
        // miss the events it needs to observe.
        _ = LiveAssistService.shared

        // Prepare the command center, then present onboarding or the control bar.
        self.launchMainApp()

        AppLogger.app.info("Meeting Flow launched")
    }

    // MARK: - applicationShouldTerminate

    /// Every quit path (⌘Q, the menu bar's Quit, a Sparkle relaunch) lands here.
    /// Quitting mid-meeting used to tear the pipeline down without the report,
    /// so a stray click lost the meeting. Ask first, then end it properly.
    public func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard STTService.shared.isListening else { return .terminateNow }
        guard confirmQuitDuringMeeting() else { return .terminateCancel }
        finishMeeting()
        return .terminateNow
    }

    private func confirmQuitDuringMeeting() -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "End the meeting and quit?"
        alert.informativeText = "A meeting is in progress. Quitting ends it and saves what was captured so far."
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "End & Quit")
        // Same stealth rule as every other Meeting Flow window.
        if UserDefaults.standard.bool(forKey: "isStealthMode") {
            alert.window.sharingType = .none
        }
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }

    // MARK: - applicationWillTerminate

    public func applicationWillTerminate(_ notification: Notification) {
        AppLogger.app.info("Meeting Flow shutting down")
        STTService.shared.stopListening()
        audioCaptureService?.stopCapture()
        systemAudioRestartTask?.cancel()
        systemAudioHealthTask?.cancel()
        systemAudioService?.stopCapture()
        LocalWebServer.shared.stop()
        MicrophoneMuteMonitor.shared.stop()
        MemoryPressureResponder.shared.stop()
        MemoryPressureHandler.shared.stop()

        // Let anything holding unsaved state know before the process goes away.
        EventBus.shared.publish(.appWillTerminate)

        // Persistence is asynchronous in both stores — a debounced profile edit
        // sits in a 400ms timer, and session writes sit on a serial queue — so
        // quitting right after ending a meeting or editing a profile dropped the
        // write with the process. Both calls block until the data is on disk.
        // Ordering: profiles first, since flushing them can enqueue a final save.
        ProfileManager.shared.flushPendingSave()
        SessionStore.shared.flushPendingWrites()
    }

    // MARK: - Setup

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "About Meeting Flow", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(UpdateService.checkForUpdates(_:)), keyEquivalent: "")
        updateItem.target = UpdateService.shared
        appMenu.addItem(updateItem)
        let supportItem = NSMenuItem(title: "Help & Support…", action: #selector(showSupport), keyEquivalent: "")
        supportItem.target = self
        appMenu.addItem(supportItem)
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Hide Meeting Flow", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit Meeting Flow", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")

        // Standard Edit menu for shortcuts (Cmd+C, Cmd+V, Cmd+A)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")

        NSApp.mainMenu = mainMenu
    }

    private func configureSentry() {
        let environment = ProcessInfo.processInfo.environment
        #if DEBUG
        let isDevelopmentBuild = true
        let defaultTraceSampleRate = 0.25
        #else
        let isDevelopmentBuild = false
        let defaultTraceSampleRate = 0.05
        #endif

        let sentryDebugEnabled = environment["MEETINGFLOW_SENTRY_DEBUG"] == "1" || isDevelopmentBuild
        let tracesSampleRate = environment["MEETINGFLOW_SENTRY_TRACE_SAMPLE_RATE"]
            .flatMap(Double.init) ?? defaultTraceSampleRate
        let dsn = environment["MEETINGFLOW_SENTRY_DSN"]
            ?? (Bundle.main.object(forInfoDictionaryKey: "SentryDSN") as? String)
        guard let dsn, !dsn.isEmpty else {
            return
        }

        SentrySDK.start { options in
            options.dsn = dsn
            options.debug = sentryDebugEnabled
            options.tracesSampleRate = NSNumber(value: tracesSampleRate)
            options.environment = isDevelopmentBuild ? "development" : "production"
            // Every request already surfaces its failure through our own error
            // handling, with context and the expected-error policy applied. The
            // SDK's automatic capture reported each upstream 5xx (a Supabase
            // gateway 504 on /auth/v1/token) as an issue with no app frames.
            options.enableCaptureFailedRequests = false
        }
    }

    private func setupStatusBar() {
        StatusBarController.shared.setup()
        StatusBarController.shared.updateSessionStats()
    }

    private func setupUnifiedCommandCenter() {
        UnifiedWindowController.shared.setup()
    }

    // MARK: - Auth Gate

    /// Custom window that can become key/main (required for text fields in LSUIElement apps).
    private final class AuthWindow: MinimumSizeWindow {}

    /// Show the full-screen authentication gate.
    ///
    /// No-ops while the onboarding window is open (a user click brings it
    /// forward instead). Onboarding has its own `.auth` step, so on a first
    /// launch both this gate and the onboarding window used to open at once —
    /// two sign-in UIs stacked on top of each other.
    ///
    /// Also no-ops while a stored session is still being restored. `isAuthenticated`
    /// is a `@Published` that starts at `false`, so the auth-state sink fires with
    /// that initial value before `restoreSession()` has made its first network call.
    /// Presenting on it showed a returning, already-signed-in user a full sign-in
    /// window on every cold launch — and, because the gate switches the activation
    /// policy to `.regular` and calls `activate(ignoringOtherApps:)`, stole their
    /// focus while doing it. `isLoading` is exactly "a restore is in flight"; the
    /// gate belongs only on a restore that has finished and failed.
    /// `observeSessionRestoreCompletion()` re-checks once it clears.
    func showAuthGate(initiatedByUser: Bool = true) {
        if !initiatedByUser && UserDefaults.standard.bool(forKey: "onboardingAuthSkipped") {
            AppLogger.app.debug("Auth gate deferred — user skipped sign-in during onboarding")
            return
        }
        if let onboardingWindow {
            // Onboarding is on screen and has its own sign-in step; surface it
            // instead of stacking a second sign-in window on top.
            if initiatedByUser {
                onboardingWindow.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
            }
            AppLogger.app.debug("Auth gate suppressed — onboarding owns sign-in")
            return
        }
        // Onboarding dismissed before finishing: don't pop the gate on our own,
        // but an explicit Sign In click must still open it. Gating this on
        // `onboardingComplete` alone made every Sign In button a silent no-op.
        if !initiatedByUser && !UserDefaults.standard.bool(forKey: "onboardingComplete") {
            AppLogger.app.debug("Auth gate deferred — onboarding not finished")
            return
        }

        guard !SupabaseService.shared.isLoading else {
            AppLogger.app.debug("Auth gate deferred — session restore still in flight")
            return
        }

        guard !SupabaseService.shared.isAuthenticated else {
            AppLogger.app.debug("Auth gate suppressed — already signed in")
            return
        }

        guard authWindow == nil else {
            authWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // Temporarily become a regular app so SwiftUI text fields get full keyboard focus
        NSApp.setActivationPolicy(.regular)

        let hosting = NSHostingController(rootView: AuthGateView())
        // AppKit owns this window's bounds. The default hosting sizing options
        // rewrite contentMinSize from the SwiftUI view after layout, which is
        // how the window could be dragged down to a clipped sliver.
        hosting.sizingOptions = []
        let window = AuthWindow(contentViewController: hosting)
        window.title = "Sign In — Meeting Flow"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        // Standard minimum: the form, hero and footer are never clipped.
        let minimumSize = AuthGateView.minimumContentSize
        window.install(minimumContentSize: minimumSize)
        window.followStealthMode()
        window.setContentSize(NSSize(width: max(minimumSize.width, 500), height: max(minimumSize.height, 720)))
        window.center()
        DesktopWindowLayout.fit(window)

        // 1. Activate the app FIRST (LSUIElement apps don't auto-activate)
        NSApp.activate(ignoringOtherApps: true)

        // 2. Show and focus the window
        window.makeKeyAndOrderFront(nil)
        window.makeKey()

        authWindow = window
        AppLogger.app.info("Auth gate presented — waiting for sign-in")
    }

    /// Whether first-run setup can be skipped because there is nothing left to do.
    nonisolated static func isReturningUser(
        signedIn: Bool,
        microphoneGranted: Bool,
        screenCaptureGranted: Bool
    ) -> Bool {
        signedIn && microphoneGranted && screenCaptureGranted
    }

    /// `isLoading` is true for everyone until the stored session has been read,
    /// so it cannot say who is returning. Decide once the restore has resolved.
    ///
    /// A returning user — signed in, with both permissions already granted — has
    /// nothing left to set up. The wizard only flagged itself done from its last
    /// step, so anyone who dismissed it was walked through it on every launch.
    private func routeFirstRunAfterSessionRestore() {
        SupabaseService.shared.$isLoading
            .filter { !$0 }
            .first()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if Self.isReturningUser(
                    signedIn: SupabaseService.shared.isAuthenticated,
                    microphoneGranted: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
                    screenCaptureGranted: CGPreflightScreenCaptureAccess()
                ) {
                    UserDefaults.standard.set(true, forKey: "onboardingComplete")
                    AppLogger.app.info("Onboarding skipped: signed in with permissions already granted")
                    UnifiedWindowController.shared.show()
                } else {
                    self.showOnboarding()
                }
            }
            .store(in: &cancellables)
    }

    private func launchMainApp() {
        guard !hasLaunchedMainApp else { return }
        hasLaunchedMainApp = true

        // Now set up the main app
        UnifiedWindowController.shared.setup()
        startServicesAsync()
        ResponseManager.shared.setupOnce()

        let onboardingComplete = UserDefaults.standard.bool(forKey: "onboardingComplete")
        AppLogger.app.info("First-run route: onboardingComplete=\(onboardingComplete, privacy: .public)")
        if onboardingComplete {
            UnifiedWindowController.shared.show()
        } else {
            // Keep the floating panel out of the first-run setup flow. The
            // onboarding window close handler reveals it after setup ends.
            routeFirstRunAfterSessionRestore()
        }
        AppLogger.app.info("Meeting Flow main app launched ✓")
    }

    private func subscribeToAuthState() {
        SupabaseService.shared.$isAuthenticated
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isAuth in
                guard let self else { return }
                let previousAuthState = self.lastObservedAuthenticationState
                self.lastObservedAuthenticationState = isAuth
                // Keep menu bar in sync
                StatusBarController.shared.updateAuthMenuItem()

                Task { @MainActor in
                    if isAuth {
                        UserDefaults.standard.removeObject(forKey: "onboardingAuthSkipped")
                        let userID = SupabaseService.shared.currentUser?.id
                        ProfileManager.shared.reload(for: userID)
                        SessionStore.shared.reload(for: userID)
                        await ResponseCache.shared.switchScope(userID: userID)
                        await SubscriptionService.shared.refresh()
                        await BasicSyncService.shared.start(userID: userID)

                        if UserDefaults.standard.bool(forKey: "companionModeEnabled") {
                            LocalWebServer.shared.stop()
                            LocalWebServer.shared.start()
                        }
                    } else {
                        await BasicSyncService.shared.start(userID: nil)
                        SubscriptionService.shared.reset()
                        ProfileManager.shared.reload(for: nil)
                        SessionStore.shared.reload(for: nil)
                        await ResponseCache.shared.switchScope(userID: nil)
                        LocalWebServer.shared.stop()
                        
                        // Stop any active meeting and clear UI state on sign out
                        self.stopAudioPipeline()
                        ResponseManager.shared.startNewSession()
                        NotificationCenter.default.post(name: .hideTranscript, object: nil)
                        
                        // The publisher starts at `false` while an existing session
                        // is restored. Resetting here erased overlay/model preferences
                        // on every launch. Only a real authenticated -> signed-out
                        // transition should clear persistent settings.
                        if Self.shouldResetSettings(
                            previousAuthenticationState: previousAuthState,
                            currentAuthenticationState: isAuth
                        ) {
                            SettingsResetUtility.resetAllSettings()
                            self.settingsWindow?.close()
                            self.onboardingWindow?.close()
                        }
                        
                        // Force back to authentication gate
                        self.showAuthGate(initiatedByUser: false)
                        
                        AppLogger.app.info("AppDelegate: session cleared after sign out")
                    }
                }

                if isAuth {
                    self.dismissAuthGate()
                }
            }
            .store(in: &cancellables)
    }

    /// Present the gate only once a restore attempt has actually finished and
    /// failed. `showAuthGate()` returns early while `isLoading` is true, so
    /// without this the launch-time attempt would be dropped and never retried
    /// for a user whose stored session turns out to be invalid.
    private func observeSessionRestoreCompletion() {
        SupabaseService.shared.$isLoading
            .removeDuplicates()
            .filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                if SupabaseService.shared.isAuthenticated {
                    self.dismissAuthGate()
                } else {
                    self.showAuthGate(initiatedByUser: false)
                }
            }
            .store(in: &cancellables)
    }

    /// Close the sign-in window and drop back to being a background utility.
    /// Called from every path that can end with an authenticated session, so a
    /// gate opened during a slow restore never outlives the restore.
    ///
    /// The window does not vanish: it first shows the signed-in confirmation
    /// (`AuthGateView`) for `confirmationDuration`, then fades out. Without it a
    /// successful sign-in looked like the window crashing — and with stealth on
    /// there is no Dock icon or other sign that it worked.
    private func dismissAuthGate() {
        guard let window = authWindow else {
            refreshDockPresence()
            return
        }
        guard authDismissTask == nil else { return }
        authDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(AuthGateView.confirmationDuration))
            guard let self, !Task.isCancelled else { return }
            self.authDismissTask = nil
            // Signed out again while the confirmation was up: leave the form.
            guard SupabaseService.shared.isAuthenticated, self.authWindow === window else { return }
            await withCheckedContinuation { continuation in
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.2
                    context.timingFunction = OverlayMotion.surfaceTimingFunction
                    window.animator().alphaValue = 0
                }, completionHandler: { continuation.resume() })
            }
            window.close()
            window.alphaValue = 1
            self.authWindow = nil
            self.refreshDockPresence()
        }
    }

    nonisolated static func shouldResetSettings(
        previousAuthenticationState: Bool?,
        currentAuthenticationState: Bool
    ) -> Bool {
        previousAuthenticationState == true && !currentAuthenticationState
    }

    private func subscribeToGlobalEvents() {
        subscribeToSettingsEvents()
        subscribeToSessionEvents()
        subscribeToStatusUpdates()
        subscribeToGlobalErrors()
        // Overlay events are owned by OverlayWindowController. A second subscriber
        // would toggle twice and leave the window hidden.
    }

    private func subscribeToSettingsEvents() {
        EventBus.shared.subscribe(filter: {
            if case .settingsOpenRequested = $0 { return true }
            return false
        }) { [weak self] event in
            if case .settingsOpenRequested(let tab) = event {
                Task { @MainActor in self?.showSettings(tabIdentifier: tab) }
            }
        }
        .store(in: &cancellables)
    }

    private func subscribeToSessionEvents() {
        EventBus.shared.subscribe(filter: {
            if case .newSessionRequested = $0 { return true }
            return false
        }) { _ in
            Task { @MainActor in
                ResponseManager.shared.startNewSession()
            }
        }
        .store(in: &cancellables)
    }

    private func subscribeToStatusUpdates() {
        STTService.shared.$isListening
            .sink { isListening in
                StatusBarController.shared.updateInterviewState(isListening)
        }
        .store(in: &cancellables)

        EventBus.shared.subscribe(filter: {
            if case .responseComplete = $0 { return true }
            return false
        }) { _ in
            Task { @MainActor in
                StatusBarController.shared.updateSessionStats()
            }
        }
        .store(in: &cancellables)

        SubscriptionService.shared.$usageSummary
            .receive(on: DispatchQueue.main)
            .sink { _ in
                StatusBarController.shared.updateSessionStats()
            }
            .store(in: &cancellables)
    }

    private func subscribeToGlobalErrors() {
        EventBus.shared.subscribe(filter: {
            if case .errorOccurred = $0 { return true }
            return false
        }) { [weak self] event in
            if case .errorOccurred(let error) = event {
                // Log only. Every error published here was already reported by
                // the code that raised it (STTService logs before it publishes),
                // so reporting again here opened a second Sentry issue for the
                // same failure — the one wrapped as `transcriptionFailed`.
                AppLogger.app.error("Global Error: \(error.localizedDescription)")
                if case .audioPermissionDenied = error {
                    Task { @MainActor [weak self] in
                        self?.showPermissionAlert()
                    }
                }
            }
        }
        .store(in: &cancellables)
    }

    // MARK: - URL Handling

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleIncomingURL(url)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard url.scheme == "meetingflow" else { return }
        
        AppLogger.app.info("Received meetingflow URL host=\(url.host ?? "unknown", privacy: .public) path=\(url.path, privacy: .public)")
        
        switch url.host {
        case "subscription":
            handleSubscriptionURL(url)
        case "settings":
            let tab = url.path.replacingOccurrences(of: "/", with: "")
            showSettings(tabIdentifier: tab.isEmpty ? nil : tab)
            // The billing portal returns here: a plan change, cancellation or
            // card update made there must show without waiting for a poll.
            Task { @MainActor in await SubscriptionService.shared.refreshIfStale(maxAge: 0) }
        #if DEBUG
        case "debug":
            handleDebugURL(path: url.path, url: url)
        #endif
        default:
            break
        }
    }

    #if DEBUG
    /// Development-only meeting controls (`meetingflow://debug/start` and
    /// `/stop`, `/pause`, `/resume`, `/show`, `/report`), so a live session can be driven from a
    /// script for end-to-end checks. Compiled out of release builds.
    private func handleDebugURL(path: String, url: URL) {
        let stt = STTService.shared
        switch path {
        case "/start" where !stt.isListening && SupabaseService.shared.isAuthenticated:
            Task { @MainActor in _ = await self.startAudioPipeline() }
        case "/stop" where stt.isListening:
            finishMeeting()
        case "/pause":
            stt.pauseListening()
        case "/resume":
            stt.resumeListening()
        case "/show":
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        case "/opacity":
            // `?v=0.2` … `1.0`, as the overlay's opacity slider sets it.
            if let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "v" })?.value.flatMap(Double.init) {
                UserDefaults.standard.set(min(max(value, 0.2), 1.0), forKey: "overlayOpacity")
            }
        case "/preview-appearance":
            // What holding the opacity / text-size slider in Settings does.
            if URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "end" }) != nil {
                AppearancePreviewController.shared.end()
            } else {
                AppearancePreviewController.shared.begin()
            }
        case "/width":
            // `?v=880…1040`, as Settings › Panel Width sets it.
            if let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "v" })?.value.flatMap(Double.init) {
                UserDefaults.standard.set(value, forKey: "overlayWidth")
                NotificationCenter.default.post(name: .overlayWidthSettingChanged, object: nil)
            }
        case "/companion":
            // Starts the phone server and puts its pairing URL on the clipboard,
            // so the phone page can be driven from a browser for end-to-end checks.
            LocalWebServer.shared.start()
            Task { @MainActor in
                for _ in 0..<20 where LocalWebServer.shared.localURL == nil {
                    try? await Task.sleep(for: .milliseconds(150))
                }
                if let url = LocalWebServer.shared.localURL {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
        case "/search":
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value ?? ""
            NotificationCenter.default.post(name: .debugTranscriptSearch, object: query)
        case "/toggle":
            // Same as the Show/Hide Transcript button.
            NotificationCenter.default.post(name: .toggleTranscript, object: nil)
        case "/ask":
            // Injects an interviewer question as if STT had just committed it,
            // for measuring commit → first words without audio capture.
            let question = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value ?? ""
            guard !question.isEmpty else { return }
            let analysis = QuestionClassifier.shared.analyze(question)
            EventBus.shared.publish(.transcriptionFinal(ConversationTurn(
                speaker: .interviewer,
                text: question,
                confidence: 0.95,
                // As live speech is stamped (STTService), so answers follow the spoken language.
                detectedLanguage: SpokenLanguageDetector.detect(
                    question,
                    fallback: WhisperModelResolver.currentLanguageCode()
                ),
                questionCategory: analysis.category,
                utteranceIntent: analysis.intent
            )))
        case "/profile":
            // `?mode=empty` runs with factory settings (optionally `&extra=<notes>`
            // as personal notes), `?mode=restore` returns to the saved profile.
            // In memory only; the saved profiles are never touched.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let manager = ProfileManager.shared
            if items.first(where: { $0.name == "mode" })?.value == "restore" {
                manager.debugOverrideActiveProfile(nil)
            } else {
                var profile = UserProfile(id: manager.activeProfile.id, profileName: "QA empty")
                profile.extraContext = items.first(where: { $0.name == "extra" })?.value ?? ""
                // `&lang=bn`: the Answer Language, to check it against the meeting language.
                if let lang = items.first(where: { $0.name == "lang" })?.value { profile.interviewLanguage = lang }
                manager.debugOverrideActiveProfile(profile)
            }
            AppLogger.app.info("Debug profile: role=\(manager.activeProfile.role, privacy: .public) extra=\(manager.activeProfile.extraContext.count, privacy: .public) chars")
        case "/pin":
            // Toggles the pin on the newest transcript line, as its pin button does.
            let context = ConversationContextManager.shared
            if let newest = context.history.last {
                context.togglePin(newest.id)
            }
        case "/route":
            // Routing only — no answer is generated. Logs "ROUTE <route> <text>".
            let text = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "q" })?.value ?? ""
            guard !text.isEmpty else { return }
            Task { @MainActor in
                let turn = ConversationTurn(speaker: .interviewer, text: text, confidence: 0.95)
                guard let (decision, _) = await ResponseManager.shared.decideRoute(for: turn) else { return }
                AppLogger.app.info("ROUTE \(decision.route.rawValue, privacy: .public) by=\(decision.model, privacy: .public) conf=\(String(format: "%.2f", decision.confidence), privacy: .public) :: \(text, privacy: .public)")
            }
        case "/reply-mode":
            // `?mode=questions|everything|onRequest[&pause=0|1][&seconds=2|3|5]` — sets
            // When to Answer for reply-mode checks; the sandboxed preferences
            // cannot be written from outside the app.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let raw = items.first(where: { $0.name == "mode" })?.value, ReplyMode(rawValue: raw) != nil {
                UserDefaults.standard.set(raw, forKey: ReplyMode.defaultsKey)
            }
            if let pause = items.first(where: { $0.name == "pause" })?.value {
                UserDefaults.standard.set(pause == "1", forKey: ReplyMode.answerAfterPauseKey)
            }
            if let seconds = items.first(where: { $0.name == "seconds" })?.value.flatMap(Double.init) {
                UserDefaults.standard.set(seconds, forKey: ReplyMode.pauseSecondsKey)
            }
            AppLogger.app.info("REPLYMODE mode=\(ReplyMode.current.rawValue, privacy: .public) pause=\(UserDefaults.standard.bool(forKey: ReplyMode.answerAfterPauseKey), privacy: .public) seconds=\(ResponseManager.answerPauseSeconds, privacy: .public)")
        case "/new-session":
            // Clears conversation context, as the control bar's New Session does.
            ResponseManager.shared.startNewSession()
        case "/eval":
            // `?cache=0` answers every question fresh, for prompt evaluations.
            // Debug builds only.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            UserDefaults.standard.set(items.first(where: { $0.name == "cache" })?.value == "0", forKey: "debugSkipResponseCache")
            AppLogger.app.info("EVAL skipCache=\(UserDefaults.standard.bool(forKey: "debugSkipResponseCache"), privacy: .public)")
        case "/answer-now":
            // The ⌥⌘↩ / Answer now path.
            ResponseManager.shared.answerLatestSpeech()
            AppLogger.app.info("ANSWERNOW requested")
        case "/reply-state":
            let manager = ResponseManager.shared
            AppLogger.app.info("REPLYSTATE generating=\(manager.isGenerating, privacy: .public) notice=\(manager.skippedReplyNotice ?? "none", privacy: .public) streamingQ=\(manager.streamingQuestionText ?? "none", privacy: .public)")
        case "/engine":
            // `?mode=cloud_quality&engine=deepgram_flux` — the sandboxed
            // preferences cannot be written from outside the app.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            for key in ["mode", "engine"] {
                guard let value = items.first(where: { $0.name == key })?.value else { continue }
                let defaultsKey = key == "mode" ? "transcriptionRoutingMode" : "transcriptionEngine"
                if value == "default" {
                    UserDefaults.standard.removeObject(forKey: defaultsKey)
                } else {
                    UserDefaults.standard.set(value, forKey: defaultsKey)
                }
            }
            AppLogger.app.info("Debug engine: mode=\(UserDefaults.standard.string(forKey: "transcriptionRoutingMode") ?? "default", privacy: .public) engine=\(UserDefaults.standard.string(forKey: "transcriptionEngine") ?? "default", privacy: .public)")
        case "/answer-model":
            // `?id=anthropic/claude-sonnet-5.5` — what Settings › Answer Model sets;
            // the sandboxed preferences cannot be written from outside the app.
            if let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "id" })?.value, GeminiModel(rawValue: id) != nil {
                UserDefaults.standard.set(id, forKey: "selectedModel")
            }
            let effective = SubscriptionService.shared.selectedAnswerModel
            Task { await AdaptiveModelSelector.shared.setUserPreference(effective) }
            AppLogger.app.info("Debug answer model: selected=\(UserDefaults.standard.string(forKey: "selectedModel") ?? "default", privacy: .public) effective=\(effective.rawValue, privacy: .public) plan=\(SubscriptionService.shared.currentPlan?.id ?? "none", privacy: .public)")
        case "/report":
            // A sample post-meeting report, for checking the report UI.
            MeetingReportService.shared.showSampleReport()
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        case "/seed-capture":
            // `?kind=code|fix|chart|diagram|report&typing=1&note=1` — a sample
            // reading in the capture panel, with no screenshot and no request.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let kind = items.first(where: { $0.name == "kind" })?.value ?? "code"
            ScreenCaptureViewModel.shared.debugSeedSample(
                kind: kind,
                typing: items.first(where: { $0.name == "typing" })?.value == "1",
                withNote: items.first(where: { $0.name == "note" })?.value == "1"
            )
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        case "/capture-scroll":
            let by = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "by" })?.value.flatMap(Int.init) ?? 1
            ScreenCaptureViewModel.shared.scroll(by: by)
        case "/capture-history":
            let by = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "by" })?.value.flatMap(Int.init) ?? -1
            by < 0 ? ScreenCaptureViewModel.shared.showPreviousCapture() : ScreenCaptureViewModel.shared.showNextCapture()
        case "/capture-begin":
            // `?stack=1` opens the overlay in add-to-stack mode: nothing is uploaded.
            let stack = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "stack" })?.value == "1"
            ScreenCaptureViewModel.shared.beginCapture(stackOnly: stack)
        case "/capture-pick":
            let target = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "target" })?.value ?? "cancel"
            ScreenCaptureViewModel.shared.debugPick(target)
        case "/capture-state":
            ScreenCaptureViewModel.shared.debugLogState()
        case "/capture-tab":
            UnifiedWindowController.shared.focusCapturePanel()
        case "/relay-stall":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            DeepgramFluxEngine.debugResumeStall = (items.first { $0.name == "ms" }?.value).flatMap(Double.init).map { $0 / 1000 } ?? 0
            DeepgramFluxEngine.debugRefuseResumes = (items.first { $0.name == "refuse" }?.value).flatMap(Int.init) ?? 0
            AppLogger.app.info("🧪 relay-stall \(DeepgramFluxEngine.debugResumeStall, privacy: .public)s refuse=\(DeepgramFluxEngine.debugRefuseResumes, privacy: .public)")
        case "/seed-answers":
            ResponseManager.shared.seedSampleAnswers()
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        case "/answer-step":
            let by = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "by" })?.value.flatMap(Int.init) ?? -1
            NotificationCenter.default.post(name: .answerBrowseRequested, object: by)
        case "/note":
            UnifiedWindowController.shared.focusAnswerNote()
        case "/fix-question":
            NotificationCenter.default.post(name: .debugBeginQuestionFix, object: nil)
        case "/stealth":
            // Screenshots of the overlay need stealth off; `?on=1` puts it back.
            let on = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "on" })?.value != "0"
            UserDefaults.standard.set(on, forKey: "isStealthMode")
        case "/credits":
            // `?left=40` previews a low balance on the Plans page; `?left=real` restores it.
            let left = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "left" })?.value
            SubscriptionService.shared.debugCreditsLeftOverride = left.flatMap(Double.init)
        case "/seed-history":
            MeetingReportService.shared.seedSampleHistory()
        case "/clear-samples":
            MeetingReportService.shared.clearSampleHistory()
        case "/simulate-failure":
            // `?kind=outage|offline|hidden|capture|clear` — the failure states
            // from the 2026-10-27 error audit, without breaking the network.
            let kind = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "kind" })?.value ?? "clear"
            let manager = ResponseManager.shared
            let stt = STTService.shared
            manager.dismissError()
            stt.warningMessage = nil
            AreaCaptureService.shared.debugSetError(nil)
            SubscriptionService.shared.debugSetAccountUnreachable(false)
            manager.debugSetOnline(true)
            switch kind {
            case "outage":
                SubscriptionService.shared.debugSetAccountUnreachable(true)
                manager.debugPresentFailure(SubscriptionService.shared.outOfCreditsMessage)
            case "offline":
                manager.debugSetOnline(false)
                stt.warningMessage = STTService.offlineWarning
            case "offline-answer":
                manager.debugSetOnline(false)
                manager.debugPresentFailure("You're offline. It retries automatically when you reconnect.")
            case "hidden":
                // The persistent warning that used to cover a failed answer.
                stt.warningMessage = "Speaker capture is off. Microphone text is not attributed to you or the speaker; turn on System Audio for speaker transcripts and AI answers."
                manager.debugPresentFailure(AppError.modelOverloaded.userFacingMessage)
            case "capture":
                manager.debugSetOnline(false)
                AreaCaptureService.shared.debugSetError(manager.imageQuestionBlockReason())
            default:
                break
            }
            AppLogger.app.info("SIMULATE kind=\(kind, privacy: .public) reason=\(manager.debugUserActionBlockReason() ?? "none", privacy: .public) outOfCredits=\(SubscriptionService.shared.outOfCreditsMessage, privacy: .public)")
            UnifiedWindowController.shared.show()
        case "/snapshot":
            // `?window=settings&out=name.png` — the app draws its own window into
            // a PNG in Downloads/MeetingFlow Snapshots (the sandbox allows
            // Downloads), for screenshots when screen capture is unavailable.
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let which = items.first(where: { $0.name == "window" })?.value ?? "settings"
            guard let out = items.first(where: { $0.name == "out" })?.value else { break }
            if which == "auto-top-up" {
                // The row alone, drawn by SwiftUI at 2x on the settings background.
                let renderer = ImageRenderer(content: AutoTopUpSettingRow()
                    .frame(width: 680)
                    .padding(16)
                    .background(Color(nsColor: .windowBackgroundColor))
                    .environment(\.colorScheme, .dark))
                renderer.scale = 2
                if let image = renderer.nsImage, let tiff = image.tiffRepresentation,
                   let rep = NSBitmapImageRep(data: tiff),
                   let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first {
                    let folder = downloads.appendingPathComponent("MeetingFlow Snapshots", isDirectory: true)
                    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: folder.appendingPathComponent((out as NSString).lastPathComponent))
                }
                break
            }
            guard
                  let window = (which == "settings" ? settingsWindow : NSApp.windows.first { $0.isVisible && $0 !== settingsWindow }),
                  let view = window.contentView?.superview ?? window.contentView,
                  let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { break }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first else { break }
            let folder = downloads.appendingPathComponent("MeetingFlow Snapshots", isDirectory: true)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent((out as NSString).lastPathComponent)
            try? rep.representation(using: .png, properties: [:])?.write(to: file)
            AppLogger.app.info("SNAPSHOT window=\(which, privacy: .public)")
        case "/auto-top-up":
            // `?state=off|on|paused|limit|clear` — the auto top-up setting and
            // the strip's wording, without touching the server or a card.
            let state = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "state" })?.value ?? "clear"
            func status(enabled: Bool, paused: String? = nil, used: Int = 1) -> AutoTopUpStatus {
                AutoTopUpStatus(enabled: enabled, pack_id: "plus", paused_reason: paused,
                                used_this_month: used, monthly_limit: 3, threshold_credits: 45)
            }
            switch state {
            case "off": SubscriptionService.shared.debugSetAutoTopUp(status(enabled: false, used: 0))
            case "on": SubscriptionService.shared.debugSetAutoTopUp(status(enabled: true))
            case "paused": SubscriptionService.shared.debugSetAutoTopUp(status(enabled: true, paused: "card_declined"))
            case "limit": SubscriptionService.shared.debugSetAutoTopUp(status(enabled: true, used: 3))
            default: SubscriptionService.shared.debugSetAutoTopUp(nil)
            }
            AppLogger.app.info("AUTO-TOP-UP preview state=\(state, privacy: .public) plan=\(SubscriptionService.shared.planId, privacy: .public)")
        case "/topup":
            // `?stage=low|soon|reserve|ending|stopped|clear` — the meeting
            // top-up strip at each stage, with no meeting or real balance.
            let stage = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "stage" })?.value ?? "clear"
            let perMinute = MeetingCreditEstimate.creditsPerMinute(engine: STTService.shared.currentTranscriptionEngine())
                ?? AppConfig.estimatedMixedCreditsPerMinute
            let subscription = SubscriptionService.shared
            STTService.shared.warningMessage = nil
            switch stage {
            case "low":
                subscription.debugTopUpPreview = .init(creditsLeft: perMinute * 25, reserveCredits: perMinute * 12, outOfCredits: false)
            case "soon":
                subscription.debugTopUpPreview = .init(creditsLeft: perMinute * 7, reserveCredits: perMinute * 12, outOfCredits: false)
            case "reserve":
                subscription.debugTopUpPreview = .init(creditsLeft: 0, reserveCredits: perMinute * 12, outOfCredits: true)
            case "ending":
                subscription.debugTopUpPreview = .init(creditsLeft: 0, reserveCredits: perMinute * 2, outOfCredits: true)
            case "stopped":
                subscription.debugTopUpPreview = .init(creditsLeft: 0, reserveCredits: 0, outOfCredits: true)
                STTService.shared.warningMessage = STTService.creditsStoppedWarning
            default:
                subscription.debugTopUpPreview = nil
            }
            // `&packs=1` opens the pack row, as if Top up was pressed.
            if URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.contains(where: { $0.name == "packs" && $0.value == "1" }) == true {
                subscription.debugTopUpPreview?.showsPacks = true
            }
            AppLogger.app.info("TOPUP stage=\(stage, privacy: .public) packs=\(subscription.creditPacks.count, privacy: .public)")
            UnifiedWindowController.shared.show()
        case "/overlay":
            // Brings the floating panel forward, for screenshots of the banners.
            UnifiedWindowController.shared.show()
        case "/seed-calendar":
            // Sample meetings in memory only; no calendar is read or written.
            // `?kind=tomorrow|empty|loading` shows the other strip states.
            let kind = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "kind" })?.value ?? "today"
            CalendarService.shared.debugSeedSampleMeetings(kind: kind)
        case "/calendar-start":
            let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "id" })?.value ?? "dbg-2"
            CalendarService.shared.debugStartSample(id: id)
        case "/calendar-connect":
            // `?provider=google|microsoft`: starts the real sign-in. Stealth must
            // be off for it to open, so this turns it off; `/stealth?on=1` after.
            let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "provider" })?.value ?? "google"
            if let provider = CloudCalendarProvider(rawValue: name) {
                UserDefaults.standard.set(false, forKey: "isStealthMode")
                Task { @MainActor in await CloudCalendarService.shared.connect(provider) }
            }
        case "/calendar-refresh":
            Task { @MainActor in
                await CloudCalendarService.shared.refreshConnections()
                CalendarService.shared.refreshNow()
            }
        case "/calendar-ai":
            // `/debug/calendar-ai?on=1|0`: the opt-in, without the consent sheet.
            let on = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "on" })?.value ?? "1"
            CalendarMeetingTypeResolver.shared.isEnabled = on != "0"
        case "/calendar-sheet":
            NotificationCenter.default.post(name: .debugOpenCalendarSources, object: nil)
        case "/calendar-restore":
            CalendarService.shared.debugRestoreProfile()
        case "/clear-calendar":
            CalendarService.shared.debugClearSampleMeetings()
        case "/history-delete":
            let index = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "index" })?.value.flatMap(Int.init) ?? 0
            NotificationCenter.default.post(name: .debugHistoryDelete, object: index)
        case "/history-trash":
            NotificationCenter.default.post(name: .debugHistoryTrash, object: nil)
        case "/history-select", "/history-tab":
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if path == "/history-select", let index = items.first(where: { $0.name == "index" })?.value.flatMap(Int.init) {
                NotificationCenter.default.post(name: .debugHistorySelect, object: index)
            } else if let tab = items.first(where: { $0.name == "to" })?.value {
                NotificationCenter.default.post(name: .debugHistoryTab, object: tab)
            }
        case "/report-scroll":
            let section = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "to" })?.value ?? "hero"
            NotificationCenter.default.post(name: .debugReportScroll, object: section)
        case "/minimize", "/expand":
            let minimized = path == "/minimize"
            withAnimation(ControlBarView.minimizeAnimation) {
                UserDefaults.standard.set(minimized, forKey: "isControlBarMinimized")
            }
            NotificationCenter.default.post(name: .controlBarMinimized, object: minimized)
        case "/whisper-state":
            Task {
                let loaded = await WhisperEngine.shared.loadedModel?.rawValue ?? "none"
                AppLogger.app.info("WHISPERSTATE loaded=\(loaded, privacy: .public) resolved=\(WhisperModelResolver.resolvedModel().rawValue, privacy: .public) language=\(WhisperModelResolver.currentLanguageCode(), privacy: .public)")
            }
        case "/language":
            // `?name=Bengali` (a picker display name, or Auto-detect): the meeting
            // audio language, for checking every language end to end.
            if let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "name" })?.value {
                UserDefaults.standard.set(name, forKey: "onboardingMeetingAudioLanguage")
                AppLogger.app.info("Debug language: \(name, privacy: .public) → \(WhisperModelResolver.currentLanguageCode(), privacy: .public)")
            }
        case "/transcript":
            // Plain-text dump of the last turns and answer. Debug builds only.
            for turn in ConversationContextManager.shared.history.suffix(6) {
                AppLogger.app.info("TRANSCRIPT \(turn.speaker.rawValue, privacy: .public) [\(turn.detectedLanguage, privacy: .public)] \(turn.text, privacy: .public)")
            }
            let manager = ResponseManager.shared
            AppLogger.app.info("ANSWER generating=\(manager.isGenerating, privacy: .public) error=\(manager.lastErrorMessage ?? "none", privacy: .public) text=\(manager.currentResponse?.text ?? manager.streamingText, privacy: .public)")
        default:
            AppLogger.app.info("Ignored debug URL \(path, privacy: .public)")
        }
    }
    #endif

    private func handleSubscriptionURL(_ url: URL) {
        let path = url.path
        if path.hasPrefix("/success") {
            let isPack = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?.contains { $0.name == "purchase" && $0.value == "pack" } == true
            if isPack {
                AppLogger.app.info("Credit pack purchased — refreshing credits...")
                Task { await completeCreditPackPurchase() }
            } else {
                AppLogger.app.info("Subscription successful — syncing with Stripe...")
                Task { await completeSubscriptionUpgrade() }
            }
            return
        }

        if path.hasPrefix("/cancel") {
            AppLogger.app.info("Subscription checkout cancelled.")
            showSettings(tabIdentifier: SettingsView.SettingsTab.subscription.rawValue)
        }
    }

    private func completeSubscriptionUpgrade() async {
        let previousPlan = SubscriptionService.shared.planId
        try? await Task.sleep(for: .seconds(2))

        let synced = await SubscriptionService.shared.syncSubscription()
        if synced {
            AppLogger.app.info("Subscription synced via edge function. New plan: \(SubscriptionService.shared.planId)")
        } else {
            await pollForSubscriptionUpgrade(previousPlan: previousPlan)
        }

        let newPlan = SubscriptionService.shared.planId
        let planName = SubscriptionService.shared.currentPlan?.name ?? newPlan.capitalized
        NotificationCenter.default.post(
            name: .subscriptionUpgraded,
            object: nil,
            userInfo: ["planName": planName, "previousPlan": previousPlan]
        )
        showSettings(tabIdentifier: SettingsView.SettingsTab.subscription.rawValue)
    }

    /// A pack changes the balance, not the plan: poll until the webhook's grant
    /// shows, then announce credits rather than an upgrade.
    private func completeCreditPackPurchase() async {
        let service = SubscriptionService.shared
        let before = service.packCreditsAvailable
        for delay in [1, 2, 3, 4, 5] {
            try? await Task.sleep(for: .seconds(delay))
            await service.refresh()
            if service.packCreditsAvailable > before { break }
        }
        NotificationCenter.default.post(
            name: .subscriptionUpgraded,
            object: nil,
            userInfo: ["purchase": "pack", "credits": Int(max(0, service.packCreditsAvailable - before).rounded())]
        )
        showSettings(tabIdentifier: SettingsView.SettingsTab.subscription.rawValue)
    }

    private func pollForSubscriptionUpgrade(previousPlan: String) async {
        AppLogger.app.info("Sync-subscription returned false, polling DB...")
        for (attempt, delay) in [2, 3, 4, 5].enumerated() {
            try? await Task.sleep(for: .seconds(delay))
            await SubscriptionService.shared.refresh()
            let newPlan = SubscriptionService.shared.planId
            guard newPlan == previousPlan || newPlan == "free" else {
                AppLogger.app.info("Subscription updated to '\(newPlan)' on poll attempt \(attempt + 1)")
                return
            }
        }
    }

    private func startServicesAsync() {
        // Whisper warm-up: load and prime the model in the background so the Neural Engine
        // is ready before the user speaks. Eliminates the 400–800ms cold-start latency on
        // first inference that can race against the turn commit timer.
        Task.detached(priority: .utility) {
            let engineRaw = UserDefaults.standard.string(forKey: "transcriptionEngine")
                ?? TranscriptionEngine.whisper.rawValue
            let modeRaw = UserDefaults.standard.string(forKey: "transcriptionRoutingMode")
                ?? TranscriptionRoutingMode.smartSaver.rawValue
            // Only warm Whisper when something will use it. This used to warm for
            // everything except Apple Dictation, so a Nova-3 user paid for a
            // multi-hundred-megabyte model load at every launch — and if the model
            // was not on disk yet, `loadModel` downloads it, which is why a cloud
            // user saw a model-download banner for an engine they never selected.
            // Smart Saver (the default) always transcribes the microphone with
            // Whisper, whatever the engine preference says; skipping it there
            // left a ~28s cold load for the first meeting.
            // Judge by the engine the meeting will really run, not the raw
            // preference: Cloud Quality never runs Whisper, Local Privacy does.
            let mode = TranscriptionRoutingMode(rawValue: modeRaw) ?? .smartSaver
            let selected = TranscriptionEngine(rawValue: engineRaw) ?? .whisper
            let whisperInUse = mode == .smartSaver
                || TranscriptionRoutingMode.liveEngine(routing: mode, selected: selected) == .whisper
            guard whisperInUse else {
                AppLogger.app.info("Skipping Whisper warm-up — engine is \(engineRaw, privacy: .public)")
                return
            }
            do {
                try await WhisperEngine.shared.loadModel(WhisperModelResolver.resolvedModel())
                await WhisperEngine.shared.warmup()
                AppLogger.app.info("✅ Whisper model pre-warmed at launch")
            } catch {
                AppLogger.app.warning("⚠️ Whisper warmup failed at launch: \(error.localizedDescription)")
            }
        }

        // Use Task.detached to fully detach from MainActor isolation.
        Task.detached(priority: .utility) {
            // Start companion server immediately if previously enabled
            let isAuthenticated = await MainActor.run { SupabaseService.shared.isAuthenticated }
            if UserDefaults.standard.bool(forKey: "companionModeEnabled")
                && isAuthenticated {
                await MainActor.run { LocalWebServer.shared.start() }
                AppLogger.app.info("✅ Companion server started (restored from settings)")
            }
        }
    }

    enum MeetingStartBlocker: Equatable {
        case screenRecordingPermission
    }

    nonisolated static func meetingStartBlocker(
        systemAudioEnabled: Bool,
        screenRecordingGranted: Bool
    ) -> MeetingStartBlocker? {
        guard systemAudioEnabled, !screenRecordingGranted else { return nil }
        return .screenRecordingPermission
    }

    /// Starts the audio capture → system capture → STT pipeline only after the
    /// required permissions are ready. The meeting timer must not start while a
    /// source is blocked, so callers await the success result.
    @discardableResult
    public func startAudioPipeline() async -> Bool {
        let systemAudioEnabled = UserDefaults.standard.bool(forKey: "enableSystemAudio")
        if Self.meetingStartBlocker(
            systemAudioEnabled: systemAudioEnabled,
            screenRecordingGranted: SystemAudioStatus.hasScreenRecordingPermission()
        ) != nil {
            SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
            STTService.shared.errorMessage = nil
            STTService.shared.warningMessage = nil
            AppLogger.audio.warning("Meeting start blocked — Screen Recording permission is required")
            return false
        }

        guard !resumeExistingAudioPipelineIfPossible() else { return true }

        let capture = audioCaptureService ?? AudioCaptureService()
        audioCaptureService = capture
        return await startAudioPipeline(using: capture)
    }

    private func resumeExistingAudioPipelineIfPossible() -> Bool {
        guard let existing = audioCaptureService, existing.isCapturing else { return false }

        if !STTService.shared.isListening {
            ResponseManager.shared.prepareForMeetingStart()
            STTService.shared.startListening()
        }
        AppLogger.audio.info("Audio pipeline already running")
        return true
    }

    private func startAudioPipeline(using capture: AudioCaptureService) async -> Bool {
        guard await ensureMicrophonePermission(for: capture) else { return false }

        do {
            try await capture.startCapture()
            guard await startConfiguredSystemAudioCapture() else {
                capture.stopCapture()
                audioCaptureService = nil
                AppLogger.audio.warning("Meeting start rolled back — speaker capture did not become active")
                return false
            }
            ResponseManager.shared.prepareForMeetingStart()
            STTService.shared.startListening()
            MicrophoneMuteMonitor.shared.start()
            AppLogger.audio.info("✅ Audio pipeline started — isCapturing=\(capture.isCapturing) isListening=\(STTService.shared.isListening)")
            return true
        } catch {
            AppLogger.logError(error, context: "AppDelegate.startCapture", logger: AppLogger.audio)
            STTService.shared.errorMessage = ErrorPresentation.message(for: error, fallback: "Couldn’t start the microphone. Check Microphone access in System Settings and your selected audio device, then try again.")
            return false
        }
    }

    private func ensureMicrophonePermission(for capture: AudioCaptureService) async -> Bool {
        let status = AVCaptureDevice.authorizationStatus(for: .audio)
        switch status {
        case .authorized:
            AppLogger.audio.info("Microphone already authorized — skipping permission request")
            return true
        case .notDetermined:
            let granted = await capture.requestMicrophonePermission()
            if !granted {
                AppLogger.audio.warning("⚠️ Microphone permission denied at startup")
                STTService.shared.errorMessage = "⚠️ Microphone access denied."
            }
            return granted
        case .denied, .restricted:
            handleUnavailableMicrophonePermission(status)
            return false
        @unknown default:
            AppLogger.audio.warning("⚠️ Unknown microphone authorization status")
            STTService.shared.errorMessage = "⚠️ Unknown microphone authorization status."
            return false
        }
    }

    private func handleUnavailableMicrophonePermission(_ status: AVAuthorizationStatus) {
        let statusName = status == .denied ? "denied" : "restricted"
        AppLogger.audio.warning("⚠️ Microphone permission \(statusName) — cannot start capture")
        EventBus.shared.publish(.errorOccurred(.audioPermissionDenied))
        STTService.shared.errorMessage = "⚠️ Microphone access denied. Check System Settings > Privacy & Security."
    }

    private func startConfiguredSystemAudioCapture() async -> Bool {
        if UserDefaults.standard.bool(forKey: "enableSystemAudio") {
            await startSystemAudioCapture()
            return SystemAudioStatus.shared.isActive
        } else {
            SystemAudioStatus.shared.setDisabled()
            STTService.shared.warningMessage = "Speaker capture is off. Microphone text is not attributed to you or the speaker; turn on System Audio for speaker transcripts and AI answers."
            return true
        }
    }

    /// End the meeting the way a user means it: capture the session, publish the
    /// report, then tear the pipeline down.
    ///
    /// Every stop entry point routes through here. Only the control bar used to
    /// build the report, so stopping from the menu bar silently discarded the
    /// whole session.
    public func finishMeeting() {
        let stt = STTService.shared
        let turns = stt.reportSnapshot(merging: ConversationContextManager.shared.history)
        // Snapshot before `stopAudioPipeline()` — stopping clears the capture
        // state, and a capture-only session is still a session worth reporting.
        let captures = ScreenCaptureViewModel.shared.sessionCaptures

        if !turns.isEmpty || !captures.isEmpty {
            MeetingReportService.shared.generateReport(
                turns: turns,
                responses: ResponseManager.shared.responseHistory,
                profileName: ProfileManager.shared.activeProfile.profileName,
                sessionCost: ResponseManager.shared.sessionCost,
                inputTokens: ResponseManager.shared.inputTokensThisSession,
                outputTokens: ResponseManager.shared.outputTokensThisSession,
                sessionStartedAt: stt.listeningStartedAt,
                captures: captures
            )
        }

        // Save while `currentReport` is still set — `startNewSession()` dismisses
        // the report, and a deferred save would then have nothing to attach to.
        ResponseManager.shared.saveCurrentSession()

        let stopWarning: String?
        if turns.isEmpty && captures.isEmpty {
            // Silence here reads as a broken app: the meeting just ends and the
            // panel collapses with nothing to show for it.
            stopWarning = "No speech was captured, so there is no session report. Check the microphone and speaker sources in Settings."
        } else if turns.isEmpty {
            // Captures alone still produce a report; say why it has no transcript
            // rather than letting the empty talk-balance read as a bug.
            stopWarning = "No speech was captured — this report covers your screen captures only. Check the microphone and speaker sources in Settings."
        } else {
            stopWarning = nil
        }

        // Publish the final warning as part of the stop transaction. Posting the
        // hide first let SwiftUI draw a banner after the native panel had already
        // shrunk to the bar height, which produced a clipped strip on stop.
        stopAudioPipeline(preservingWarning: stopWarning)
    }

    /// Stops the full audio capture → STT pipeline.
    ///
    /// Prefer `finishMeeting()` for a user-initiated stop; this is the teardown
    /// half on its own, for sign-out and other involuntary ends.
    public func stopAudioPipeline(preservingWarning: String? = nil) {
        let stt = STTService.shared
        stt.stopListening()
        MicrophoneMuteMonitor.shared.stop()
        stt.errorMessage = nil
        stt.warningMessage = nil
        audioCaptureService?.stopCapture()
        audioCaptureService = nil

        // Fully stop system audio so it cleans up SCK streams
        stopSystemAudioCapture()

        // A meeting can be stopped while a response/final transcription task is
        // still unwinding. Collapse the *real* panel immediately; otherwise its
        // old transcript-sized mouse surface remains above the app underneath.
        //
        // A finished report is the one thing worth keeping the surface open for.
        // Hiding unconditionally raced the report publisher — both land on the
        // main run loop — and when the hide won, the report was never drawn.
        if let preservingWarning {
            stt.warningMessage = preservingWarning
        }
        if MeetingReportService.shared.currentReport == nil {
            NotificationCenter.default.post(name: .hideTranscript, object: nil)
        } else {
            NotificationCenter.default.post(name: .showTranscript, object: nil)
        }

        AppLogger.audio.info("Audio pipeline stopped")
    }

    // MARK: - System Audio

    /// Start capturing system audio (interviewer speaker output) via ScreenCaptureKit.
    public func startSystemAudioCapture() async {
        await startSystemAudioCapture(reportFailureToUser: true)
    }

    private func startSystemAudioCapture(reportFailureToUser _: Bool) async {
        AppLogger.audio.debug("System audio capture requested")
        if let existingService = systemAudioService, existingService.isCapturing {
            AppLogger.audio.info("System audio capture already running")
            SystemAudioStatus.shared.setActive()
            STTService.shared.activateSystemAudioMode()
            startSystemAudioHealthMonitoring(for: existingService)
            return
        }

        // Permission is an explicit preflight. Capture never raises a surprise
        // system prompt after the meeting has already started.
        if !SystemAudioStatus.hasScreenRecordingPermission() {
            AppLogger.audio.debug("System-audio start blocked — Screen Recording not granted")
            SystemAudioStatus.shared.setFailure(AppError.audioPermissionDenied)
            STTService.shared.activateSystemAudioMode(error: "Screen Recording permission required")
            return
        }

        SystemAudioStatus.shared.setStarting()
        systemAudioService = nil
        let service = SystemAudioCaptureService { [weak self] error in
            self?.handleUnexpectedSystemAudioStop(error)
        }
        systemAudioService = service
        do {
            try await service.startCapture()
            // Signal STTService that dual-source mode is now active.
            // Mic audio will be locked as .candidate; system audio as .interviewer.
            SystemAudioStatus.shared.setActive()
            STTService.shared.activateSystemAudioMode()
            systemAudioRestartAttempt = 0
            systemAudioRestartTask = nil
            startSystemAudioHealthMonitoring(for: service)
            AppLogger.audio.info("✅ System audio capture active — dual-source mode ON")
        } catch {
            systemAudioHealthTask?.cancel()
            systemAudioHealthTask = nil
            let errorMsg = error.localizedDescription
            AppLogger.logError(error, context: "SystemAudioCapture.start", logger: AppLogger.audio)
            systemAudioService = nil

            // The stored preference stays ON so a transient failure doesn't force
            // the user to re-toggle it. `SystemAudioStatus` carries the real state
            // so the settings switch can show "Permission needed" instead of
            // silently reading as if capture were running. This is recorded on
            // silent background retries too — that is exactly when the user has no
            // other signal that speaker audio is missing.
            SystemAudioStatus.shared.setFailure(error)
            STTService.shared.activateSystemAudioMode(error: errorMsg)
            AppLogger.audio.warning("⚠️ System audio capture failed to start — STT falls back to text heuristics")
        }
    }

    /// Picks speaker capture back up as soon as the user grants Screen Recording.
    ///
    /// Granting the permission happens in System Settings, outside the app, and
    /// nothing was watching for the result — the failure banner stayed up for the
    /// rest of the meeting even though capture would now succeed. Returning focus
    /// to Meeting Flow is the reliable moment to re-check.
    private func observeScreenRecordingPermissionGrant() {
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                self?.restoreUnifiedPanelIfAppropriate()
                self?.retrySystemAudioIfPermissionGranted()
                // Picks up changes made on the website or another device.
                Task { @MainActor in await SubscriptionService.shared.refreshIfStale(maxAge: 60); await BasicSyncService.shared.sync() }
            }
            .store(in: &cancellables)
    }

    private func restoreUnifiedPanelIfAppropriate() {
        guard settingsWindow?.isVisible != true else { return }
        UnifiedWindowController.shared.setInteractionEnabled(true)
    }

    private func retrySystemAudioIfPermissionGranted() {
        guard SystemAudioStatus.shared.state == .permissionRequired else { return }
        guard SystemAudioStatus.hasScreenRecordingPermission() else { return }
        guard UserDefaults.standard.bool(forKey: "enableSystemAudio") else { return }

        AppLogger.audio.info("🔓 Screen Recording granted — retrying speaker capture")
        STTService.shared.clearSystemAudioWarning()
        SystemAudioStatus.shared.setStarting()

        Task { [weak self] in
            guard let self else { return }
            guard STTService.shared.isListening else {
                SystemAudioStatus.shared.setIdle()
                return
            }
            await self.startSystemAudioCapture(reportFailureToUser: false)
        }
    }

    private func handleUnexpectedSystemAudioStop(_ error: Error) {
        guard systemAudioService?.isCapturing == false else { return }

        systemAudioHealthTask?.cancel()
        systemAudioHealthTask = nil
        systemAudioService = nil
        SystemAudioStatus.shared.setDegraded("The speaker stream stopped unexpectedly")
        STTService.shared.deactivateSystemAudioMode()
        STTService.shared.warningMessage = "⚠️ Speaker audio stopped. Meeting Flow is reconnecting."
        AppLogger.audio.warning("System audio interrupted; scheduling recovery: \(error.localizedDescription, privacy: .public)")
        scheduleSystemAudioRecovery()
    }

    /// ScreenCaptureKit does not always call `didStopWithError` when its output
    /// queue disappears. Poll the last decoded buffer instead of trusting only
    /// the stream's `isCapturing` flag, then route the failure through the same
    /// bounded recovery path used for explicit stream errors.
    private func startSystemAudioHealthMonitoring(for service: SystemAudioCaptureService) {
        systemAudioHealthTask?.cancel()
        guard let startedAt = service.captureStartedAt else { return }

        systemAudioHealthTask = Task { [weak self, weak service] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled,
                      let self,
                      let service,
                      self.systemAudioService === service,
                      service.isCapturing,
                      STTService.shared.isListening else {
                    return
                }

                if SystemAudioOutputHealth.requiresRecovery(
                    lastOutputAt: service.lastAudioOutputAt,
                    startedAt: startedAt,
                    now: Date()
                ) {
                    self.handleStalledSystemAudioOutput(for: service)
                    return
                }
            }
        }
    }

    private func handleStalledSystemAudioOutput(for service: SystemAudioCaptureService) {
        guard systemAudioService === service, service.isCapturing else { return }

        systemAudioHealthTask?.cancel()
        systemAudioHealthTask = nil
        systemAudioService = nil
        service.stopCapture()
        SystemAudioStatus.shared.setDegraded()
        STTService.shared.deactivateSystemAudioMode()
        STTService.shared.warningMessage = "⚠️ Speaker audio paused. Meeting Flow is reconnecting."
        AppLogger.audio.error("System audio output stalled while SCStream remained active; rebuilding capture")
        scheduleSystemAudioRecovery()
    }

    private func scheduleSystemAudioRecovery() {
        guard STTService.shared.isListening,
              UserDefaults.standard.bool(forKey: "enableSystemAudio") else {
            return
        }

        systemAudioRestartAttempt += 1
        guard let delay = SystemAudioCaptureRetryPolicy.delaySeconds(forAttempt: systemAudioRestartAttempt) else {
            STTService.shared.warningMessage = "⚠️ System audio stopped. Toggle System Audio in Settings to retry."
            AppLogger.audio.error("System audio recovery exhausted after \(SystemAudioCaptureRetryPolicy.maxAttempts) attempts")
            return
        }

        systemAudioRestartTask?.cancel()
        systemAudioRestartTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            guard STTService.shared.isListening,
                  UserDefaults.standard.bool(forKey: "enableSystemAudio") else {
                return
            }

            await self.startSystemAudioCapture(reportFailureToUser: false)
            if self.systemAudioService?.isCapturing != true {
                self.scheduleSystemAudioRecovery()
            }
        }
    }

    /// Stop system audio capture.
    public func stopSystemAudioCapture() {
        systemAudioRestartTask?.cancel()
        systemAudioRestartTask = nil
        systemAudioHealthTask?.cancel()
        systemAudioHealthTask = nil
        systemAudioRestartAttempt = 0
        systemAudioService?.stopCapture()
        systemAudioService = nil
        // Ending a meeting is not the same as the user switching speaker capture
        // off — the preference decides which resting state to show.
        if UserDefaults.standard.bool(forKey: "enableSystemAudio") {
            SystemAudioStatus.shared.setIdle()
        } else {
            SystemAudioStatus.shared.setDisabled()
        }
        // Signal STTService to fall back to text-heuristic labeling.
        STTService.shared.deactivateSystemAudioMode()
        AppLogger.audio.info("System audio capture stopped — dual-source mode OFF")
    }

    @objc private func fitWindowsToDesktop() {
        for window in [settingsWindow, onboardingWindow, authWindow].compactMap({ $0 }) {
            DesktopWindowLayout.fit(window)
        }
    }

    @objc private func fitMovedWindow(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              window === settingsWindow || window === onboardingWindow || window === authWindow else { return }
        DesktopWindowLayout.fit(window)
    }

    // MARK: - Window Presentation

    /// Applies `DockPresence` to the windows open right now. `settingsOpen`
    /// overrides the window check while Settings is being shown or closed.
    func refreshDockPresence(settingsOpen: Bool? = nil) {
        let policy = DockPresence.policy(
            stealth: UserDefaults.standard.bool(forKey: "isStealthMode"),
            signInOrOnboardingOpen: authWindow != nil || onboardingWindow != nil,
            settingsOpen: settingsOpen ?? (settingsWindow?.isVisible == true)
        )
        guard NSApp.activationPolicy() != policy else { return }
        NSApp.setActivationPolicy(policy)
        // Leaving the Dock deactivates nothing by itself; keep Settings in front.
        if policy == .accessory, let settingsWindow, settingsWindow.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            settingsWindow.makeKeyAndOrderFront(nil)
        }
    }

    private func observeStealthForDockPresence() {
        UserDefaults.standard.publisher(for: \.isStealthMode)
            .removeDuplicates()
            .dropFirst()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshDockPresence() }
            .store(in: &cancellables)
    }

    public func showOnboarding() {
        guard onboardingWindow == nil else {
            onboardingWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // CRITICAL: Activate FIRST for LSUIElement apps (status bar apps)
        // This ensures the window appears in foreground, not background
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)

        let hosting = NSHostingController(rootView: OnboardingView())
        // See `showAuthGate`: default sizing options overwrite contentMinSize.
        hosting.sizingOptions = []
        let window = MinimumSizeWindow(contentViewController: hosting)
        window.title = "Welcome to Meeting Flow"
        window.styleMask = [.titled, .closable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.install(minimumContentSize: OnboardingView.minimumContentSize)
        window.followStealthMode()
        window.setContentSize(OnboardingView.windowContentSize)
        
        // Center against AppKit's active screen. Computing a top offset from
        // `NSScreen.main.visibleFrame` can produce an off-screen window when
        // the status-bar app is launched from a different display/space.
        window.center()
        DesktopWindowLayout.fit(window)
        
        // Now show window and make it key
        window.makeKeyAndOrderFront(nil)
        window.makeKey()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NSApp.activate(ignoringOtherApps: true)
        }
        onboardingWindow = window

        // Clear the reference on close, then hand off to the auth gate if the
        // user finished (or dismissed) onboarding without a session. Without
        // this the reference stayed non-nil forever and `showAuthGate()` — which
        // suppresses itself while onboarding is active — could never present.
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // Closing the wizard while signed in is a deliberate "skip".
                // Leaving the flag unset brought it back on every launch.
                if SupabaseService.shared.isAuthenticated {
                    UserDefaults.standard.set(true, forKey: "onboardingComplete")
                }
                AppLogger.app.info("Onboarding window closed: completed=\(UserDefaults.standard.bool(forKey: "onboardingComplete"), privacy: .public)")
                self.onboardingWindow = nil
                self.refreshDockPresence()
                UnifiedWindowController.shared.show()
                if !SupabaseService.shared.isAuthenticated {
                    self.showAuthGate(initiatedByUser: false)
                }
            }
        }
    }

    // MARK: - Window Presentation

    /// Style mask for the Settings window.
    ///
    /// `.fullSizeContentView` must NOT be in this set. It extends the content
    /// view under the title bar, and `NavigationSplitView` compensates by
    /// insetting its sidebar's safe area — but SwiftUI applied that inset when
    /// *drawing* the sidebar rows and not to their interactive geometry. Every
    /// row's click target therefore sat ~28pt, one whole row, above the row the
    /// user could see: clicking "Mobile Sync" selected "History & Data", and
    /// the bottom row had no hit target at all. Letting the title bar own its
    /// own space keeps drawing and hit-testing in a single coordinate space.
    ///
    /// The transparent-titlebar look is preserved by `titlebarAppearsTransparent`
    /// and `titleVisibility`, neither of which moves the content view.
    static let settingsWindowStyleMask: NSWindow.StyleMask =
        [.titled, .closable, .miniaturizable, .resizable]

    static func makeSettingsHostingController(initialTab: SettingsView.SettingsTab) -> NSHostingController<SettingsView> {
        let hosting = NSHostingController(rootView: SettingsView(initialTab: initialTab))
        // AppKit owns this resizable window's bounds. The default hosting
        // sizing options rewrite its min/max sizes after SwiftUI layout,
        // allowing a narrower window than the Settings content can render.
        hosting.sizingOptions = []
        return hosting
    }

    @objc func showSupport() {
        showSettings(tabIdentifier: SettingsView.SettingsTab.about.rawValue)
    }

    public func showSettings(tabIdentifier: String? = nil) {
        if let existing = settingsWindow, existing.isVisible {
            UnifiedWindowController.shared.setInteractionEnabled(false)
            // An LSUIElement app can order a window above another app without
            // actually becoming active. Use a regular activation policy while
            // Settings is open so sidebar rows, keyboard focus, and VoiceOver
            // actions target Meeting Flow. With stealth on it stays out of
            // the Dock (see `DockPresence`); activation still brings it forward.
            refreshDockPresence(settingsOpen: true)
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKey()
            existing.orderFrontRegardless()
            NSRunningApplication.current.activate(options: [])
            // Push tab change if window is already open
            if let tabIdentifier = tabIdentifier {
                NotificationCenter.default.post(name: .settingsTabChange, object: tabIdentifier)
            }
            return
        }

        let initialTab = SettingsView.SettingsTab(rawValue: tabIdentifier ?? "") ?? .interviewSetup
        // A floating non-activating panel otherwise sits above the normal-level
        // Settings window and makes the settings look trapped under the overlay.
        UnifiedWindowController.shared.setInteractionEnabled(false)
        let hosting = Self.makeSettingsHostingController(initialTab: initialTab)
        let window = SettingsWindow(contentViewController: hosting)
        window.delegate = window
        window.followStealthMode()
        window.title = "Meeting Flow Settings"
        window.styleMask = Self.settingsWindowStyleMask
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        // The title bar is its own strip now that the content view no longer
        // spans it, and a clear, non-opaque window left that strip painting the
        // desktop straight through — the traffic lights floated on the
        // wallpaper. Only the SwiftUI content was ever filling that area.
        // `titlebarAppearsTransparent` still removes the divider and lets the
        // window's own background run up behind the buttons, which is the
        // unified look this window wants; it just needs a background to show.
        window.backgroundColor = .windowBackgroundColor
        window.isOpaque = true
        window.hasShadow = true
        window.isReleasedWhenClosed = false

        // Use normal window level - simpler and works better with LSUIElement apps
        window.level = .normal

        // Make window interactive and responsive
        window.isMovable = true
        window.collectionBehavior = [.managed, .participatesInCycle]
        
        window.contentMinSize = DesktopWindowLayout.settingsMinimum
        window.contentMaxSize = DesktopWindowLayout.settingsMaximum
        window.setContentSize(DesktopWindowLayout.settingsPreferred)
        window.center()
        window.setFrameAutosaveName("MeetingFlowSettings")
        window.setFrameUsingName("MeetingFlowSettings")
        window.setContentSize(DesktopWindowLayout.clampedSettingsSize(
            window.contentRect(forFrameRect: window.frame).size))
        DesktopWindowLayout.fit(window)

        // 1. Temporarily become a regular app before activation. An accessory
        // app may render the window but remain non-frontmost, making visible
        // Settings feel inert.
        refreshDockPresence(settingsOpen: true)
        NSApp.activate(ignoringOtherApps: true)
        
        // 2. Make the window key and front
        window.makeKeyAndOrderFront(nil)
        
        // 3. Explicitly force key window status (fixes LSUIElement focus lag)
        window.makeKey()
        window.orderFrontRegardless()
        // Re-activate after ordering the window. With an accessory app, the
        // policy switch can complete between the first activation call and
        // the window becoming key, leaving a visible but non-interactive
        // Settings surface behind the previously active app.
        NSApp.activate(ignoringOtherApps: true)
        NSRunningApplication.current.activate(options: [])

        settingsWindow = window

        // Clear reference when settings window closes
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settingsWindow = nil
                UnifiedWindowController.shared.setInteractionEnabled(true)
                // Restore the menu-bar-only lifecycle once the supplementary
                // window is gone.
                self?.refreshDockPresence(settingsOpen: false)
            }
        }
    }

    // MARK: - Alerts

    private func showPermissionAlert() {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = "Microphone Access Required"
        alert.informativeText = "Meeting Flow needs microphone access to transcribe your interviewer's questions. Please enable it in System Settings → Privacy & Security → Microphone."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Dismiss")
        alert.alertStyle = .warning

        if alert.runModalWithoutHangTracking() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        }
    }
}
