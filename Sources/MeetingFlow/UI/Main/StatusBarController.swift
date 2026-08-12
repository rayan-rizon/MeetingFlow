import AppKit
import SwiftUI

// MARK: - StatusBarController

/// Enhanced menu bar controller with session statistics and polished menu styling.
@MainActor
public final class StatusBarController {

    // MARK: - Singleton

    public static let shared = StatusBarController()
    private init() {}

    // MARK: - Properties

    private var statusItem: NSStatusItem?
    private var statsMenuItem: NSMenuItem?
    private var authMenuItem: NSMenuItem?
    private var meetingMenuItem: NSMenuItem?

    // MARK: - Setup

    public func setup() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = NSImage(systemSymbolName: "waveform.circle",
                                     accessibilityDescription: "Meeting Flow")
        item.button?.image?.isTemplate = true
        item.button?.toolTip = "Meeting Flow — ⌥Space to show or hide transcript"

        let menu = buildMenu()
        item.menu = menu
        statusItem = item

        AppLogger.ui.info("Status bar: initialized")
    }

    // MARK: - Menu Construction

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // App title header (disabled, just informational)
        let title = NSMenuItem(title: "Meeting Flow", action: nil, keyEquivalent: "")
        title.isEnabled = false
        title.attributedTitle = NSAttributedString(
            string: "Meeting Flow",
            attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                .foregroundColor: NSColor.labelColor
            ]
        )
        menu.addItem(title)

        // Live usage stats (Custom SwiftUI View for Premium look)
        let statsItem = NSMenuItem()
        statsItem.isEnabled = false
        
        let hostingView = NSHostingView(rootView: MenuUsageStatsWrapper())
        // Standard menu width is around 220-250. This fits well.
        hostingView.frame = NSRect(x: 0, y: 0, width: 230, height: 52)
        
        statsItem.view = hostingView
        self.statsMenuItem = statsItem
        menu.addItem(statsItem)

        menu.addItem(.separator())

        // Start/Stop Meeting (dynamically updated)
        let meetingItem = NSMenuItem(
            title: STTService.shared.isListening ? "Stop Meeting" : "Start Meeting",
            action: #selector(toggleInterview),
            keyEquivalent: ""
        )
        meetingItem.target = self
        menu.addItem(meetingItem)
        self.meetingMenuItem = meetingItem

        // Show/Hide the floating overlay (mirrors the ⌥Space global hotkey)
        let overlayItem = NSMenuItem(
            title: "Show/Hide Transcript",
            action: #selector(toggleOverlay),
            keyEquivalent: " "
        )
        overlayItem.keyEquivalentModifierMask = [.option]
        overlayItem.target = self
        menu.addItem(overlayItem)

        // New Session
        let newSessionItem = NSMenuItem(
            title: "New Session",
            action: #selector(newSession),
            keyEquivalent: ""
        )
        newSessionItem.target = self
        menu.addItem(newSessionItem)

        menu.addItem(.separator())

        // Settings — open via AppDelegate
        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())
        
        // Profile Quick-Switch Menu
        let profileMenuItem = NSMenuItem(title: "Active Profile", action: nil, keyEquivalent: "")
        let profileMenu = NSMenu()
        rebuildProfileMenu(profileMenu)
        profileMenuItem.submenu = profileMenu
        self.profileMenu = profileMenu
        menu.addItem(profileMenuItem)
        
        menu.addItem(.separator())

        // Sign-in / Sign-out (dynamically updated)
        let authItem = NSMenuItem(
            title: SupabaseService.shared.isAuthenticated ? "Sign Out" : "Sign In…",
            action: #selector(toggleAuth),
            keyEquivalent: ""
        )
        authItem.target = self
        menu.addItem(authItem)
        self.authMenuItem = authItem

        menu.addItem(.separator())

        // Quit
        let quitItem = NSMenuItem(
            title: "Quit Meeting Flow",
            action: #selector(quit),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }
    
    // MARK: - Profile Menu

    private var profileMenu: NSMenu?
    
    public func updateProfileMenu() {
        guard let pm = profileMenu else { return }
        rebuildProfileMenu(pm)
    }

    private func rebuildProfileMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let manager = ProfileManager.shared
        
        for profile in manager.profiles {
            let item = NSMenuItem(
                title: profile.profileName,
                action: #selector(selectProfile(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = profile.id
            if profile.id == manager.activeProfile.id {
                item.state = .on
            }
            menu.addItem(item)
        }
    }
    
    @objc private func selectProfile(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID else { return }
        ProfileManager.shared.setActiveProfile(id: id)
        updateProfileMenu()
    }

    // MARK: - Actions

    /// Start/stop the full audio capture → STT pipeline.
    @objc private func toggleInterview() {
        // Auth check — don't allow starting interview without sign-in
        guard SupabaseService.shared.isAuthenticated else {
            if let appDelegate = NSApp.delegate as? AppDelegate {
                appDelegate.showAuthGate()
            }
            return
        }

        let stt = STTService.shared
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }

        if stt.isListening {
            // Same path as the control bar: capture the session and publish the
            // report, then stop capture. This used to tear down the pipeline
            // directly and threw the whole session away.
            appDelegate.finishMeeting()
            updateInterviewState(false)
        } else {
            // Start asynchronously and update the menu only after every required
            // capture source passes preflight.
            Task { @MainActor in
                let started = await appDelegate.startAudioPipeline()
                self.updateInterviewState(started)
            }
        }
    }

    /// Toggle the floating AI overlay.
    @objc private func toggleOverlay() {
        EventBus.shared.publish(.overlayToggleRequested)
    }

    /// Start a new session (clears history + cost).
    @objc private func newSession() {
        ResponseManager.shared.startNewSession()
        updateSessionStats()
        // Brief visual confirmation via status bar tooltip
        statusItem?.button?.toolTip = "New session started!"
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            self?.statusItem?.button?.toolTip = "Meeting Flow — ⌥Space to show or hide transcript"
        }
    }

    /// Open the Settings window.
    @objc private func openSettings() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        appDelegate.showSettings()
    }

    @objc private func quit() {
        NSApplication.shared.terminate(nil)
    }

    @objc private func toggleAuth() {
        if SupabaseService.shared.isAuthenticated {
            Task { await SupabaseService.shared.signOut() }
        } else {
            if let appDelegate = NSApp.delegate as? AppDelegate {
                appDelegate.showAuthGate()
            }
        }
    }

    /// Call this to update auth menu item label based on current auth state.
    public func updateAuthMenuItem() {
        authMenuItem?.title = SupabaseService.shared.isAuthenticated ? "Sign Out" : "Sign In…"
    }

    // MARK: - State Updates

    public func updateInterviewState(_ isListening: Bool) {
        let iconName = isListening ? "waveform.circle.fill" : "waveform.circle"
        statusItem?.button?.image = NSImage(systemSymbolName: iconName,
                                            accessibilityDescription: "Meeting Flow")
        statusItem?.button?.image?.isTemplate = true
        meetingMenuItem?.title = isListening ? "Stop Meeting" : "Start Meeting"
    }

    public func updateSessionStats() {
        // The SwiftUI MenuUsageStatsView automatically updates via SubscriptionService (@ObservedObject)
        // No manual attributed title update needed anymore.
    }
}

// MARK: - Menu Components

/// Wraps the usage stats to apply stealth mode at the menu-window level.
struct MenuUsageStatsWrapper: View {
    @AppStorage("isStealthMode") private var isStealthMode: Bool = true
    
    var body: some View {
        MenuUsageStatsView()
            .stealthModeWindow(isStealthMode: isStealthMode)
    }
}

/// A premium, compact usage dashboard for the status bar menu.
struct MenuUsageStatsView: View {
    @ObservedObject var ss = SubscriptionService.shared
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text("ACCOUNT USAGE")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .kerning(0.8)
                
                Spacer()
                
                Text(usageText)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.primary)
            }
            
            // Premium Gradient Progress Bar
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(height: 5)
                    
                    Capsule()
                        .fill(usageColor.gradient)
                        .frame(width: max(2, geo.size.width * min(max(ss.usagePercent, 0), 1)), height: 5)
                        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: ss.usagePercent)
                }
            }
            .frame(height: 5)
            
            if ss.usagePercent > 0.85 && !ss.isPro {
                Text("Near limit — upgrade to Pro in Settings")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.brandOrange)
            }
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
    }
    
    private var usageText: String {
        let used = Int(ss.creditsUsed)
        let limit = ss.creditLimit
        if limit == -1 {
            return "\(used) cr / ∞"
        } else {
            return "\(used) / \(limit) cr"
        }
    }
    
    private var usageColor: Color {
        let percent = ss.usagePercent
        if percent > 0.9 { return .red }
        if percent > 0.7 { return .brandOrange }
        return .brandOrange
    }
}
