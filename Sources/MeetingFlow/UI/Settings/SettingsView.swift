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
    }

    @State private var selectedTab: SettingsTab

    /// Stable id for the top-of-content scroll anchor.
    private static let scrollTopAnchor = "settings-content-top"

    init(initialTab: SettingsTab = .interviewSetup) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationSplitView {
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
                            selectedTab = tab
                        } label: {
                            Label(tab.displayName, systemImage: tab.icon)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(tab == selectedTab ? .primary : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(tab == selectedTab
                                              ? Color.primary.opacity(0.14)
                                              : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                        .contentShape(Rectangle())
                        .accessibilityLabel(tab.displayName)
                        .accessibilityValue(tab == selectedTab ? "Selected" : "Not selected")
                        .accessibilityHint("Shows \(tab.displayName) settings")
                    }
                }
                .padding(10)
            }
            .scrollIndicators(.visible)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
        } detail: {
            // Content
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    // Invisible anchor pinned to the very top of the content.
                    // We scroll to this whenever the selected tab changes so each
                    // tab always opens at the top instead of inheriting the previous
                    // tab's scroll offset.
                    Color.clear
                        .frame(height: 0)
                        .id(Self.scrollTopAnchor)

                    tabContent(selectedTab)
                        .padding(32)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: selectedTab) { _, _ in
                    proxy.scrollTo(Self.scrollTopAnchor, anchor: .top)
                }
                .scrollIndicators(.visible)
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .navigationTitle("")
        }
        .frame(minWidth: 760, idealWidth: 860, maxWidth: 1100,
               minHeight: 560, idealHeight: 740, maxHeight: 1000)
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabChange)) { note in
            if let tabRaw = note.object as? String,
               let tab = SettingsTab(rawValue: tabRaw) {
                // Settings content is a replacement surface, not a stack of
                // cards. An animated swap can briefly paint the previous tab
                // over the new one when a deep link or rapid sidebar change
                // arrives, so change the selection atomically.
                selectedTab = tab
            }
        }
    }

    // MARK: - Tab Content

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
