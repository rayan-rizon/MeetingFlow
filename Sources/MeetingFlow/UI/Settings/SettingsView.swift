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
    
    init(initialTab: SettingsTab = .interviewSetup) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationSplitView {
            // Sidebar
            List(SettingsTab.allCases, id: \.self, selection: $selectedTab) { tab in
                Label(tab.rawValue, systemImage: tab.icon)
                    .font(.system(size: 14, weight: .medium))
                    .tag(tab)
                    .padding(.vertical, 4)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 260)
        } detail: {
            // Content
            Group {
                ScrollView {
                    tabContent(selectedTab)
                        .padding(32)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .navigationTitle("")
            .background(.ultraThinMaterial)
        }
        .background(.ultraThinMaterial)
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
