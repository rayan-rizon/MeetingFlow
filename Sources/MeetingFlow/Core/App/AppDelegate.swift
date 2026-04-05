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
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private var authWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()
    private var hasLaunchedMainApp = false

    // MARK: - applicationDidFinishLaunching

    public func applicationDidFinishLaunching(_ notification: Notification) {
        configureSentry()

        AppLogger.app.info("Meeting Flow starting up…")

        // Register default fallback preferences (persisted user settings override these)
        UserDefaults.standard.register(defaults: [
            "isStealthMode": true,
            "enableSystemAudio": true
        ])

        // Setup core services first (menu, status bar, events)
        setupMainMenu()
        setupStatusBar()
        subscribeToGlobalEvents()
        NetworkMonitorService.shared.start()

        // Subscribe to auth state changes
        subscribeToAuthState()

        // Always launch the main app (Control Bar) immediately
        self.launchMainApp()

        AppLogger.app.info("Meeting Flow launched")
    }

    // MARK: - applicationWillTerminate

    public func applicationWillTerminate(_ notification: Notification) {
        AppLogger.app.info("Meeting Flow shutting down")
        STTService.shared.stopListening()
        audioCaptureService?.stopCapture()
        systemAudioService?.stopCapture()
        LocalWebServer.shared.stop()
    }

    // MARK: - Setup

    private func setupMainMenu() {
        let mainMenu = NSMenu()
        
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenuItem.submenu = appMenu
        appMenu.addItem(withTitle: "About Meeting Flow", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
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
        #else
        let isDevelopmentBuild = false
        #endif

        let sentryDebugEnabled = environment["MEETINGFLOW_SENTRY_DEBUG"] == "1" || isDevelopmentBuild
        let defaultTraceSampleRate = isDevelopmentBuild ? 0.25 : 0.05
        let tracesSampleRate = environment["MEETINGFLOW_SENTRY_TRACE_SAMPLE_RATE"]
            .flatMap(Double.init) ?? defaultTraceSampleRate

        SentrySDK.start { options in
            options.dsn = "https://6fafd6aa801fff7ddabd420c72a98177@o4511048158150656.ingest.de.sentry.io/4511150603501648"
            options.debug = sentryDebugEnabled
            options.tracesSampleRate = NSNumber(value: tracesSampleRate)
            options.environment = isDevelopmentBuild ? "development" : "production"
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
    private class AuthWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    /// Show the full-screen authentication gate.
    func showAuthGate() {
        guard authWindow == nil else {
            authWindow?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        // Temporarily become a regular app so SwiftUI text fields get full keyboard focus
        NSApp.setActivationPolicy(.regular)

        let hosting = NSHostingController(rootView: AuthGateView())
        let window = AuthWindow(contentViewController: hosting)
        window.title = "Sign In — Meeting Flow"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.minSize = NSSize(width: 540, height: 720)
        window.setContentSize(NSSize(width: 540, height: 720))
        window.center()

        // 1. Activate the app FIRST (LSUIElement apps don't auto-activate)
        NSApp.activate(ignoringOtherApps: true)

        // 2. Show and focus the window
        window.makeKeyAndOrderFront(nil)
        window.makeKey()

        authWindow = window
        AppLogger.app.info("Auth gate presented — waiting for sign-in")
    }

    private func launchMainApp() {
        guard !hasLaunchedMainApp else { return }
        hasLaunchedMainApp = true

        // Now set up the main app
        UnifiedWindowController.shared.setup()
        startServicesAsync()
        ResponseManager.shared.setupOnce()

        // Show onboarding on first launch
        if !UserDefaults.standard.bool(forKey: "onboardingComplete") {
            showOnboarding()
        }

        UnifiedWindowController.shared.show()
        AppLogger.app.info("Meeting Flow main app launched ✓")
    }

    private func subscribeToAuthState() {
        SupabaseService.shared.$isAuthenticated
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isAuth in
                guard let self else { return }
                // Keep menu bar in sync
                StatusBarController.shared.updateAuthMenuItem()

                Task { @MainActor in
                    if isAuth {
                        let userID = SupabaseService.shared.currentUser?.id
                        ProfileManager.shared.reload(for: userID)
                        SessionStore.shared.reload(for: userID)
                        await ResponseCache.shared.switchScope(userID: userID)
                        await SubscriptionService.shared.refresh()

                        if UserDefaults.standard.bool(forKey: "companionModeEnabled") {
                            LocalWebServer.shared.stop()
                            LocalWebServer.shared.start()
                        }
                    } else {
                        SubscriptionService.shared.reset()
                        ProfileManager.shared.reload(for: nil)
                        SessionStore.shared.reload(for: nil)
                        await ResponseCache.shared.switchScope(userID: nil)
                        LocalWebServer.shared.stop()
                        
                        // Stop any active meeting and clear UI state on sign out
                        self.stopAudioPipeline()
                        ResponseManager.shared.startNewSession()
                        NotificationCenter.default.post(name: .hideTranscript, object: nil)
                        
                        // Reset all application settings to defaults
                        SettingsResetUtility.resetAllSettings()
                        
                        // Close any open persistent windows
                        self.settingsWindow?.close()
                        self.onboardingWindow?.close()
                        
                        // Force back to authentication gate
                        self.showAuthGate()
                        
                        AppLogger.app.info("AppDelegate: session cleared after sign out")
                    }
                }

                if isAuth {
                    self.authWindow?.close()
                    self.authWindow = nil
                    
                    // Revert to background app behavior
                    NSApp.setActivationPolicy(.accessory)
                }
            }
            .store(in: &cancellables)
    }

    private func subscribeToGlobalEvents() {
        // Settings window
        EventBus.shared.subscribe(filter: {
            if case .settingsOpenRequested = $0 { return true }
            return false
        }) { [weak self] event in
            if case .settingsOpenRequested(let tab) = event {
                Task { @MainActor in self?.showSettings(tabIdentifier: tab) }
            }
        }
        .store(in: &cancellables)

        // New session
        EventBus.shared.subscribe(filter: {
            if case .newSessionRequested = $0 { return true }
            return false
        }) { _ in
            Task { @MainActor in
                ResponseManager.shared.startNewSession()
            }
        }
        .store(in: &cancellables)

        // STT listening state → update status bar icon
        STTService.shared.$isListening
            .sink { isListening in
                StatusBarController.shared.updateInterviewState(isListening)
            }
            .store(in: &cancellables)

        // Response complete → update session stats
        EventBus.shared.subscribe(filter: {
            if case .responseComplete = $0 { return true }
            return false
        }) { _ in
            Task { @MainActor in
                StatusBarController.shared.updateSessionStats()
            }
        }
        .store(in: &cancellables)

        // Usage updated → update session stats (ensure menu bar reflects server-side increments)
        SubscriptionService.shared.$usageSummary
            .receive(on: DispatchQueue.main)
            .sink { _ in
                StatusBarController.shared.updateSessionStats()
            }
            .store(in: &cancellables)

        // Error events
        EventBus.shared.subscribe(filter: {
            if case .errorOccurred = $0 { return true }
            return false
        }) { event in
            if case .errorOccurred(let error) = event {
                AppLogger.app.error("Global Error: \(error.localizedDescription)")
                AppLogger.logError(error, context: "Global event handler", logger: AppLogger.app)
                if case .audioPermissionDenied = error {
                    Task { @MainActor in
                        self.showPermissionAlert()
                    }
                }
            }
        }
        .store(in: &cancellables)
        // NOTE: Overlay events (.overlayToggleRequested, .overlayShowRequested, .overlayHideRequested)
        // are handled exclusively by OverlayWindowController.subscribeToEvents().
        // Do NOT subscribe here — duplicate subscriptions cause toggle() to fire twice (show → hide → invisible).
    }

    // MARK: - URL Handling

    public func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            handleIncomingURL(url)
        }
    }

    private func handleIncomingURL(_ url: URL) {
        guard url.scheme == "meetingflow" else { return }
        
        AppLogger.app.info("Received URL: \(url.absoluteString, privacy: .public)")
        
        if url.host == "subscription" {
            if url.path == "/success" || url.path.hasPrefix("/success") {
                AppLogger.app.info("Subscription successful — syncing with Stripe...")
                Task { @MainActor in
                    let previousPlan = SubscriptionService.shared.planId

                    // Short delay to let Stripe fire its webhook first
                    try? await Task.sleep(nanoseconds: 2_000_000_000)

                    // PRIMARY: Call sync-subscription edge function (queries Stripe directly)
                    // This bypasses webhook timing entirely as a self-healing mechanism.
                    let synced = await SubscriptionService.shared.syncSubscription()

                    if synced {
                        AppLogger.app.info("Subscription synced via edge function. New plan: \(SubscriptionService.shared.planId)")
                    } else {
                        // FALLBACK: Poll DB in case the webhook beat us to it
                        AppLogger.app.info("Sync-subscription returned false, polling DB...")
                        let delays: [UInt64] = [2, 3, 4, 5]
                        for (attempt, delaySec) in delays.enumerated() {
                            try? await Task.sleep(nanoseconds: delaySec * 1_000_000_000)
                            await SubscriptionService.shared.refresh()
                            let newPlan = SubscriptionService.shared.planId
                            if newPlan != previousPlan && newPlan != "free" {
                                AppLogger.app.info("Subscription updated to '\(newPlan)' on poll attempt \(attempt + 1)")
                                break
                            }
                        }
                    }

                    let newPlan = SubscriptionService.shared.planId
                    let planName = SubscriptionService.shared.currentPlan?.name ?? newPlan.capitalized
                    NotificationCenter.default.post(
                        name: .subscriptionUpgraded,
                        object: nil,
                        userInfo: ["planName": planName, "previousPlan": previousPlan]
                    )
                    self.showSettings(tabIdentifier: "billing")
                }
            } else if url.path == "/cancel" || url.path.hasPrefix("/cancel") {
                AppLogger.app.info("Subscription checkout cancelled.")
                Task { @MainActor in
                    self.showSettings(tabIdentifier: "billing")
                }
            }
        } else if url.host == "settings" {
            let tab = url.path.replacingOccurrences(of: "/", with: "")
            showSettings(tabIdentifier: tab.isEmpty ? nil : tab)
        }
    }

    private func startServicesAsync() {
        // Whisper warm-up: load and prime the model in the background so the Neural Engine
        // is ready before the user speaks. Eliminates the 400–800ms cold-start latency on
        // first inference that can race against the turn commit timer.
        // Whisper warm-up: load and prime the model in the background so the Neural Engine
        // is ready before the user speaks. Eliminates the 400–800ms cold-start latency on
        // first inference that can race against the turn commit timer.
        Task.detached(priority: .utility) {
            let engineRaw = UserDefaults.standard.string(forKey: "transcriptionEngine")
                ?? TranscriptionEngine.whisper.rawValue
            guard engineRaw == TranscriptionEngine.whisper.rawValue else { return }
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
            if UserDefaults.standard.bool(forKey: "companionModeEnabled")
                && SupabaseService.shared.isAuthenticated {
                await MainActor.run { LocalWebServer.shared.start() }
                AppLogger.app.info("✅ Companion server started (restored from settings)")
            }
        }
    }

    /// Starts the audio capture → STT → response pipeline.
    /// Reuses the existing AudioCaptureService if available.
    /// Only requests microphone permission when status is `.notDetermined` (first launch).
    public func startAudioPipeline() {
        // If already running, just ensure STT is listening
        if let existing = audioCaptureService, existing.isCapturing {
            if !STTService.shared.isListening {
                STTService.shared.startListening()
            }
            AppLogger.audio.info("Audio pipeline already running")
            return
        }

        // Reuse existing service or create new one (avoids unnecessary re-initialization)
        let capture = audioCaptureService ?? AudioCaptureService()
        audioCaptureService = capture

        Task {
            // Check current microphone authorization status
            let currentStatus = AVCaptureDevice.authorizationStatus(for: .audio)

            switch currentStatus {
            case .authorized:
                // Already authorized — go straight to capture, no dialog
                AppLogger.audio.info("Microphone already authorized — skipping permission request")

            case .notDetermined:
                // First launch — this is the only time we should show the system dialog
                let granted = await capture.requestMicrophonePermission()
                guard granted else {
                    AppLogger.audio.warning("⚠️ Microphone permission denied at startup")
                    await MainActor.run { STTService.shared.errorMessage = "⚠️ Microphone access denied." }
                    return
                }

            case .denied, .restricted:
                // User previously denied — show guidance, don't trigger system dialog
                AppLogger.audio.warning("⚠️ Microphone permission \(currentStatus == .denied ? "denied" : "restricted") — cannot start capture")
                EventBus.shared.publish(.errorOccurred(.audioPermissionDenied))
                await MainActor.run { STTService.shared.errorMessage = "⚠️ Microphone access denied. Check System Settings > Privacy & Security." }
                return

            @unknown default:
                AppLogger.audio.warning("⚠️ Unknown microphone authorization status")
                await MainActor.run { STTService.shared.errorMessage = "⚠️ Unknown microphone authorization status." }
                return
            }

            do {
                try capture.startCapture()
                await MainActor.run { STTService.shared.startListening() }
                
                // Restart system audio if it's enabled in Settings
                if UserDefaults.standard.bool(forKey: "enableSystemAudio") {
                    await self.startSystemAudioCapture()
                } else {
                    await MainActor.run { STTService.shared.warningMessage = "⚠️ No System Audio — enable in Settings to capture Speaker." }
                }
                
                AppLogger.audio.info("✅ Audio pipeline started — isCapturing=\(capture.isCapturing) isListening=\(STTService.shared.isListening)")
            } catch {
                AppLogger.logError(error, context: "AppDelegate.startCapture", logger: AppLogger.audio)
                await MainActor.run { STTService.shared.errorMessage = "⚠️ Failed to start microphone: \(error.localizedDescription)" }
            }
        }
    }

    /// Stops the full audio capture → STT pipeline.
    public func stopAudioPipeline() {
        STTService.shared.stopListening()
        STTService.shared.errorMessage = nil
        STTService.shared.warningMessage = nil
        audioCaptureService?.stopCapture()
        audioCaptureService = nil
        
        // Fully stop system audio so it cleans up SCK streams
        stopSystemAudioCapture()
        
        AppLogger.audio.info("Audio pipeline stopped")
    }

    // MARK: - System Audio

    /// Start capturing system audio (interviewer speaker output) via ScreenCaptureKit.
    public func startSystemAudioCapture() async {
        print("▶️ AppDelegate.startSystemAudioCapture() CALLED")
        guard systemAudioService == nil else {
            print("▶️ AppDelegate: systemAudioService already running, activating STT mode")
            AppLogger.audio.info("System audio capture already running")
            await MainActor.run { STTService.shared.activateSystemAudioMode() }
            return
        }
        let service = SystemAudioCaptureService()
        systemAudioService = service
        do {
            try await service.startCapture()
            // Signal STTService that dual-source mode is now active.
            // Mic audio will be locked as .candidate; system audio as .interviewer.
            await MainActor.run { STTService.shared.activateSystemAudioMode() }
            AppLogger.audio.info("✅ System audio capture active — dual-source mode ON")
        } catch {
            let errorMsg = error.localizedDescription
            AppLogger.logError(error, context: "SystemAudioCapture.start", logger: AppLogger.audio)
            systemAudioService = nil
            
            // We don't want to reset user's preference if it fails once — keep it ON so they don't have to re-toggle it in Settings if it was a transient error.
            // UserDefaults.standard.set(false, forKey: "enableSystemAudio")
            
            await MainActor.run { 
                STTService.shared.activateSystemAudioMode(error: errorMsg) 
                
                // Show a helpful Native Alert if it's a permission issue
                if let appError = error as? AppError, case .audioPermissionDenied = appError {
                    let alert = NSAlert()
                    alert.messageText = "Screen Recording Permission Required"
                    alert.informativeText = "To capture interviewer audio, MeetingFlow needs Screen Recording permission.\n\nPlease go to System Settings > Privacy & Security > Screen Recording, enable MeetingFlow, and try again."
                    alert.alertStyle = .warning
                    alert.addButton(withTitle: "OK")
                    alert.runModal()
                } else if let nsError = error as NSError?, nsError.domain == "com.apple.ScreenCaptureKit" {
                    let alert = NSAlert()
                    alert.messageText = "System Audio Capture Failed"
                    alert.informativeText = "ScreenCaptureKit encountered an error: \(errorMsg)."
                    alert.alertStyle = .critical
                    alert.addButton(withTitle: "OK")
                    alert.runModal()
                }
            }
            AppLogger.audio.warning("⚠️ System audio capture failed to start — STT falls back to text heuristics")
        }
    }

    /// Stop system audio capture.
    public func stopSystemAudioCapture() {
        systemAudioService?.stopCapture()
        systemAudioService = nil
        // Signal STTService to fall back to text-heuristic labeling.
        STTService.shared.deactivateSystemAudioMode()
        AppLogger.audio.info("System audio capture stopped — dual-source mode OFF")
    }

    // MARK: - Window Presentation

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
        let window = NSWindow(contentViewController: hosting)
        window.title = "Welcome to Meeting Flow"
        window.styleMask = [.titled, .closable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.setContentSize(NSSize(width: 540, height: 620))
        
        // Position at top middle of the main screen
        if let screen = NSScreen.main {
            let x = (screen.visibleFrame.width - 540) / 2 + screen.visibleFrame.minX
            let y = screen.visibleFrame.maxY - 620 - 100 // 100pt margin from the top menu bar area
            window.setFrameOrigin(NSPoint(x: x, y: y))
        } else {
            window.center()
        }
        
        // Now show window and make it key
        window.makeKeyAndOrderFront(nil)
        window.makeKey()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            NSApp.activate(ignoringOtherApps: true)
        }
        onboardingWindow = window
    }

    // MARK: - Window Presentation

    /// Custom window subclass to ensure activation in LSUIElement mode.
    private class SettingsWindow: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { true }
    }

    public func showSettings(tabIdentifier: String? = nil) {
        if let existing = settingsWindow, existing.isVisible {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            // Push tab change if window is already open
            if let tabIdentifier = tabIdentifier {
                NotificationCenter.default.post(name: .settingsTabChange, object: tabIdentifier)
            }
            return
        }

        let initialTab = SettingsView.SettingsTab(rawValue: tabIdentifier ?? "") ?? .interviewSetup
        let hosting = NSHostingController(rootView: SettingsView(initialTab: initialTab))
        let window = SettingsWindow(contentViewController: hosting)
        window.title = "Meeting Flow Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = true
        window.isReleasedWhenClosed = false

        // Use normal window level - simpler and works better with LSUIElement apps
        window.level = .normal

        // Make window interactive and responsive
        window.isMovable = true
        window.collectionBehavior = [.managed, .participatesInCycle]
        
        // Set standard macOS minimum size
        window.minSize = NSSize(width: 700, height: 500)

        // Position at top middle of the main screen
        if let screen = NSScreen.main {
            let width: CGFloat = 800
            let height: CGFloat = 650
            let x = (screen.visibleFrame.width - width) / 2 + screen.visibleFrame.minX
            let y = screen.visibleFrame.maxY - height - 80 // 80pt margin from the top
            window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
        } else {
            window.center()
        }

        // 1. Activate the application FIRST
        NSApp.activate(ignoringOtherApps: true)
        
        // 2. Make the window key and front
        window.makeKeyAndOrderFront(nil)
        
        // 3. Explicitly force key window status (fixes LSUIElement focus lag)
        window.makeKey()
        
        settingsWindow = window

        // Clear reference when settings window closes
        NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification,
            object: window,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.settingsWindow = nil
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

        if alert.runModal() == .alertFirstButtonReturn {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!)
        }
    }
}
