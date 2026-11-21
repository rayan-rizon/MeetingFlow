import AppKit
import SwiftUI

/// One release's notes, read from `ReleaseNotes.json` in the app bundle.
/// Add the entry for a version to that file (and to `web/lib/changelog.ts`)
/// before building the release: it ships inside the build it describes.
struct ReleaseNotes: Decodable, Equatable, Identifiable {
    enum Kind: String, Decodable { case added, improved, fixed }
    struct Change: Decodable, Equatable, Identifiable {
        let kind: Kind
        let text: String
        var id: String { "\(kind.rawValue)|\(text)" }
    }

    let version: String
    let title: String
    let summary: String
    let changes: [Change]
    var id: String { version }

    static func load(from bundle: Bundle = .safeModule) -> [ReleaseNotes] {
        guard let url = bundle.url(forResource: "ReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ReleaseNotes].self, from: data)) ?? []
    }
}

/// Decides whether a launch should show "What's New". Pure so it can be tested.
enum WhatsNewPolicy {
    /// - Parameters:
    ///   - lastSeen: the version recorded at the previous launch (nil on a first install).
    ///   - current: the running version.
    ///   - existingInstall: setup was finished before. A user updating from a build that
    ///     predates this feature has no stored version but should still see the notes.
    /// - Returns: the notes to show, and whether the stored version should move to `current`.
    static func decide(
        lastSeen: String?, current: String, notes: [ReleaseNotes], existingInstall: Bool = false
    ) -> (show: ReleaseNotes?, record: Bool) {
        guard let lastSeen else {
            // Fresh install: onboarding covers it. Existing install: first run with this feature.
            return (existingInstall ? notes.first { $0.version == current } : nil, true)
        }
        guard current.compare(lastSeen, options: .numeric) == .orderedDescending else {
            return (nil, false)                                    // same version, or a downgrade
        }
        return (notes.first { $0.version == current }, true)
    }
}

/// Shows what changed once, the first time a newly installed version opens.
@MainActor
final class WhatsNewService {
    static let shared = WhatsNewService()
    static let lastSeenKey = "lastSeenAppVersion"

    private var window: NSWindow?

    func presentIfNeeded(
        defaults: UserDefaults = .standard,
        current: String = AppDiagnostics.appVersion,
        notes: [ReleaseNotes] = ReleaseNotes.load()
    ) {
        let decision = WhatsNewPolicy.decide(
            lastSeen: defaults.string(forKey: Self.lastSeenKey), current: current, notes: notes,
            existingInstall: defaults.bool(forKey: "onboardingComplete"))
        if decision.record { defaults.set(current, forKey: Self.lastSeenKey) }
        if let release = decision.show { show(release) }
    }

    /// Also reachable on demand (About → What's New).
    func show(_ release: ReleaseNotes) {
        window?.close()
        let hosting = NSHostingController(rootView: WhatsNewView(release: release) { [weak self] in
            self?.window?.close()
        })
        let window = NSWindow(contentViewController: hosting)
        window.title = "What's New"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.sharingType = UserDefaults.standard.bool(forKey: "isStealthMode") ? .none : .readOnly
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct WhatsNewView: View {
    let release: ReleaseNotes
    let dismiss: () -> Void

    private func label(_ kind: ReleaseNotes.Kind) -> String {
        switch kind { case .added: "New"; case .improved: "Better"; case .fixed: "Fixed" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Version \(release.version)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.brandOrange)
                Text(release.title).font(.title2.weight(.semibold))
                Text(release.summary).font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(release.changes) { change in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(label(change.kind))
                                .font(.caption2.weight(.semibold))
                                .frame(width: 44, alignment: .leading)
                                .foregroundStyle(change.kind == .fixed ? Color.secondary : Color.brandOrange)
                            Text(change.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Continue", action: dismiss).keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460, height: 400)
    }
}
