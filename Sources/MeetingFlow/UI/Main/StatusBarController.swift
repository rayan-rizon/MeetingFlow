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
        item.button?.image = Self.statusBarIcon
        item.button?.imageScaling = .scaleProportionallyDown
        item.button?.setAccessibilityLabel("Meeting Flow")
        item.button?.toolTip = Self.statusTooltip

        let menu = buildMenu()
        item.menu = menu
        statusItem = item

        AppLogger.ui.info("Status bar: initialized")
    }

    // MARK: - Menu Construction

    private func buildMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false

        // Identity + usage in one card, instead of a plain text title sitting
        // above a separately-boxed stats row. Two disabled items reading as one
        // block was dead weight; merging them removes an item and reads as a
        // single considered header rather than two.
        //
        // Sized via `.intrinsicContentSize` rather than a guessed fixed frame —
        // a fixed 230×52 frame is exactly what was truncating "ACCOUNT USAGE"
        // and the credit count: the row needs more than 230pt at these font
        // sizes, and 52pt was too short for the label + bar + upsell line
        // together, so the fixed frame was clipping content on two axes at
        // once. Intrinsic sizing asks SwiftUI for the size the content actually
        // needs instead of asserting one.
        let headerItem = NSMenuItem()
        headerItem.isEnabled = false
        let headerView = NSHostingView(rootView: MenuHeaderWrapper())
        headerView.sizingOptions = [.intrinsicContentSize]
        // `.intrinsicContentSize` keeps the view sized to its content as that
        // content changes, but it does not give the view an initial size —
        // left at the default zero frame, NSMenu rendered the item as nothing
        // at all rather than as an oversized placeholder, so the header simply
        // didn't appear. `fittingSize` asks SwiftUI to compute its actual ideal
        // size right now, once, at menu-build time; this is a single snapshot
        // read, not a live measurement fed back into anything, so it carries
        // none of the resize-loop risk documented on the native panel width.
        headerView.frame = NSRect(origin: .zero, size: headerView.fittingSize)
        headerItem.view = headerView
        self.statsMenuItem = headerItem
        menu.addItem(headerItem)

        menu.addItem(.separator())

        // Only the two controls that genuinely need to live here: starting a
        // meeting, and recovering the overlay if it's been dismissed. "New
        // Session" used to sit here too — it's real, but it's reachable from
        // the always-visible control bar the moment the overlay is showing,
        // and if the overlay isn't showing, "Show/Hide Transcript" is the
        // thing that actually gets the user unstuck, not a session reset.
        let meetingItem = NSMenuItem(
            title: STTService.shared.isListening ? "Stop Meeting" : "Start Meeting",
            action: #selector(toggleInterview),
            keyEquivalent: "g"
        )
        meetingItem.keyEquivalentModifierMask = [.option, .command]
        meetingItem.target = self
        menu.addItem(meetingItem)
        self.meetingMenuItem = meetingItem

        let overlayItem = NSMenuItem(
            title: "Show/Hide Transcript",
            action: #selector(toggleOverlay),
            keyEquivalent: " "
        )
        overlayItem.keyEquivalentModifierMask = [.option]
        overlayItem.target = self
        menu.addItem(overlayItem)

        let shortcutsItem = NSMenuItem(
            title: "Keyboard Shortcuts",
            action: #selector(showShortcuts),
            keyEquivalent: "/"
        )
        shortcutsItem.keyEquivalentModifierMask = [.option, .command]
        shortcutsItem.target = self
        menu.addItem(shortcutsItem)

        menu.addItem(.separator())

        // Configuration: who you are, then how the app behaves — in that
        // order, since profile is the more frequently changed of the two.
        let profileMenuItem = NSMenuItem(title: "Active Profile", action: nil, keyEquivalent: "")
        let profileMenu = NSMenu()
        rebuildProfileMenu(profileMenu)
        profileMenuItem.submenu = profileMenu
        self.profileMenu = profileMenu
        menu.addItem(profileMenuItem)

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(
            title: "Check for Updates…",
            action: #selector(UpdateService.checkForUpdates(_:)),
            keyEquivalent: ""
        )
        updateItem.target = UpdateService.shared
        menu.addItem(updateItem)

        let supportItem = NSMenuItem(title: "Help & Support…", action: #selector(openSupport), keyEquivalent: "")
        supportItem.target = self
        menu.addItem(supportItem)

        menu.addItem(.separator())

        // Account, then Quit — kept on their own trailing block since both
        // end the current session in different ways and neither belongs
        // grouped with the working controls above.
        let authItem = NSMenuItem(
            title: SupabaseService.shared.isAuthenticated ? "Sign Out" : "Sign In…",
            action: #selector(toggleAuth),
            keyEquivalent: ""
        )
        authItem.target = self
        menu.addItem(authItem)
        self.authMenuItem = authItem

        menu.addItem(.separator())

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

    /// Open the shortcut cheat sheet inside the overlay.
    @objc private func showShortcuts() {
        UnifiedWindowController.shared.toggleShortcutCheatSheet()
    }

    /// Toggle the floating AI overlay.
    @objc private func toggleOverlay() {
        EventBus.shared.publish(.overlayToggleRequested)
    }

    /// Open the Settings window.
    @objc private func openSettings() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        appDelegate.showSettings()
    }

    @objc private func openSupport() {
        guard let appDelegate = NSApp.delegate as? AppDelegate else { return }
        appDelegate.showSupport()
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

    /// Follows the user's chosen show/hide shortcut rather than assuming ⌥Space.
    private static var statusTooltip: String {
        "Meeting Flow — \(ToggleHotkeyBinding.current.displayName) to show or hide transcript"
    }

    public func updateInterviewState(_ isListening: Bool) {
        statusItem?.button?.image = Self.statusBarIcon
        statusItem?.button?.toolTip = isListening
            ? "Meeting Flow — Meeting in progress"
            : Self.statusTooltip
        meetingMenuItem?.title = isListening ? "Stop Meeting" : "Start Meeting"
    }

    /// The dedicated mark keeps the app recognizable at menu-bar size while
    /// template rendering lets macOS adapt it to light, dark, and highlighted
    /// menu-bar appearances.
    private static let statusBarIcon: NSImage? = {
        guard let url = Bundle.safeModule.url(forResource: "AppLogoMark", withExtension: "png"),
              let image = NSImage(contentsOf: url) else {
            return NSImage(systemSymbolName: "waveform.circle", accessibilityDescription: "Meeting Flow")
        }

        image.size = NSSize(width: 18, height: 18)
        image.isTemplate = true
        image.accessibilityDescription = "Meeting Flow"
        return image
    }()

    public func updateSessionStats() {
        // The SwiftUI MenuUsageStatsView automatically updates via SubscriptionService (@ObservedObject)
        // No manual attributed title update needed anymore.
    }
}

// MARK: - Menu Components

/// Wraps the header card to apply stealth mode at the menu-window level.
struct MenuHeaderWrapper: View {
    @AppStorage("isStealthMode") private var isStealthMode: Bool = true

    var body: some View {
        MenuHeaderView()
            .stealthModeWindow(isStealthMode: isStealthMode)
    }
}

/// Identity and usage as one card at the top of the status-bar menu.
///
/// The label and the credit count used to share a single row, fighting each
/// other for space inside a fixed 230pt frame — "ACCOUNT USAGE" is nine bold,
/// tracked capitals, and the count is monospaced digits that also need to fit
/// in full; at these sizes together they simply didn't. The label now sits on
/// its own line above the number, so there is nothing left for either to
/// compete with, at any credit count or plan name.
///
/// No `GeometryReader` for the progress bar's width either: the old version
/// used it to compute a fill width, but a `GeometryReader` reports whatever
/// size its *parent* offers rather than the row's true width — inside a
/// `.intrinsicContentSize`-sized hosting view, that parent size is exactly
/// what this view is trying to determine, so it could never converge. A
/// capsule sized by `.frame` proportional to the row's own `idealWidth`
/// avoids the circularity entirely.
struct MenuHeaderView: View {
    @ObservedObject var ss = SubscriptionService.shared

    /// Width the usage row lays out at. Fixed rather than measured, for the
    /// same circularity reason noted above — this is a menu, not a resizable
    /// window, so a considered constant is the right tool here.
    private static let rowWidth: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AppLogoMarkView(size: 16)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Meeting Flow")
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text("\(ss.displayPlanName) plan")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("ACCOUNT USAGE")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.secondary)
                        .kerning(0.7)

                    Spacer(minLength: 8)

                    Text(usageText)
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: Self.rowWidth, height: 5)

                    Capsule()
                        .fill(usageColor.gradient)
                        .frame(width: max(2, Self.rowWidth * min(max(ss.usagePercent, 0), 1)), height: 5)
                        .animation(.spring(response: 0.6, dampingFraction: 0.8), value: ss.usagePercent)
                }

                if ss.usagePercent > 0.85 && !ss.isPro {
                    Text("Near limit — upgrade to Pro in Settings")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.brandOrange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .fixedSize(horizontal: false, vertical: true)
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
        if percent > 0.9 { return .statusDanger }
        if percent > 0.7 { return .brandOrange }
        return .brandOrange
    }
}
