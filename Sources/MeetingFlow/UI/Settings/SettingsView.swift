import AppKit
import SwiftUI

// MARK: - SettingsView

/// Premium settings panel with sidebar navigation.
/// Accessible from menu bar → Settings… (⌘,).
struct SettingsView: View {

    // Raw values are the identifiers other code opens tabs with; the names
    // people read are `displayName`. Meetings leads: it is where people go
    // after every call, not a setting.
    public enum SettingsTab: String, CaseIterable {
        case historyAndData     = "History & Data"
        case interviewSetup    = "Interview Setup"
        case audioAndModels    = "Audio & Models"
        case appearance         = "Appearance"
        case mobileSync         = "Mobile Sync"
        case subscription       = "Subscription"
        case dataPrivacy        = "Data & Privacy"
        case about              = "About & Support"

        var displayName: String {
            switch self {
            case .interviewSetup: "Meeting Setup"
            case .historyAndData: "Meetings"
            case .appearance: "Overlay & Assistance"
            case .mobileSync: "Phone Companion"
            case .subscription: "Plan & Billing"
            default: rawValue
            }
        }

        /// Destinations under the "Settings" heading in the sidebar.
        static var settingsTabs: [SettingsTab] { allCases.filter { $0 != .historyAndData } }

        var icon: String {
            switch self {
            case .interviewSetup:    return "person.text.rectangle.fill"
            case .audioAndModels:    return "waveform.badge.mic"
            case .appearance:        return "macwindow"
            case .mobileSync:        return "iphone.and.arrow.forward"
            case .historyAndData:    return "clock.arrow.circlepath"
            case .subscription:      return "creditcard.fill"
            case .dataPrivacy:       return "lock.shield"
            case .about:             return "info.circle"
            }
        }

        var subtitle: String {
            switch self {
            case .interviewSetup:
                "Shape the meeting context and the way assistance responds."
            case .audioAndModels:
                "Audio sources, transcription and AI models."
            case .appearance:
                "Tune the overlay, shortcuts, and in-meeting assistance."
            case .mobileSync:
                "Live answers on your phone, over your own Wi-Fi."
            case .historyAndData:
                "Browse meetings with their notes, transcript and insights."
            case .subscription:
                "Review usage, plans, billing, and credit boosts."
            case .dataPrivacy:
                "Clear cached answers, reset this Mac, or delete your account."
            case .about:
                "Version, updates, and how to get help."
            }
        }

        /// These destinations already render richer, context-aware headers of
        /// their own. The remaining settings pages share the compact header in
        /// `SettingsView` so every destination starts with the same hierarchy.
        var rendersOwnHeader: Bool {
            switch self {
            case .historyAndData, .subscription: true
            default: false
            }
        }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Namespace private var selectionNamespace

    @State private var selectedTab: SettingsTab
    @State private var animateTabChanges = true
    @ObservedObject private var shortcutRegistrations = ShortcutRegistrationCenter.shared

    init(initialTab: SettingsTab = .interviewSetup) {
        _selectedTab = State(initialValue: initialTab)
    }

    /// Same silver edge as the control bar while Stealth Mode hides this window
    /// from screen sharing, so it is clear the window is protected.
    var body: some View {
        VStack(spacing: 0) {
            PromoStripHost()
            settingsContent
        }
        .overlay { PromoToastHost() }
        .overlay { StealthRim(cornerRadius: SettingsWindow.cornerRadius) }
        .task { await PromoOfferCenter.shared.run() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await PromoOfferCenter.shared.refreshIfStale() }
        }
    }

    private var settingsContent: some View {
        HStack(spacing: 0) {
            // Keep every settings section reachable at every supported size.
            // Explicit buttons share the same mouse, keyboard and VoiceOver path.
            VStack(spacing: 0) {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        navigationButton(.historyAndData)

                        Text("SETTINGS")
                            .font(.system(size: 10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(Color.settingsSecondary)
                            .padding(.horizontal, 14)
                            .padding(.top, 14)
                            .padding(.bottom, 2)
                            .accessibilityAddTraits(.isHeader)

                        ForEach(SettingsTab.settingsTabs, id: \.self) { tab in
                            navigationButton(tab)
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .animation(reduceMotion || !animateTabChanges ? nil : SettingsMotion.selection, value: selectedTab)
                }
                .scrollIndicators(.visible)

                UpdateReadyBanner()
                Divider().opacity(0.5)
                // Who is signed in and how much is left, on every page. The
                // account used to appear only at the foot of the billing page.
                SettingsAccountFooter { selectTab(.subscription) }
                    .padding(12)
            }
            .frame(width: 244)
            .background(.thinMaterial)
            // The cards on the page are a darker surface in dark mode; the sidebar
            // stayed the lighter system material, so it read as a faded strip
            // beside them. Same darkening, so the window is one depth.
            .overlay { if colorScheme == .dark { Color.black.opacity(0.28).allowsHitTesting(false) } }
            Divider()
            // Content
            if selectedTab == .historyAndData {
                // A list and a reading pane that each scroll on their own; a
                // page scroll around them made three nested scroll areas.
                HistoryDataView()
                    .modifier(SettingsSectionEntrance(order: 0))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
            } else {
            ScrollViewReader { scrollProxy in
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 24) {
                        if !selectedTab.rendersOwnHeader {
                            settingsPageHeader(for: selectedTab)
                                .modifier(SettingsSectionEntrance(order: 0))
                        }

                        liquidGlassContent(for: selectedTab)
                    }
                    .padding(24)
                    .frame(maxWidth: 1064, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                // Recreate only the detail scroll surface for a new tab. This resets
                // the scroll position synchronously without ScrollViewReader's second
                // layout pass or an animated jump from the previous page.
                .id(selectedTab)
                .scrollIndicators(.visible)
                .background(Color(nsColor: .windowBackgroundColor))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { scrollToPendingShortcutIfNeeded(proxy: scrollProxy) }
                .onChange(of: selectedTab) { _, _ in
                    scrollToPendingShortcutIfNeeded(proxy: scrollProxy)
                }
                .onChange(of: shortcutRegistrations.pendingScrollEntryID) { _, _ in
                    scrollToPendingShortcutIfNeeded(proxy: scrollProxy)
                }
            }
            }
        }
        .environment(\.settingsEntranceEnabled, animateTabChanges)
        .frame(minWidth: DesktopWindowLayout.settingsMinimum.width, idealWidth: 980, maxWidth: DesktopWindowLayout.settingsMaximum.width,
               minHeight: DesktopWindowLayout.settingsMinimum.height, idealHeight: 740, maxHeight: DesktopWindowLayout.settingsMaximum.height)
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabChange)) { note in
            if let tabRaw = note.object as? String {
                if tabRaw.caseInsensitiveCompare("shortcuts") == .orderedSame {
                    selectTab(.appearance)
                } else if let tab = SettingsTab(rawValue: tabRaw) {
                    selectTab(tab)
                }
            }
        }
    }

    private func scrollToPendingShortcutIfNeeded(proxy: ScrollViewProxy) {
        guard selectedTab == .appearance,
              let targetID = shortcutRegistrations.consumePendingScrollEntryID() else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            withAnimation(.easeOut(duration: 0.18)) {
                proxy.scrollTo("shortcut-\(targetID)", anchor: .center)
            }
        }
    }

    private func navigationButton(_ tab: SettingsTab) -> some View {
        Button {
            selectTab(tab)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: tab.icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(tab == selectedTab ? Color.primary : .secondary)
                    .frame(width: 20)
                Text(tab.displayName)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(tab == selectedTab ? .primary : .secondary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(SettingsNavigationButtonStyle(
            isSelected: tab == selectedTab,
            selectionNamespace: selectionNamespace
        ))
        .accessibilityLabel(tab.displayName)
        .accessibilityValue(tab == selectedTab ? "Selected" : "Not selected")
        .accessibilityAddTraits(tab == selectedTab ? [.isSelected] : [])
        .accessibilityHint("Shows \(tab.displayName)")
    }

    private func selectTab(_ tab: SettingsTab) {
        guard selectedTab != tab else { return }

        var transaction = Transaction()
        transaction.animation = nil
        // Replace the detail atomically; only the sidebar pill and the new
        // page animate locally, so outgoing forms never overlap incoming ones.
        withTransaction(transaction) {
            let eventType = NSApp.currentEvent?.type
            animateTabChanges = eventType != .keyDown && eventType != .keyUp
            selectedTab = tab
        }
    }

    // MARK: - Tab Content

    private func settingsPageHeader(for tab: SettingsTab) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tab.displayName)
                .font(.title2)
                .bold()

            Text(tab.subtitle)
                .font(.subheadline)
                .foregroundStyle(Color.settingsSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func liquidGlassContent(for tab: SettingsTab) -> some View {
        if tab == .subscription {
            // Pricing cards are independent comparison surfaces. Placing the
            // whole grid in one GlassEffectContainer makes adjacent cards
            // merge into pointed bridges on macOS 27, obscuring their edges.
            tabContent(tab)
        } else if #available(macOS 26.0, *) {
            // Settings cards are related custom glass surfaces. Keeping them in
            // one container lets the system sample and refract them coherently.
            GlassEffectContainer(spacing: 24) {
                tabContent(tab)
            }
        } else {
            tabContent(tab)
        }
    }

    @ViewBuilder
    private func tabContent(_ tab: SettingsTab) -> some View {
        switch tab {
        case .interviewSetup:   VStack(alignment: .leading, spacing: 16) { BasicSyncStatusView(onUpgrade: { selectTab(.subscription) }); InterviewSetupView() }
        case .audioAndModels:    AudioModelSettingsView()
        case .appearance:        AppearanceSettingsView()
        case .mobileSync:        MobileSyncView()
        case .historyAndData:    HistoryDataView()
        case .subscription:      SubscriptionView()
        case .dataPrivacy:       DataPrivacySettingsView()
        case .about:             AboutSupportView()
        }
    }
}




#Preview {
    SettingsView()
}

// MARK: - Settings navigation surfaces

/// A quiet glass-like pill with a shared selection surface. The material is
/// decorative; contrast stays legible when transparency is disabled.
private struct SettingsNavigationButtonStyle: ButtonStyle {
    let isSelected: Bool
    let selectionNamespace: Namespace.ID

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(isHovered && !isSelected ? 0.045 : 0))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(Color.primary.opacity(isHovered && !isSelected ? 0.07 : 0), lineWidth: 0.5)
                    }
                if isSelected {
                    selectionSurface
                        .matchedGeometryEffect(id: "settingsSelection", in: selectionNamespace)
                }
            }
            .contentShape(Capsule(style: .continuous))
            .scaleEffect(configuration.isPressed && pointerMotionEnabled ? 0.992 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovered)
            .animation(pointerMotionEnabled ? .smooth(duration: 0.14, extraBounce: 0) : nil, value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }

    private var pointerMotionEnabled: Bool {
        let eventType = NSApp.currentEvent?.type
        return !reduceMotion && eventType != .keyDown && eventType != .keyUp
    }

    private var selectionSurface: some View {
        selectionMaterial
            .overlay {
                Capsule(style: .continuous)
                    .fill(LinearGradient(
                        colors: [.white.opacity(colorScheme == .dark ? 0.07 : 0.20),
                                 .white.opacity(0.01)],
                        startPoint: .top,
                        endPoint: .bottom
                    ))
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(LinearGradient(
                        colors: [.white.opacity(colorScheme == .dark ? 0.22 : 0.50),
                                 Color.primary.opacity(0.04),
                                 .white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ), lineWidth: 0.5)
            }
            .shadow(color: .black.opacity(reduceTransparency ? 0 : 0.06), radius: 5, y: 2)
            .allowsHitTesting(false)
    }

    @ViewBuilder
    private var selectionMaterial: some View {
        if reduceTransparency {
            Capsule(style: .continuous).fill(Color.settingsSurface)
        } else if #available(macOS 26.0, *) {
            // Untinted native glass supplies refraction without a colored wash.
            Capsule(style: .continuous)
                .fill(.clear)
                .glassEffect(.regular, in: Capsule(style: .continuous))
        } else {
            Capsule(style: .continuous).fill(.ultraThinMaterial)
        }
    }

}

// MARK: - Settings page choreography

private enum SettingsMotion {
    // A critically damped spring can retarget midway through a fast tab change.
    static let selection = Animation.interpolatingSpring(mass: 1, stiffness: 500, damping: 44)
}

private struct SettingsEntranceEnabledKey: EnvironmentKey {
    static let defaultValue = false
}

private extension EnvironmentValues {
    var settingsEntranceEnabled: Bool {
        get { self[SettingsEntranceEnabledKey.self] }
        set { self[SettingsEntranceEnabledKey.self] = newValue }
    }
}

/// Keep the original stack geometry and stable subview identities. Only each
/// section's opacity and position animate; form controls remain usable throughout.
struct SettingsPageSections<Content: View>: View {
    var spacing: CGFloat
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 15.0, *) {
            Group(subviews: content) { sections in
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(sections) { section in
                        section.modifier(SettingsSectionEntrance(
                            order: (sections.firstIndex { $0.id == section.id } ?? 0) + 1
                        ))
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: spacing) {
                content
            }
            .modifier(SettingsSectionEntrance(order: 0))
        }
    }
}

/// New tabs get a short, bounded cascade, never an outgoing form layered over
/// an incoming one. Removing a tab also removes all pending local animations.
private struct SettingsSectionEntrance: ViewModifier {
    var order: Int

    func body(content: Content) -> some View {
        // The new page is simply there. Switching pages happens many times a
        // session, and a recorded fade showed the glass cards at full strength
        // a frame before their text (glass ignores parent opacity), so the
        // page appeared to assemble itself. The sidebar pill's slide is the
        // only motion: it shows where you went.
        content
    }
}

extension View {
    func settingsSectionEntrance(order: Int) -> some View {
        modifier(SettingsSectionEntrance(order: order))
    }
}
