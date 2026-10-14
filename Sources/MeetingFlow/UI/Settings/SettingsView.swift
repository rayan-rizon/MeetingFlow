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

    @State private var selectedTab: SettingsTab
    @State private var isCompact = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    init(initialTab: SettingsTab = .interviewSetup) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        VStack(spacing: 0) {
            if isCompact {
                Picker("Settings section", selection: $selectedTab) {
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
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(SettingsTab.allCases, id: \.self) { tab in
                            Button {
                                selectTab(tab)
                            } label: {
                                HStack(spacing: 8) {
                                    Label(tab.displayName, systemImage: tab.icon)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(tab == selectedTab ? .primary : .secondary)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(tab == selectedTab
                                              ? Color.primary.opacity(0.14)
                                              : Color.clear)
                                )
                            }
                            .buttonStyle(.plain)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .accessibilityLabel(tab.displayName)
                            .accessibilityValue(tab == selectedTab ? "Selected" : "Not selected")
                            .accessibilityHint("Shows \(tab.displayName) settings")
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollIndicators(.visible)
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
            } detail: {
                // Content
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 24) {
                        if !selectedTab.rendersOwnHeader {
                            settingsPageHeader(for: selectedTab)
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
        .frame(minWidth: DesktopWindowLayout.settingsMinimum.width, idealWidth: 980, maxWidth: DesktopWindowLayout.settingsMaximum.width,
               minHeight: DesktopWindowLayout.settingsMinimum.height, idealHeight: 740, maxHeight: DesktopWindowLayout.settingsMaximum.height)
        .onGeometryChange(for: Bool.self) { $0.size.width < 820 } action: { compact in
            isCompact = compact
            columnVisibility = compact ? .detailOnly : .all
        }
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabChange)) { note in
            if let tabRaw = note.object as? String,
               let tab = SettingsTab(rawValue: tabRaw) {
                // Settings content is a replacement surface, not a stack of
                // cards. An animated swap can briefly paint the previous tab
                // over the new one when a deep link or rapid sidebar change
                // arrives, so change the selection atomically.
                selectTab(tab)
            }
        }
    }

    private func selectTab(_ tab: SettingsTab) {
        guard selectedTab != tab else { return }

        var transaction = Transaction()
        transaction.animation = nil
        transaction.disablesAnimations = true
        withTransaction(transaction) {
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
