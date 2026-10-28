import AppKit
import SwiftUI
import MeetingFlowCore

// MARK: - Share menu

/// "Share" on the notes: Slack, Notion, Markdown. Connecting happens in place
/// the first time a destination is picked.
struct MeetingNotesShareMenu: View {
    let export: () -> MeetingNotesExport
    @ObservedObject private var exporter = MeetingNotesExporter.shared
    @State private var connecting: MeetingNotesExporter.Destination?
    @State private var status: String?
    @State private var statusIsError = false
    @State private var openURL: URL?

    var body: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(MeetingNotesExporter.Destination.allCases) { destination in
                    if exporter.connected.contains(destination) {
                        Button("Send to \(destination.title)") { send(to: destination) }
                    } else {
                        Button("Connect \(destination.title)…") { connecting = destination }
                    }
                }
                Divider()
                Button("Copy as Markdown") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(meetingNotesMarkdown(export: export()), forType: .string)
                    show("Markdown copied", error: false)
                }
                if !exporter.connected.isEmpty {
                    Divider()
                    ForEach(MeetingNotesExporter.Destination.allCases) { destination in
                        if exporter.connected.contains(destination) {
                            Button("Disconnect \(destination.title)") { exporter.disconnect(destination) }
                        }
                    }
                }
            } label: {
                Label(exporter.sending.map { "Sending to \($0.title)…" } ?? "Share", systemImage: "square.and.arrow.up")
                    .font(PillChrome.buttonFont)
                    .padding(.horizontal, PillChrome.horizontalPadding)
                    .padding(.vertical, PillChrome.verticalPadding)
                    .modifier(PillSurface())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(exporter.sending != nil)
            .help("Send these notes to Slack or Notion. Only the notes are sent, never the transcript.")

            if let status {
                Button {
                    if let openURL { NSWorkspace.shared.open(openURL) }
                } label: {
                    Text(status)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(statusIsError ? Color.statusWarning : Color.settingsSecondary)
                        .lineLimit(2)
                }
                .buttonStyle(.plain)
                .disabled(openURL == nil)
            }
        }
        .sheet(item: $connecting) { destination in
            ExportConnectSheet(destination: destination) {
                connecting = nil
                send(to: destination)
            }
        }
        .onAppear { exporter.refresh() }
    }

    private func show(_ text: String, error: Bool, url: URL? = nil) {
        status = text
        statusIsError = error
        openURL = url
    }

    private func send(to destination: MeetingNotesExporter.Destination) {
        Task {
            do {
                let url = try await exporter.send(export(), to: destination)
                show(url == nil ? "Sent to \(destination.title)" : "Sent to Notion · Open", error: false, url: url)
            } catch {
                show(error.localizedDescription, error: true)
            }
        }
    }
}

// MARK: - Connect sheet

struct ExportConnectSheet: View {
    let destination: MeetingNotesExporter.Destination
    let connected: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var first = ""
    @State private var second = ""
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect \(destination.title)").font(.system(size: 17, weight: .bold, design: .rounded))
            Text(destination == .slack
                 ? "In Slack, add an Incoming Webhook to the channel the notes should go to, then paste its URL. It's stored in your Keychain."
                 : "Create an internal integration at notion.so/my-integrations, share the target page with it, then paste its secret and the page link. Both are stored in your Keychain.")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if destination == .slack {
                SecureField("https://hooks.slack.com/services/…", text: $first)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Slack webhook URL")
            } else {
                SecureField("Integration secret", text: $first)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Notion integration secret")
                TextField("Page link or ID", text: $second)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel("Notion page link")
            }
            if let error {
                Text(error).font(.system(size: 12, weight: .medium)).foregroundStyle(Color.statusWarning)
            }
            HStack {
                Button("Cancel") { dismiss() }.buttonStyle(.pill)
                Spacer()
                Button("Connect and send") { connect() }
                    .buttonStyle(.pillProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(first.trimmingCharacters(in: .whitespaces).isEmpty
                              || (destination == .notion && second.trimmingCharacters(in: .whitespaces).isEmpty))
            }
        }
        .padding(22)
        .frame(width: 440)
    }

    private func connect() {
        do {
            if destination == .slack {
                try MeetingNotesExporter.shared.connectSlack(webhookURL: first)
            } else {
                try MeetingNotesExporter.shared.connectNotion(secret: first, page: second)
            }
            connected()
        } catch {
            self.error = error.localizedDescription
        }
    }
}

// MARK: - Writing style

/// What the follow-up writer has learnt, and a place to paste an example.
struct WritingStyleSheet: View {
    @ObservedObject private var store = WritingStyleStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var sample = ""

    private var summary: String {
        let profile = store.profile
        guard profile.sampleCount > 0 else { return "No samples yet. Paste an email you wrote, or edit a follow-up and save it." }
        var parts = ["\(profile.sampleCount) sample\(profile.sampleCount == 1 ? "" : "s")"]
        parts.append(profile.formality == .casual ? "casual" : profile.formality == .formal ? "formal" : "neutral")
        if !profile.greeting.isEmpty { parts.append("opens “\(profile.greeting)”") }
        if !profile.signOff.isEmpty { parts.append("signs “\(profile.signOff.replacingOccurrences(of: "\n", with: " "))”") }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Your writing style").font(.system(size: 17, weight: .bold, design: .rounded))
            Text(summary)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $sample)
                .font(.system(size: 12))
                .frame(height: 140)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
                .accessibilityLabel("Paste an email you wrote")
            Text("Samples stay on this Mac, encrypted. Only a few short excerpts go into a draft request.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            HStack {
                if !store.samples.isEmpty {
                    Button("Forget samples", role: .destructive) { store.clear() }.buttonStyle(.pill)
                }
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(.pill)
                Button("Add sample") {
                    store.add(sample)
                    sample = ""
                }
                .buttonStyle(.pillProminent)
                .disabled(sample.split(whereSeparator: \.isWhitespace).count < 8)
            }
        }
        .padding(22)
        .frame(width: 480)
    }
}
