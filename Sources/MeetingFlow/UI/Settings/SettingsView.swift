import AppKit
import SwiftUI

// MARK: - SettingsView

/// Premium settings panel with sidebar navigation.
/// Accessible from menu bar → Settings… (⌘,).
struct SettingsView: View {

    public enum SettingsTab: String, CaseIterable {
        case interviewSetup    = "Interview Setup"
        case audioAndModels    = "Audio & Models"
        case appearance         = "Appearance"
        case mobileSync         = "Mobile Sync"
        case historyAndData     = "History & Data"
        case subscription       = "Subscription"

        var displayName: String {
            switch self {
            case .appearance: "Overlay & Assistance"
            default: rawValue
            }
        }

        var icon: String {
            switch self {
            case .interviewSetup:    return "person.text.rectangle.fill"
            case .audioAndModels:    return "waveform.badge.mic"
            case .appearance:        return "macwindow"
            case .mobileSync:        return "iphone.and.arrow.forward"
            case .historyAndData:    return "clock.arrow.circlepath"
            case .subscription:      return "creditcard.fill"
            }
        }

        var subtitle: String {
            switch self {
            case .interviewSetup:
                "Shape the meeting context and the way assistance responds."
            case .audioAndModels:
                "Choose capture sources, transcription routing, and answer intelligence."
            case .appearance:
                "Tune the overlay, shortcuts, and in-meeting assistance."
            case .mobileSync:
                "Mirror live guidance privately to a phone on your local network."
            case .historyAndData:
                "Browse meetings, reports, and local data controls."
            case .subscription:
                "Review usage, plans, billing, and credit boosts."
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
    @Namespace private var selectionNamespace

    @State private var selectedTab: SettingsTab
    @State private var animateTabChanges = true
    @State private var isCompact = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    init(initialTab: SettingsTab = .interviewSetup) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isCompact {
                Picker("Settings section", selection: Binding(
                    get: { selectedTab },
                    set: { selectTab($0) }
                )) {
                    ForEach(SettingsTab.allCases, id: \.self) { tab in
                        Label(tab.displayName, systemImage: tab.icon).tag(tab)
                    }
                }
                .pickerStyle(.menu)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(nsColor: .windowBackgroundColor))
            }
            NavigationSplitView(columnVisibility: $columnVisibility) {
                // Sidebar
                // `List(selection:)` can expose a selected row to Accessibility
                // while dropping the actual mouse activation in a borderless
                // NavigationSplitView hosted by an LSUIElement app. Keep the
                // selection state explicit so click, keyboard, and VoiceOver all
                // use the same action path.
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(SettingsTab.allCases, id: \.self) { tab in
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
                            .accessibilityHint("Shows \(tab.displayName) settings")
                        }
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .animation(reduceMotion || !animateTabChanges ? nil : SettingsMotion.selection, value: selectedTab)
                }
                .scrollIndicators(.visible)
                .navigationSplitViewColumnWidth(min: 232, ideal: 244, max: 280)
            } detail: {
                // Content
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 24) {
                        if !selectedTab.rendersOwnHeader {
                            settingsPageHeader(for: selectedTab)
                                .modifier(SettingsSectionEntrance(order: 0))
                        }

                        liquidGlassContent(for: selectedTab)
                    }
                    .padding(isCompact ? 16 : 32)
                    .frame(maxWidth: 1064, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .center)
                }
                // Recreate only the detail scroll surface for a new tab. This resets
                // the scroll position synchronously without ScrollViewReader's second
                // layout pass or an animated jump from the previous page.
                .id(selectedTab)
                .scrollIndicators(.visible)
                .background(Color(nsColor: .windowBackgroundColor))
                .navigationTitle("")
            }
        }
        .environment(\.settingsEntranceEnabled, animateTabChanges)
        .frame(minWidth: DesktopWindowLayout.settingsMinimum.width, idealWidth: 980, maxWidth: DesktopWindowLayout.settingsMaximum.width,
               minHeight: DesktopWindowLayout.settingsMinimum.height, idealHeight: 740, maxHeight: DesktopWindowLayout.settingsMaximum.height)
        .onGeometryChange(for: Bool.self) { $0.size.width < 820 } action: { compact in
            isCompact = compact
            columnVisibility = compact ? .detailOnly : .all
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabChange)) { note in
            if let tabRaw = note.object as? String,
               let tab = SettingsTab(rawValue: tabRaw) {
                selectTab(tab)
            }
        }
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
                .foregroundStyle(.secondary)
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
        case .interviewSetup:   InterviewSetupView()
        case .audioAndModels:    AudioModelSettingsView()
        case .appearance:        AppearanceSettingsView()
        case .mobileSync:        MobileSyncView()
        case .historyAndData:    HistoryDataView()
        case .subscription:      SubscriptionView()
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
    static let entrance = Animation.timingCurve(0.23, 1, 0.32, 1, duration: 0.20)
    static let stagger = 0.025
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.settingsEntranceEnabled) private var entranceEnabled
    @State private var hasAppeared = false

    private var isSettled: Bool { hasAppeared || reduceMotion || !entranceEnabled }

    func body(content: Content) -> some View {
        content
            .opacity(isSettled ? 1 : 0.65)
            .offset(y: isSettled ? 0 : 6)
            .onAppear {
                // Cap at three beats: the entire page settles within 275 ms,
                // even when it contains many sections below the viewport.
                let delay = Double(min(order, 3)) * SettingsMotion.stagger
                withAnimation(reduceMotion || !entranceEnabled ? nil : SettingsMotion.entrance.delay(delay)) {
                    hasAppeared = true
                }
            }
    }
}

extension View {
    func settingsSectionEntrance(order: Int) -> some View {
        modifier(SettingsSectionEntrance(order: order))
    }
}
