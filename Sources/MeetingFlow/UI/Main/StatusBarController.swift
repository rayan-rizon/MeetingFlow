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
    private var appVisibilityMenuItem: NSMenuItem?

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
        applyStealth(UserDefaults.standard.bool(forKey: "isStealthMode"))

        AppLogger.ui.info("Status bar: initialized")
    }

    /// The icon is visible to anyone watching a shared screen, so stealth hides
    /// it. The menu's actions stay reachable from the overlay and shortcuts.
    func applyStealth(_ isStealth: Bool) {
        statusItem?.isVisible = !isStealth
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

        let overlayItem = NSMenuItem(
            title: "Show/Hide Transcript",
            action: #selector(toggleOverlay),
            keyEquivalent: " "
        )
        overlayItem.keyEquivalentModifierMask = [.option]
        overlayItem.target = self
        menu.addItem(overlayItem)

        let appItem = NSMenuItem(
            title: "Hide Meeting Flow",
            action: #selector(toggleApp),
            keyEquivalent: "o"
        )
        appItem.keyEquivalentModifierMask = [.option, .command]
        appItem.target = self
        menu.addItem(appItem)
        self.appVisibilityMenuItem = appItem

        let settingsItem = NSMenuItem(
            title: "Settings",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        // Sign Out, updates, support and shortcuts live in Settings; the menu
        // keeps only what is needed while the overlay is hidden. Sign In shows
        // only when signed out.
        let authItem = NSMenuItem(title: "Sign In…", action: #selector(toggleAuth), keyEquivalent: "")
        authItem.target = self
        authItem.isHidden = SupabaseService.shared.isAuthenticated
        menu.addItem(authItem)
        self.authMenuItem = authItem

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
            appDelegate.meetingPipeline.finish()
            updateInterviewState(false)
        } else {
            // Start asynchronously and update the menu only after every required
            // capture source passes preflight.
            Task { @MainActor in
                let started = await appDelegate.meetingPipeline.start()
                self.updateInterviewState(started)
            }
        }
    }

    /// Hide or show all of Meeting Flow.
    @objc private func toggleApp() {
        (NSApp.delegate as? AppDelegate)?.toggleAppVisibility()
    }

    /// Screen position of the menu bar icon's centre, for windows that open
    /// out of it.
    var statusItemCenterOnScreen: NSPoint? {
        guard statusItem?.isVisible == true,
              let frame = statusItem?.button?.window?.frame else { return nil }
        return NSPoint(x: frame.midX, y: frame.midY)
    }

    public func updateAppVisibility(isHidden: Bool) {
        appVisibilityMenuItem?.title = isHidden ? "Show Meeting Flow" : "Hide Meeting Flow"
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
        authMenuItem?.isHidden = SupabaseService.shared.isAuthenticated
    }

    // MARK: - State Updates

    /// Follows the user's chosen show/hide shortcut rather than assuming ⌥Space.
    private static var statusTooltip: String {
        "Meeting Flow — \(ShortcutCatalog.label("toggle")) to show or hide transcript"
    }

    public func updateInterviewState(_ isListening: Bool) {
        statusItem?.button?.image = Self.statusBarIcon
        statusItem?.button?.toolTip = isListening
            ? "Meeting Flow — Meeting in progress"
            : Self.statusTooltip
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
        }
        let pack = Int(ss.packCreditsAvailable)
        return pack > 0 ? "\(used) / \(limit) cr +\(pack.formatted()) Boost" : "\(used) / \(limit) cr"
    }

    private var usageColor: Color {
        let percent = ss.usagePercent
        if percent > 0.9 { return .statusDanger }
        if percent > 0.7 { return .brandOrange }
        return .brandOrange
    }
}
