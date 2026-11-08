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
        overlayItem.image = Self.menuIcon(named: "bubble.left.and.bubble.right")
        overlayItem.target = self
        menu.addItem(overlayItem)

        let appItem = NSMenuItem(
            title: "Hide Meeting Flow",
            action: #selector(toggleApp),
            keyEquivalent: "o"
        )
        appItem.keyEquivalentModifierMask = [.option, .command]
        appItem.image = Self.menuIcon(named: "eye.slash")
        appItem.target = self
        menu.addItem(appItem)
        self.appVisibilityMenuItem = appItem

        let settingsItem = NSMenuItem(
            title: "Settings",
            action: #selector(openSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.image = Self.menuIcon(named: "gearshape")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        // Sign Out, updates, support and shortcuts live in Settings; the menu
        // keeps only what is needed while the overlay is hidden. Sign In shows
        // only when signed out.
        let authItem = NSMenuItem(title: "Sign In…", action: #selector(toggleAuth), keyEquivalent: "")
        authItem.image = Self.menuIcon(named: "person.crop.circle.badge.plus")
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
        quitItem.image = Self.menuIcon(named: "power")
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
        appVisibilityMenuItem?.image = Self.menuIcon(named: isHidden ? "eye" : "eye.slash")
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

    /// Symbol icon with consistent point size and optical alignment across all menu items.
    private static func menuIcon(named name: String) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 12.5, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        image?.isTemplate = true
        return image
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

/// Identity and usage card at the top of the status-bar menu.
///
/// Designed with Apple Human Interface Guidelines and Emil Kowalski's craft sensibility:
/// - Distinct inset card with subtle surface translucency and a top-lit hairline specular rim.
/// - Unbreakable horizontal metrics: label on the left, tabular monospaced digits on the right.
/// - SF Pro Rounded with tabular numbers (.monospacedDigit) for crisp alignment without typewriter stiffness.
/// - Chic pill badge representing current subscription tier (Pro, Premium, Free).
/// - Apple-style spring animation on the meter fill with responsive status tinting.
/// - Dedicated Boost reserve line with iconography and percent readout when boost credits are present.
struct MenuHeaderView: View {
    @ObservedObject var ss = SubscriptionService.shared
    @ObservedObject var stt = STTService.shared

    /// Width the card lays out at. Fixed for deterministic intrinsic sizing in NSHostingView.
    private static let cardWidth: CGFloat = 256
    private static let trackWidth: CGFloat = 234 // cardWidth - 22pt internal padding

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Header: Brand mark + Identity + Subscription tier badge
            HStack(spacing: 8) {
                AppLogoMarkView(size: 14)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Meeting Flow")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)

                    if stt.isListening {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(Color.statusSuccess)
                                .frame(width: 5, height: 5)
                            Text("Meeting active")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        Text("AI Meeting Assistant")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 8)

                planBadge
            }

            // Usage & Credits Section
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Credits")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 8)

                    HStack(spacing: 2) {
                        Text(creditsRatioText)
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.primary)

                        Text(" cr")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                }

                // Progress Bar with Apple spring dynamics
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.07))
                        .frame(width: Self.trackWidth, height: 4)

                    Capsule()
                        .fill(usageColor.gradient)
                        .frame(width: max(3, Self.trackWidth * min(max(ss.usagePercent, 0), 1)), height: 4)
                        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: ss.usagePercent)
                }

                // Sub-footer: Boost reserve balance, near-limit warning, or billing cadence
                usageFooter
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(width: Self.cardWidth)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.14),
                            Color.white.opacity(0.04),
                            Color.black.opacity(0.08)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .fixedSize()
    }

    // MARK: - Subviews

    private var planBadge: some View {
        let isProTier = ss.isPro
        let planTitle = ss.displayPlanName.uppercased()

        return Text(planTitle)
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .kerning(0.4)
            .foregroundStyle(isProTier ? Color.brandOrange : Color.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule()
                    .fill(isProTier ? Color.brandOrange.opacity(0.12) : Color.primary.opacity(0.06))
            )
            .overlay(
                Capsule()
                    .strokeBorder(isProTier ? Color.brandOrange.opacity(0.24) : Color.primary.opacity(0.10), lineWidth: 0.75)
            )
    }

    @ViewBuilder
    private var usageFooter: some View {
        if ss.usagePercent > 0.85 && !ss.isPro {
            HStack(spacing: 3.5) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 8.5))
                Text("Near limit — upgrade in Settings")
                    .font(.system(size: 9, weight: .medium))
            }
            .foregroundStyle(Color.statusDanger)
            .padding(.top, 0.5)
        } else if ss.packCreditsAvailable > 0 {
            HStack(spacing: 3.5) {
                Image(systemName: "bolt.fill")
                    .font(.system(size: 8))
                    .foregroundStyle(Color.brandOrange)

                Text("\(Int(ss.packCreditsAvailable).formatted()) Boost reserve")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer(minLength: 4)

                Text("\(Int(ss.usagePercent * 100))% used")
                    .font(.system(size: 9.5, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 0.5)
        } else {
            HStack {
                Text(ss.isPro ? "Renews monthly" : "Monthly allowance")
                    .font(.system(size: 9, weight: .medium))
                    .foregroundStyle(.tertiary)

                Spacer(minLength: 4)

                Text("\(Int(ss.usagePercent * 100))% used")
                    .font(.system(size: 9, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }
            .padding(.top, 0.5)
        }
    }

    // MARK: - Computed Properties

    private var creditsRatioText: String {
        let used = Int(ss.creditsUsed)
        let limit = ss.creditLimit
        if limit == -1 {
            return "\(used.formatted()) / ∞"
        }
        return "\(used.formatted()) / \(limit.formatted())"
    }

    private var usageColor: Color {
        let percent = ss.usagePercent
        if percent > 0.9 { return .statusDanger }
        if percent > 0.7 { return .statusWarning }
        return .brandOrange
    }
}
