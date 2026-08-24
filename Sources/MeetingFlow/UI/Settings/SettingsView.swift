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
            List(SettingsTab.allCases, id: \.self, selection: $selectedTab) { tab in
                Label(tab.displayName, systemImage: tab.icon)
                    .font(.system(size: 14, weight: .medium))
                    .tag(tab)
                    .padding(.vertical, 4)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
        } detail: {
            // Content
            ScrollViewReader { proxy in
                ScrollView {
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
                .background(Color(nsColor: .windowBackgroundColor))
            }
            .navigationTitle("")
        }
        .frame(minWidth: 700, idealWidth: 800, maxWidth: 1000,
               minHeight: 500, idealHeight: 650, maxHeight: 900)
        .onReceive(NotificationCenter.default.publisher(for: .settingsTabChange)) { note in
            if let tabRaw = note.object as? String,
               let tab = SettingsTab(rawValue: tabRaw) {
                withAnimation {
                    selectedTab = tab
                }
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
