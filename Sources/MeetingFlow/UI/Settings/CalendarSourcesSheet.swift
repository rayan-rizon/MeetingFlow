import SwiftUI

/// Which calendars feed "Today": this Mac's, and any Google or Outlook account
/// connected to Meeting Flow.
struct CalendarSourcesSheet: View {
    @ObservedObject private var calendar = CalendarService.shared
    @ObservedObject private var cloud = CloudCalendarService.shared
    @Environment(\.dismiss) private var dismiss
    @State private var isRequestingDevice = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Calendars")
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                    .accessibilityAddTraits(.isHeader)
                Text("Meeting Flow only reads your events. It never changes, shares or stores them, and you can disconnect any time.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ModernSettingsSection("On this Mac", icon: "laptopcomputer") {
                deviceRow
            }

            ModernSettingsSection("Accounts", icon: "person.crop.circle") {
                VStack(alignment: .leading, spacing: 12) {
                    if cloud.connections.isEmpty {
                        Text("No accounts connected.")
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(Color.settingsSecondary)
                    }
                    ForEach(cloud.connections) { connection in
                        connectionRow(connection)
                    }
                    let addable = CloudCalendarProvider.allCases.filter { cloud.offers($0) }
                    if !addable.isEmpty {
                        Divider().opacity(0.4)
                        HStack(spacing: 8) {
                            ForEach(addable) { provider in
                                Button {
                                    Task { await cloud.connect(provider) }
                                } label: {
                                    HStack(spacing: 6) {
                                        CalendarSourceStyle.logo(provider, size: 14)
                                        Text("Add \(provider.displayName)")
                                    }
                                }
                                .buttonStyle(.pill)
                                .disabled(cloud.isBusy)
                            }
                        }
                    }
                }
            }

            if let message = cloud.lastError ?? calendar.notice {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.statusDanger)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(.pillProminent)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480)
        .task { await cloud.refreshConnections() }
        .onDisappear {
            cloud.lastError = nil
            calendar.notice = nil
        }
        // A sheet is a window of its own, so the Settings window's stealth does
        // not cover it.
        .followsStealthMode()
    }

    // MARK: Rows

    private var deviceRow: some View {
        HStack(spacing: 12) {
            CalendarSourceStyle.deviceIcon(size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text("Calendar app")
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                Text(deviceCaption)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
            }
            Spacer()
            switch calendar.access {
            case .granted:
                Label("Connected", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Color.statusSuccess)
            case .notDetermined:
                Button(isRequestingDevice ? "Connecting…" : "Connect") {
                    isRequestingDevice = true
                    Task {
                        await calendar.requestAccess()
                        isRequestingDevice = false
                    }
                }
                .buttonStyle(.pill)
                .disabled(isRequestingDevice)
            case .denied:
                Button("Open System Settings") { CalendarService.openPrivacySettings() }
                    .buttonStyle(.pill)
            case .restricted:
                Text("Blocked by your Mac")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Color.settingsSecondary)
            }
        }
    }

    private var deviceCaption: String {
        switch calendar.access {
        case .granted: "Reads the accounts already in Calendar: Google, Outlook, iCloud."
        case .notDetermined: "Reads the accounts already in Calendar. macOS will ask first."
        case .denied: "Turn on Calendars for Meeting Flow in Privacy & Security."
        case .restricted: "A device policy stops Meeting Flow reading calendars."
        }
    }

    private func connectionRow(_ connection: CloudCalendarConnection) -> some View {
        HStack(spacing: 12) {
            if let provider = connection.providerKind { CalendarSourceStyle.logo(provider, size: 20) }
            VStack(alignment: .leading, spacing: 2) {
                Text(connection.accountEmail)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Text(connection.needsReconnect ? "Needs to be reconnected" : (connection.providerKind?.displayName ?? "Calendar"))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(connection.needsReconnect ? Color.statusWarning : Color.settingsSecondary)
            }
            Spacer()
            if connection.needsReconnect, let provider = connection.providerKind {
                Button("Reconnect") { Task { await cloud.connect(provider) } }
                    .buttonStyle(.pill)
                    .disabled(cloud.isBusy)
            }
            Button("Disconnect") { Task { await cloud.disconnect(connection) } }
                .buttonStyle(.pillDestructive)
                .disabled(cloud.isBusy)
        }
    }
}
